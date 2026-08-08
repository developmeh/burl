# Loading WASM side modules — `dlopen` for Emscripten's dynamic linking
# (HANDOFF.md B4a).
#
# ADR-0009 assumed this would never be needed: "for a single main module never
# loading a side module, [dylink.0] only means providing a handful of
# relocation-base globals, not implementing one." That is wrong.
# `dict_snowball` is created by `snowball_create.sql`, which runs during
# *every* `initdb`, and PGlite ships it as a side module. So a database cannot
# come into existence without this.
#
# What a side module actually needs, all of it read out of its own `dylink.0`
# and import section rather than assumed:
#
#   * **The main module's memory and table**, not its own. That is the whole
#     point — a side module's code is compiled to run inside the main module's
#     address space, calling its functions and reading its globals.
#   * `__memory_base` — somewhere in the main module's heap big enough for the
#     side module's static data, which means calling the main module's own
#     `malloc`.
#   * `__table_base` — a freshly grown block of table slots for its functions.
#   * `env.<symbol>` — every function it calls in the main module, resolved
#     from that module's exports.
#   * `GOT.mem.<symbol>` — the *address* of a main-module data symbol.
#   * `GOT.func.<symbol>` — the *table index* of a main-module function, which
#     means putting that function in the table and reporting where it went.
#
# Then its own `__wasm_apply_data_relocs` and `__wasm_call_ctors`, exactly as
# for a main module.
require "wasmer"
require "./dylink"
require "./instance"
require "./vfs"

