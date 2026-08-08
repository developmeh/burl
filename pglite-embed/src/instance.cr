# One instantiated WASM module, hosted from Crystal: imports built, memory
# laid out, startup sequence driven, `main()` callable.
#
# Both of PGlite's modules go through this — `pglite.wasm` (which is
# `postgres --single`) and `initdb.wasm` — because they present the same
# import surface and differ only in their layout numbers. They also share a
# single `VFS`, which is the whole reason burl doesn't need the PROXYFS
# mounting that PGlite's JS runtime does.
require "wasmer"
require "./dylink"
require "./machine"
require "./syscalls"
require "./trampoline"
require "./vfs"

module Wasmer
  # wasmer-crystal raises "Values list is empty" when a host function returns
  # nothing, which makes every `void` import — `proc_exit`, `_tzset_js`,
  # `__assert_fail`, `exit` — impossible to implement. An empty result list is
  # perfectly legal WASM; the C API represents it as a zeroed vector, which is
  # what a freshly constructed `WasmValVecT` already is.
  #
  # Reopened rather than forked because the shard is vendored by commit hash
  # (see pglite-embed/flake-module.nix) and a patch would have to be
  # re-applied on every bump.
  protected def self.values_to_c(list : Array(Value)) : LibWasmer::WasmValVecT
    return LibWasmer::WasmValVecT.new if list.empty?
    values = Array(LibWasmer::WasmValT).new
    list.each { |value| values << value.to_unsafe }
    LibWasmer.wasm_val_vec_new(out vec, values.size, values.to_unsafe)
    vec
  end

  class Function
    # `Function#call` is variadic over `Number` and so cannot express a
    # zero-argument call, and its `Native#run` fallback wants an
    # `Array(Number)` that Crystal will not let you construct. Straight to the
    # C API instead.
    def call_void : Nil
      args = LibWasmer::WasmValVecT.new
      results = LibWasmer::WasmValVecT.new
      trap = LibWasmer.wasm_func_call(self, pointerof(args), pointerof(results))
      raise TrapException.new(Trap.new(trap)) unless trap.null?
    end

    # Every export burl calls takes i32 arguments and returns i32 or nothing
    # — `main(argc, argv)`, `fopen(path, mode)`, `pgl_set_popen_fn(index)`.
    # Spelled out against the C API for the same reason as `call_void`, and
    # living here rather than at the call site because `Trap.new` is only
    # reachable from inside this namespace.
    def call_i32(arguments : Array(Int32)) : Int32
      values = arguments.map { |argument| Value.new(argument, ValueKind::I32).to_unsafe }
      args = LibWasmer::WasmValVecT.new
      LibWasmer.wasm_val_vec_new(pointerof(args), values.size, values.to_unsafe) unless values.empty?
      LibWasmer.wasm_val_vec_new_uninitialized(out results, result_arity)
      begin
        trap = LibWasmer.wasm_func_call(self, pointerof(args), pointerof(results))
        raise TrapException.new(Trap.new(trap)) unless trap.null?
        results.size == 0 ? 0 : Value.new(results.data.value).unwrap.to_i32
      ensure
        # The same `ensure` the shard's own `Native#run` has. These vectors
        # are C allocations the GC cannot see, and this is a hot path —
        # leaking them grows the process by gigabytes over one initdb.
        LibWasmer.wasm_val_vec_delete(pointerof(results))
        LibWasmer.wasm_val_vec_delete(pointerof(args))
      end
    end
  end

  # Calls a raw C function pointer — how a table entry is invoked once its
  # ref has been resolved. Deliberately never wraps it in a
  # `Wasmer::Function`: that class deletes its pointer on finalize, and the
  # pointer is borrowed. Doing so corrupts wasmer's heap, and the symptom
  # arrives much later and somewhere else entirely (`malloc(): unaligned
  # fastbin chunk detected`).
  def self.call_raw_func(pointer : LibWasmer::WasmFuncT, arguments : Array(Value), result_count : Int32) : Array(Value)
    raw = arguments.map(&.to_unsafe)
    args = LibWasmer::WasmValVecT.new
    LibWasmer.wasm_val_vec_new(pointerof(args), raw.size, raw.to_unsafe) unless raw.empty?
    LibWasmer.wasm_val_vec_new_uninitialized(out results, result_count)
    begin
      trap = LibWasmer.wasm_func_call(pointer, pointerof(args), pointerof(results))
      raise TrapException.new(Trap.new(trap)) unless trap.null?
      # `Value.new` copies the C struct, so converting before the delete is
      # safe — and the delete is not optional: this runs on every `invoke_*`
      # trampoline, which Postgres reaches on every PG_TRY.
      c_to_valuelist(results)
    ensure
      LibWasmer.wasm_val_vec_delete(pointerof(results))
      LibWasmer.wasm_val_vec_delete(pointerof(args))
    end
  end

  class Function
    # A rewrite of wasmer-crystal's host-call trampoline, fixing the leak
    # that made every long run grow without bound: the original ends with
    # `pres.value = res`, replacing the results vector wasmer allocated for
    # the callback without ever freeing it — one small C allocation lost on
    # *every host call*, which for this program means every syscall and
    # every `invoke_*` (one per PG_TRY). ~50 MB/s during `postgres --single`,
    # invisible to the GC. The trap path builds the C trap directly rather
    # than through a `Trap` wrapper, because ownership of that trap passes
    # to wasmer and `Trap#finalize` (below) would otherwise double-free it.
    protected def self.trampoline(penv : Void*, pargs : LibWasmer::WasmValVecT*,
                                  pres : LibWasmer::WasmValVecT*) : LibWasmer::WasmTrapT
      env = Box(FuncEnv).unbox(penv)
      host_func = @@func_store[env.store_index]
      begin
        args = Wasmer.c_to_valuelist(pargs.value)
        func = host_func.func
        results = if func.arity == 1
                    func.as(FuncProc).call(args)
                  else
                    func.as(FuncEnvProc).call(host_func.env, args)
                  end
      rescue ex : Exception
        message = ex.message || ""
        msg = LibWasmer::WasmMessageT.new
        msg.size = message.bytesize
        msg.data = message.to_unsafe
        return LibWasmer.wasm_trap_new(host_func.store, pointerof(msg))
      end
      # Filled *in place*: the C API's convention is that the caller hands
      # the callback an arity-sized vector to write into. Replacing the
      # struct instead (as upstream does) swaps in a fresh allocation whose
      # ownership nothing is defined to take.
      vec = pres.value
      count = Math.min(results.size.to_u64, vec.size)
      count.times { |i| vec.data[i] = results[i].to_unsafe }
      Pointer(Int64).null
    end
  end

  class Trap
    # Upstream has no finalizer, so every trap a `wasm_func_call` hands back
    # — one per longjmp an `invoke_*` frame catches — leaked its C
    # allocation, backtrace included. Every `Trap` this program wraps is
    # caller-owned (the trampoline above returns raw pointers precisely so
    # this stays true), so deleting here is safe.
    def finalize
      return if @ptr.null?
      LibWasmer.wasm_trap_delete(@ptr)
    end
  end

  class Exports
    # `raw_function` and `global` go through `#[]`, which *raises* on a
    # missing export — but probing for a name that may be absent is exactly
    # what symbol resolution is (B4a falls back to host implementations
    # precisely when the main module lacks a symbol). Nil-returning probes.
    def function?(name : String) : Function?
      @exports[name]?.try &.to_function
    end

    def global?(name : String) : Global?
      @exports[name]?.try &.to_global
    end
  end

  class Table
    # wasmer-crystal has no public host-side Table constructor (Memory and
    # Global both do) — reopening to add one via the raw C binding. Null
    # funcref for every slot, same as a freshly allocated indirect function
    # table would start with.
    def self.new(store : Store, type : TableType) : Table
      ptr = LibWasmer.wasm_table_new(store, type, Pointer(Void).null.as(LibWasmer::WasmRefT))
      raise WasmerError.new("wasm_table_new failed") if ptr.null?
      new(ptr)
    end
  end
end

module PGlite
  class Instance
    getter layout : Layout
    getter machine : Machine
    getter syscalls : Syscalls
    getter memory : Wasmer::Memory
    getter table : Wasmer::Table
    getter stack_pointer : Wasmer::Global
    getter heap_base : Wasmer::Global
    getter instance : Wasmer::Instance
    getter name : String

    # Imports that were type-correct but had no implementation, and how often
    # each was called. This is the work list: whatever tops it is what stops
    # startup getting further.
    getter stubbed = Hash(String, Int32).new(0)
    getter stub_count = 0

    # Held for their whole lifetime, not because anything reads them: wasmer
    # keeps only raw C pointers to the host functions, so once Crystal's GC
    # collects a `Wasmer::Function` its boxed callback environment goes with
    # it and the next call through that import lands on freed memory. It
    # presents as "Host function '32767' does not exist" from deep inside
    # wasmer, at whatever unrelated moment the collection happened to occur —
    # here, several successful calls after instantiation.
    @imports : Wasmer::ImportObject
    @host_functions = [] of Wasmer::Function
    # The generated forwarding module and its exports, kept alive for exactly
    # the same reason as @host_functions: the table holds raw pointers.
    @trampoline_imports : Wasmer::ImportObject? = nil
    @trampoline_instance : Wasmer::Instance? = nil
    @trampoline_functions = [] of Wasmer::Function
    # Memoised, and not only for speed: `Wasmer::Function#finalize` deletes
    # its pointer, but a function fetched from `instance.exports` is borrowed
    # from the instance. Letting a wrapper be collected frees something the
    # instance still owns, and the process dies later with "free(): double
    # free detected in tcache 2" somewhere unrelated.
    @exported_functions = {} of String => Wasmer::Function

    def initialize(store : Wasmer::Store, wasm : Bytes, @vfs : VFS, @layout : Layout,
                   @name : String = "module",
                   environment : Hash(String, String) = Paths.environment,
                   program : String = Paths::POSTGRES,
                   log : IO? = nil)
      layout.check!
      mod = Wasmer::Module.new(store, String.new(wasm))

      @imports = imports = Wasmer::ImportObject.new
      memory = nil
      table = nil
      globals = {} of String => Wasmer::Global

      # The syscall layer needs a `Machine`, which needs the memory, which is
      # created while walking the imports — so it is built in two steps and
      # the handlers are looked up lazily through `@syscalls`.
      mod.imports.each do |imp|
        namespace = imp.mod_name
        import_name = imp.name
        type = imp.type
        key = "#{namespace}.#{import_name}"

        extern = case type.kind
                 when .func?
                   host_function(store, type.to_functiontype.not_nil!, key)
                 when .global?
                   global = relocation_global(store, type.to_globaltype.not_nil!, namespace, import_name)
                   globals[import_name] = global
                   global
                 when .table?
                   table = indirect_function_table(store, type.to_tabletype.not_nil!)
                 when .memory?
                   memory = Wasmer::Memory.new(store, type.to_memorytype.not_nil!)
                 else
                   raise "unhandled import kind #{type.kind} for #{key}"
                 end

        imports.register(namespace, {import_name => extern.as(Wasmer::WithExtern)})
      end

      @memory = memory || raise "#{name} declares no memory import"
      @table = table || raise "#{name} declares no indirect function table import"
      @stack_pointer = globals["__stack_pointer"]? || raise "#{name} declares no __stack_pointer"
      @heap_base = globals["__heap_base"]? || raise "#{name} declares no GOT.mem.__heap_base"

      @machine = Machine.new(@memory)
      @syscalls = Syscalls.new(@vfs, @machine, environment, program, log)
      # `mmap` has to allocate inside the module's own heap, so the syscall
      # layer needs a way back into its exports.
      @syscalls.call_export = ->(export_name : String, arguments : Array(Int32)) { call(export_name, arguments) }

      # Instantiating also runs the module's Start section, which reads
      # __memory_base and __table_base to fix up its internal globals.
      @instance = Wasmer::Instance.new(mod, imports)
    end

    # Emscripten's own post-instantiation order: apply data relocations, then
    # run the C constructors. Anything that calls `main` before this has an
    # uninitialised libc underneath it.
    def start : Nil
      call_export("__wasm_apply_data_relocs")
      call_export("__wasm_call_ctors")
    end

    private def call_export(name : String) : Nil
      function = export?(name) || raise "#{@name} does not export #{name}"
      function.call_void
    end

    # Calls `main(argc, argv)` and returns its exit status.
    #
    # `proc_exit`/`exit` are how Emscripten's `main` normally finishes, and
    # both trap out of the call rather than returning — so a trap with an
    # exit code recorded is a *successful* run, not a failure.
    def call_main(arguments : Array(String)) : Int32
      argv = push_argv([@syscalls.@program] + arguments)
      main = export?("__main_argc_argv") ||
             raise "#{name} does not export __main_argc_argv"
      begin
        # Same `Array(Number)` problem `call_void` works around, but with
        # arguments: go through the C API so the values can be built directly.
        main.call_i32([argv[:argc], argv[:argv]])
      rescue error
        code = syscalls.exit_code
        raise error if code.nil?
        code
      end
    end

    # Writes the argument vector onto the module's own C stack, which is what
    # Emscripten's `callMain` does. Using the stack rather than `malloc`
    # keeps this independent of whether the heap is initialised yet.
    private def push_argv(arguments : Array(String)) : NamedTuple(argc: Int32, argv: Int32)
      pointer = stack_pointer.value.to_i32
      addresses = [] of Int32
      arguments.each do |argument|
        bytes = argument.bytesize + 1
        pointer -= bytes
        machine.write_cstring(pointer, argument, bytes)
        addresses << pointer
      end
      # The pointer array itself, plus the NULL terminator argv[argc].
      pointer -= (addresses.size + 1) * 4
      pointer -= pointer % 16 # keep the stack 16-byte aligned
      addresses.each_with_index { |address, i| machine.write_i32(pointer + i * 4, address) }
      machine.write_i32(pointer + addresses.size * 4, 0)
      stack_pointer.value = pointer
      {argc: arguments.size, argv: pointer}
    end

    # ---------------------------------------------------------- imports

    private def host_function(store : Wasmer::Store, type : Wasmer::FunctionType, key : String) : Wasmer::Function
      results = type.results
      @stub_count += 1
      invoke = key.starts_with?("env.invoke_")
      function = Wasmer::Function.new(store, type) do |args|
        if handler = syscalls[key]?
          handler.call(args)
        elsif invoke
          invoke_indirect(args, results)
        else
          @stubbed[key] += 1
          results.map { |result| Wasmer::Value.new(0, result.kind) }
        end
      end
      @host_functions << function
      function
    end

    # Emscripten's `invoke_*` exception trampolines (HANDOFF.md B4).
    #
    # There are 56 of them in pglite.wasm, one per signature, and they all do
    # the same thing: call the function at table index `args[0]` with the
    # remaining arguments, and if it unwinds, restore the stack pointer and
    # record that something was thrown. Postgres reaches them because
    # `PG_TRY`/`PG_CATCH` is setjmp/longjmp, which Emscripten compiles into
    # exactly this shape — so stubbing them is not "unimplemented", it is
    # silently skipping the call and returning zero. That presents as a
    # command that produced no output rather than as an error.
    private def invoke_indirect(args : Array(Wasmer::Value), results : Array(Wasmer::ValueType)) : Array(Wasmer::Value)
      index = args[0].as_i
      saved = stack_pointer.value.to_i32
      begin
        Wasmer.call_raw_func(table_function(index.to_u32), args[1..], results.size)
      rescue error
        # The longjmp path: unwind to where the stack was, and tell the
        # module an exception is in flight, which is what its `setThrew` does.
        stack_pointer.value = saved
        if threw = export?("setThrew")
          threw.call_i32([1, 0])
        end
        results.map { |result| Wasmer::Value.new(0, result.kind) }
      end
    end

    # A host implementation of `key` for a *side module* to import (B4a).
    #
    # The main module *imports* the `invoke_*` trampolines and the syscalls
    # rather than exporting them, so a side module that wants one — plpgsql's
    # `env.invoke_vi` is the first — finds nothing among the exports. The host
    # is the implementation, so the host hands out a fresh function backed by
    # the same code the main module's imports run.
    def host_import(store : Wasmer::Store, type : Wasmer::FunctionType, key : String) : Wasmer::Function?
      results = type.results
      function =
        if key.starts_with?("env.invoke_")
          Wasmer::Function.new(store, type) { |args| invoke_indirect(args, results) }
        elsif handler = syscalls[key]?
          Wasmer::Function.new(store, type) { |args| handler.call(args) }
        else
          return nil
        end
      # Same lifetime rule as every other host function: wasmer keeps only a
      # raw pointer.
      @host_functions << function
      function
    end

    private def relocation_global(store : Wasmer::Store, type : Wasmer::GlobalType,
                                  namespace : String, import_name : String) : Wasmer::Global
      value = case {namespace, import_name}
              when {"env", "__memory_base"}   then layout.memory_base
              when {"env", "__table_base"}    then layout.table_base
              when {"env", "__stack_pointer"} then layout.stack_pointer
              when {"GOT.mem", "__heap_base"} then layout.heap_base
              else
                raise "unexpected global import #{namespace}.#{import_name} — " \
                      "these modules declare only the four relocation globals"
              end
      # Reuse the module's own declared type so mutability matches exactly;
      # wasmer rejects an immutable global supplied for a mutable import.
      Wasmer::Global.new(store, type, Wasmer::Value.new(value.to_i32, type.value_type.kind))
    end

    # The module declares its own `table_size`, which does not include the
    # reserved null slot the Elem segment is offset past. Handing it a table
    # of exactly that size makes the segment run off the end and
    # instantiation traps.
    private def indirect_function_table(store : Wasmer::Store, type : Wasmer::TableType) : Wasmer::Table
      declared = type.limits.minimum
      unless layout.table_size >= declared
        raise "dylink.0 table_size (#{layout.table_size}) is smaller than the " \
              "declared table import minimum (#{declared})"
      end
      limits = Wasmer::Limits.new(layout.table_size, Wasmer.max_unbound)
      # A *fresh* element type, not `type.value_type`: `wasm_tabletype_new`
      # takes ownership of what it is handed, while `type.value_type` is a
      # borrowed pointer into the module's own type. Handing that over makes
      # the new table type free memory the module still owns, which surfaces
      # as a bare glibc `free(): invalid pointer` abort.
      element = Wasmer::ValueType.new(type.value_type.kind)
      Wasmer::Table.new(store, Wasmer::TableType.new(element, limits))
    end

    # The function at table slot `index`, resolved once and cached: slots in
    # this design are append-only (the Elem segment writes them at
    # instantiation, `grow_table` only ever adds fresh ones), so a resolved
    # pointer stays valid. The cache also owns each slot's ref — an *owned*
    # allocation from `wasm_table_get` that `wasm_ref_as_func` merely casts
    # into — which is why nothing here deletes it. Resolving per call leaked
    # that ref each time, on a path Postgres hits on every PG_TRY.
    private def table_function(index : UInt32) : Wasmer::LibWasmer::WasmFuncT
      @table_functions[index] ||= begin
        reference = Wasmer::LibWasmer.wasm_table_get(table, index)
        raise "#{@name}: indirect call through empty table slot #{index}" if reference.null?
        pointer = Wasmer::LibWasmer.wasm_ref_as_func(reference)
        raise "#{@name}: table slot #{index} is not a function" if pointer.null?
        pointer
      end
    end

    @table_functions = {} of UInt32 => Wasmer::LibWasmer::WasmFuncT

    # Appends `count` empty slots to the indirect function table and returns
    # the index of the first. This is how both host callbacks and side modules
    # get somewhere to put a function pointer — Emscripten's `addFunction`
    # grows the table for exactly the same reason.
    def grow_table(count : Int32) : Int32
      base = Wasmer::LibWasmer.wasm_table_size(table).to_i
      null = Pointer(Void).null.as(Wasmer::LibWasmer::WasmRefT)
      unless Wasmer::LibWasmer.wasm_table_grow(table, count.to_u32, null)
        raise "#{@name}: could not grow the indirect function table by #{count}"
      end
      base
    end

    # An exported function, or nil if the module doesn't have it.
    def export?(name : String) : Wasmer::Function?
      cached = @exported_functions[name]?
      return cached if cached
      found = instance.exports.function?(name)
      @exported_functions[name] = found if found
      found
    end

    def call(name : String, *arguments : Int32) : Int32
      call(name, arguments.to_a)
    end

    def call(name : String, arguments : Array(Int32)) : Int32
      function = export?(name) || raise "#{@name} does not export #{name}"
      function.call_i32(arguments)
    end

    # Copies a string onto the module's C stack and returns its address.
    # Emscripten calls this `stringToUTF8OnStack`; the memory is reclaimed by
    # `restore_stack`.
    def push_string(value : String) : Int32
      pointer = stack_pointer.value.to_i32 - (value.bytesize + 1)
      pointer -= pointer % 16
      machine.write_cstring(pointer, value, value.bytesize + 1)
      stack_pointer.value = pointer
      pointer
    end

    def stack_mark : Int32
      stack_pointer.value.to_i32
    end

    def restore_stack(mark : Int32) : Nil
      stack_pointer.value = mark
    end

    # Installs host callbacks into reserved table slots and returns their
    # indices — which is what a C function pointer is in WASM, and what
    # `pgl_set_popen_fn` and friends take.
    #
    # Each entry is the callback's parameter count (all `i32`, returning
    # `i32`) and the Crystal proc to run. They go in together rather than one
    # at a time because they are reached through a single generated
    # forwarding module; see `trampoline.cr` for why a host function cannot
    # simply be put in the table.
    def install_callbacks(store : Wasmer::Store,
                          callbacks : Array(Tuple(Int32, Proc(Array(Wasmer::Value), Int32)))) : Array(Int32)
      return [] of Int32 if callbacks.empty?

      arities = callbacks.map(&.[](0))
      mod = Wasmer::Module.new(store, String.new(Trampoline.build(arities)))

      imports = Wasmer::ImportObject.new
      entries = {} of String => Wasmer::WithExtern
      callbacks.each_with_index do |(arity, callback), index|
        params = Array.new(arity) { Wasmer::ValueType.new(Wasmer::ValueKind::I32) }
        results = [Wasmer::ValueType.new(Wasmer::ValueKind::I32)]
        type = Wasmer::FunctionType.new(params, results)
        function = Wasmer::Function.new(store, type) do |args|
          [Wasmer::Value.new(callback.call(args), Wasmer::ValueKind::I32)]
        end
        # Same lifetime rule as the imports: wasmer keeps only a raw pointer.
        @host_functions << function
        entries[Trampoline.import_name(index)] = function.as(Wasmer::WithExtern)
      end
      imports.register(Trampoline::NAMESPACE, entries)

      @trampoline_imports = imports
      @trampoline_instance = trampoline = Wasmer::Instance.new(mod, imports)

      callbacks.map_with_index do |_, index|
        forwarder = trampoline.exports.raw_function(Trampoline.export_name(index)) ||
                    raise "generated trampoline module has no #{Trampoline.export_name(index)}"
        @trampoline_functions << forwarder
        slot = grow_table(1)
        reference = Wasmer::LibWasmer.wasm_func_as_ref(forwarder)
        unless Wasmer::LibWasmer.wasm_table_set(table, slot.to_u32, reference)
          raise "#{@name}: wasm_table_set failed for slot #{slot}"
        end
        slot
      end
    end

    # A copy of the whole linear memory, and the means to put it back.
    #
    # initdb runs `postgres --boot` several times, and each run has to start
    # from a pristine module. PGlite's JS does exactly this
    # (`e.Module.HEAPU8.slice()` then `.set(g)`) because there is no way to
    # re-instantiate cheaply — process-global Postgres state does not reset
    # itself.
    def snapshot_memory : Bytes
      live = machine.bytes
      copy = Bytes.new(live.size)
      copy.copy_from(live)
      copy
    end

    def restore_memory(snapshot : Bytes) : Nil
      live = machine.bytes
      raise "#{@name}: memory grew from #{snapshot.size} to #{live.size}; cannot restore" if live.size < snapshot.size
      live[0, snapshot.size].copy_from(snapshot)
      syscalls.exit_code = nil
      # A side module's static data lives in this memory, so rolling the
      # memory back un-loads every library that was open. The next run has to
      # dlopen them again, which it will. Cached table functions go too:
      # entries for an un-loaded module's slots would dangle.
      @table_functions.clear
      syscalls.linker.try &.forget_all
    end

    # Everything the module asked for that isn't implemented, most-called
    # first, together with whatever the syscall layer itself recorded.
    def report_gaps(io : IO) : Nil
      combined = Hash(String, Int32).new(0)
      stubbed.each { |key, count| combined[key] += count }
      syscalls.unimplemented.each { |key, count| combined[key] += count }
      if combined.empty?
        io.puts "  (every import that was called is implemented)"
        return
      end
      combined.to_a.sort_by { |(key, count)| {-count, key} }.each do |(key, count)|
        io.puts "  #{count.to_s.rjust(6)}x  #{key}"
      end
    end
  end
end