module PGlite
  # One loaded side module, and the handle Postgres knows it by.
  class SideModule
    getter name : String
    getter handle : Int32
    getter instance : Wasmer::Instance
    getter memory_base : Int32
    getter table_base : Int32

    def initialize(@name : String, @handle : Int32, @instance : Wasmer::Instance,
                   @memory_base : Int32, @table_base : Int32)
      @exports = {} of String => Wasmer::Function
      @addresses = {} of String => Int32
    end

    def export?(symbol : String) : Wasmer::Function?
      cached = @exports[symbol]?
      return cached if cached
      # Memoised for the same reason as `Instance#export?`: the wrapper's
      # finalizer would delete a pointer the instance still owns.
      found = instance.exports.function?(symbol)
      @exports[symbol] = found if found
      found
    end

    # Table index for `symbol`, allocated on first request and remembered, so
    # two `dlsym` calls for the same symbol give the same function pointer —
    # which C code is entitled to assume.
    def address(symbol : String, &allocate : Wasmer::Function -> Int32) : Int32
      cached = @addresses[symbol]?
      return cached if cached
      function = export?(symbol)
      return 0 unless function
      index = allocate.call(function)
      @addresses[symbol] = index
      index
    end
  end

  class DynamicLinker
    # Offsets into Emscripten's `dlopen` handle structure, from
    # `dlopenInternal` in the pinned `dist/index.js`: the flags at +4, and the
    # library path as a NUL-terminated string at +36.
    HANDLE_FLAGS =  4
    HANDLE_PATH  = 36

    getter loaded = {} of Int32 => SideModule
    getter last_error : String?

    # One GOT entry per symbol, shared across every side module — Emscripten
    # keeps a single global offset table for the same reason a native linker
    # does: module A takes the address of a symbol module B defines.
    @got = {} of String => Wasmer::Global
    @got_unresolved = Set(String).new

    def initialize(@store : Wasmer::Store, @host : Instance, @vfs : VFS, @log : IO? = nil)
    end

    # Dropped whenever the host module's memory is rolled back: a side module
    # writes its static data into that memory, so a restore un-loads it — and
    # every GOT entry that pointed into that static data (or at a table slot
    # a forgotten module's function sat in) is stale with it.
    def forget_all : Nil
      @loaded.clear
      @got.clear
      @got_unresolved.clear
    end

    # `_dlopen_js(handle)` — returns the handle on success, 0 on failure.
    def dlopen(handle : Int32) : Int32
      path = @host.machine.cstring(handle + HANDLE_PATH)
      existing = @loaded.find { |_, library| library.name == path }
      return existing[0] if existing

      library = load(path, handle)
      @loaded[handle] = library
      handle
    rescue error
      @last_error = "could not load #{@host.machine.cstring(handle + HANDLE_PATH) rescue "?"}: #{error.message}"
      @log.try &.puts("dlopen: #{@last_error}")
      0
    end

    # `_dlsym_js(handle, symbol, index_out)` — returns the symbol's address,
    # which for a function is its index in the shared table, because that is
    # what a C function pointer is here.
    def dlsym(handle : Int32, symbol_pointer : Int32, index_out : Int32) : Int32
      symbol = @host.machine.cstring(symbol_pointer)
      library = @loaded[handle]?
      unless library
        @last_error = "dlsym on an unknown handle #{handle}"
        return 0
      end
      index = library.address(symbol) { |function| place_in_table(function) }
      if index == 0
        @last_error = "#{library.name} has no symbol #{symbol}"
        @log.try &.puts("dlsym: #{@last_error}")
        return 0
      end
      @host.machine.write_i32(index_out, index) if index_out != 0
      index
    end

    private def load(path : String, handle : Int32) : SideModule
      wasm = @vfs.read_file(path)
      dylink = Dylink.parse(wasm)
      mod = Wasmer::Module.new(@store, String.new(wasm))

      # Static data goes in the host's heap. Over-allocate by the alignment so
      # the aligned start is certainly inside the block.
      alignment = 1 << dylink.mem_p2align
      raw = @host.call("malloc", (dylink.mem_size + alignment).to_i32)
      raise "malloc failed for #{dylink.mem_size} bytes of #{path}" if raw == 0
      memory_base = raw + (alignment - raw % alignment) % alignment
      @host.machine.slice(memory_base, dylink.mem_size.to_i).fill(0)

      table_base = @host.grow_table(dylink.table_size.to_i)

      @log.try &.puts(
        "dlopen: #{path} memory_base=#{memory_base} (#{dylink.mem_size} bytes) " \
        "table_base=#{table_base} (#{dylink.table_size} slots)")

      imports = build_imports(mod, path, memory_base, table_base)
      instance = Wasmer::Instance.new(mod, imports)

      library = SideModule.new(path, handle, instance, memory_base, table_base)

      # Emscripten's own post-instantiation order: back-fill the GOT from the
      # new module's exports (a module may import a pointer to its *own*
      # symbol — plpgsql's `GOT.func.plpgsql_parser_setup` — which cannot
      # resolve until the module exists), then relocations, then constructors.
      update_got(library)
      instance.exports.function?("__wasm_apply_data_relocs").try &.call_void
      instance.exports.function?("__wasm_call_ctors").try &.call_void

      library
    end

    # Fills every placeholder GOT entry the new module's exports can satisfy:
    # a function export becomes a table slot, a data export the address its
    # exported global holds — already absolute, because the module computed it
    # against its own `__memory_base` during instantiation.
    private def update_got(library : SideModule) : Nil
      @got_unresolved.to_a.each do |name|
        entry = @got[name]
        index = library.address(name) { |function| place_in_table(function) }
        if index != 0
          entry.value = index
          @got_unresolved.delete(name)
        elsif global = library.instance.exports.global?(name)
          entry.value = global.value.to_i32
          @got_unresolved.delete(name)
        end
      end
      return if @got_unresolved.empty?
      # Left at zero rather than fatal: an entry only matters if it is
      # dereferenced, and a later dlopen may still provide it.
      @log.try &.puts("dlopen: GOT entries still unresolved after #{library.name}: #{@got_unresolved.to_a.sort.join(", ")}")
    end

    private def build_imports(mod : Wasmer::Module, path : String,
                              memory_base : Int32, table_base : Int32) : Wasmer::ImportObject
      imports = Wasmer::ImportObject.new
      mod.imports.each do |imp|
        namespace = imp.mod_name
        name = imp.name
        type = imp.type

        extern : Wasmer::WithExtern = case type.kind
        when .memory?
          # Shared with the main module — the
          # entire point of a side module.
          @host.memory
        when .table?
          @host.table
        when .global?
          side_global(type.to_globaltype.not_nil!, namespace, name,
            memory_base, table_base, path)
        when .func?
          # Resolution order: the main module's exports, then the host's own
          # implementations (`invoke_*`, syscalls) of symbols the main module
          # itself imports rather than exports.
          @host.export?(name) ||
            @host.host_import(@store, type.to_functiontype.not_nil!, "#{namespace}.#{name}") ||
            raise "#{path} imports #{namespace}.#{name}, which neither the main module exports nor the host implements"
        else
          raise "#{path}: unhandled import kind #{type.kind} for #{namespace}.#{name}"
        end

        imports.register(namespace, {name => extern.as(Wasmer::WithExtern)})
      end
      imports
    end

    private def side_global(type : Wasmer::GlobalType, namespace : String, name : String,
                            memory_base : Int32, table_base : Int32, path : String) : Wasmer::Global
      case namespace
      when "env"
        case name
        when "__memory_base"
          constant(type, memory_base)
        when "__table_base"
          constant(type, table_base)
        when "__stack_pointer"
          # The *same* global object, not a copy: side and main module share
          # one C stack, because they share one memory.
          @host.stack_pointer
        else
          raise "#{path} imports unexpected global env.#{name}"
        end
      when "GOT.mem"
        # The address of a data symbol. Postgres exports these as WASM
        # globals holding the address, so the main-module case is a lookup.
        got_entry(type, name) do
          @host.instance.exports.global?(name).try &.value.to_i32
        end
      when "GOT.func"
        # The *table index* of a function, so the side module can take its
        # address. Placing it in the table is what creates that index —
        # nothing else knows where a given function lives.
        got_entry(type, name) do
          @host.export?(name).try { |function| place_in_table(function) }
        end
      else
        raise "#{path} imports from unexpected namespace #{namespace}"
      end
    end

    # The shared GOT entry for `name`, created on first sight. When `resolve`
    # cannot supply a value — the symbol lives in a side module, possibly the
    # very one being loaded — the entry starts as a zero placeholder for
    # `update_got` to fill; the modules declare every GOT import mutable for
    # exactly this reason.
    private def got_entry(type : Wasmer::GlobalType, name : String, &resolve : -> Int32?) : Wasmer::Global
      if existing = @got[name]?
        return existing
      end
      value = resolve.call
      global = constant(type, value || 0)
      @got_unresolved << name unless value
      @got[name] = global
      global
    end

    private def constant(type : Wasmer::GlobalType, value : Int32) : Wasmer::Global
      global = Wasmer::Global.new(@store, type, Wasmer::Value.new(value, type.value_type.kind))
      # Held for the process lifetime: wasmer keeps a raw pointer.
      @globals << global
      global
    end

    private def place_in_table(function : Wasmer::Function) : Int32
      index = @host.grow_table(1)
      reference = Wasmer::LibWasmer.wasm_func_as_ref(function)
      unless Wasmer::LibWasmer.wasm_table_set(@host.table, index.to_u32, reference)
        raise "wasm_table_set failed for slot #{index}"
      end
      index
    end

    @globals = [] of Wasmer::Global
  end
end
