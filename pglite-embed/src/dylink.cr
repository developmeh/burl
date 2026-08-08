# Parser for the `dylink.0` custom section, plus the memory layout derived
# from it.
#
# Why this exists rather than four hard-coded constants: ADR-0009 requires
# the relocation globals be "confirmed against the module's real values, not
# guessed". Everything here except `STACK_SIZE` is read out of the module
# itself, so a `pglite.wasm` bump that moves the static data recomputes
# instead of silently corrupting memory. `Layout#check!` is the tripwire for
# the one value that *is* external.
#
# Section format: https://github.com/WebAssembly/tool-conventions/blob/main/DynamicLinking.md
module PGlite
  # The `WASM_DYLINK_MEM_INFO` subsection: how much static data and how many
  # table slots the module needs the host to reserve for it.
  record Dylink,
    mem_size : UInt32,
    mem_p2align : UInt32,
    table_size : UInt32,
    table_p2align : UInt32 do
    SECTION_NAME = "dylink.0"
    MEM_INFO     = 1_u8

    # Reads the section straight out of the raw module bytes. wasmer exposes
    # no custom-section API, and this is 20 bytes of parsing against a frozen
    # format — cheaper than a dependency.
    def self.parse(wasm : Bytes) : Dylink
      io = IO::Memory.new(wasm, writeable: false)
      magic = Bytes.new(8)
      io.read_fully(magic)
      raise "not a wasm module" unless magic[0, 4] == Bytes[0x00, 0x61, 0x73, 0x6d]

      # dylink.0 is required to be the *first* section, so one custom-section
      # read is enough — no need to walk the whole module.
      section_id = io.read_byte || raise "truncated: no sections"
      raise "expected a custom section first, got id #{section_id}" unless section_id == 0
      section_len = read_uleb(io)
      section_end = io.pos + section_len

      name_len = read_uleb(io)
      name = io.read_string(name_len)
      raise "first custom section is #{name.inspect}, not #{SECTION_NAME.inspect}" unless name == SECTION_NAME

      mem_size = mem_p2align = table_size = table_p2align = nil
      while io.pos < section_end
        subsection_id = io.read_byte.not_nil!
        subsection_len = read_uleb(io)
        subsection_end = io.pos + subsection_len
        if subsection_id == MEM_INFO
          mem_size = read_uleb(io)
          mem_p2align = read_uleb(io)
          table_size = read_uleb(io)
          table_p2align = read_uleb(io)
        end
        io.pos = subsection_end
      end

      raise "#{SECTION_NAME} has no MEM_INFO subsection" unless mem_size && mem_p2align && table_size && table_p2align
      new(mem_size, mem_p2align, table_size, table_p2align)
    end

    private def self.read_uleb(io : IO) : UInt32
      result = 0_u32
      shift = 0
      loop do
        byte = io.read_byte || raise "truncated LEB128"
        result |= (byte & 0x7f).to_u32 << shift
        break if byte & 0x80 == 0
        shift += 7
        raise "LEB128 too long for u32" if shift > 28
      end
      result
    end
  end

  # Where everything lives in the module's 32-bit linear address space.
  #
  # Emscripten's own loader (`dist/index.js` in the npm package — pinned as
  # `packages.pglite-js`, see pglite-embed/flake-module.nix) hands the module
  # these four values as WebAssembly globals. Hosting the module from Crystal
  # means Crystal has to compute them itself. The layout, low to high:
  #
  #     0                       .. MEMORY_BASE     unused (null-pointer trap zone)
  #     MEMORY_BASE             .. data_end        the module's static data
  #     data_end                .. stack_high      the C stack, grows *down*
  #     stack_high (== heap_base) ..               the heap, grows up via sbrk
  struct Layout
    # Emscripten's `GLOBAL_BASE`. Not in the module — it is where the loader
    # chooses to put the main module's data, and 1024 is the default PGlite is
    # built with. The first kilobyte belongs to nobody, so a null-pointer
    # dereference lands somewhere harmless instead of in real data.
    MEMORY_BASE = 1024_u32

    # Slot 0 of the indirect function table stays null, so a call through a
    # null function pointer traps rather than dispatching to whatever landed
    # in slot 0. The Elem segment is emitted at `__table_base`, which means
    # the table must hold TABLE_BASE + table_size entries, not table_size.
    TABLE_BASE = 1_u32

    # Emscripten's `-sSTACK_SIZE`, which is not recorded in the module.
    # PGlite builds with 8 MiB (the default is 64 KiB, nowhere near enough
    # for Postgres' recursive planner and executor).
    DEFAULT_STACK_SIZE = 8_u32 * 1024 * 1024

    # What PGlite's loader passes pglite.wasm for `__stack_pointer` and
    # `__heap_base`. Derived below rather than used; passing it as `expect`
    # is what makes a pglite.wasm upgrade that shifts the layout fail loudly
    # at startup instead of quietly scribbling the stack over static data.
    PGLITE_STACK_HIGH = 11373728_u32

    getter dylink : Dylink
    getter stack_size : UInt32
    # Nil for a module whose loader constants have not been read out of the
    # JS glue — initdb.wasm is instantiated by a different chunk with its own
    # settings, so it gets the derivation without the cross-check.
    getter expect_stack_high : UInt32?

    def initialize(@dylink : Dylink,
                   @stack_size : UInt32 = DEFAULT_STACK_SIZE,
                   @expect_stack_high : UInt32? = nil)
    end

    def memory_base : UInt32
      MEMORY_BASE
    end

    def table_base : UInt32
      TABLE_BASE
    end

    # End of static data, rounded up to 16 the way Emscripten rounds it —
    # *not* to the section's own `mem_p2align`. That field is how a side
    # module tells the loader what alignment to place it at; the main module
    # is simply put at `GLOBAL_BASE`, which is not even 4096-aligned here.
    def data_end : UInt32
      align(memory_base + dylink.mem_size, 16_u32)
    end

    # Top of the stack. The stack grows down from here toward `data_end`, so
    # this is also `__stack_pointer`'s initial value.
    def stack_high : UInt32
      data_end + stack_size
    end

    def stack_pointer : UInt32
      stack_high
    end

    # `GOT.mem.__heap_base`. Mutable, because Emscripten's loader bumps it
    # when it allocates memory for a dynamically-loaded side module. burl
    # loads no side modules, so nothing moves it after startup.
    def heap_base : UInt32
      stack_high
    end

    # Total table slots the module needs: its own `table_size` plus the
    # reserved null slot at index 0.
    def table_size : UInt32
      table_base + dylink.table_size
    end

    def check! : Nil
      expected = expect_stack_high
      return if expected.nil? || stack_high == expected
      raise "derived stack_high/heap_base is #{stack_high}, but PGlite's own loader " \
            "uses #{expected}. The pinned pglite.wasm has changed shape " \
            "(its static data is #{dylink.mem_size} bytes). Re-derive MEMORY_BASE and " \
            "the stack size from dist/index.js (nix build .#pglite-js) before running " \
            "anything against it."
    end

    def to_s(io : IO) : Nil
      io << "memory_base=" << memory_base
      io << " data_end=" << data_end
      io << " stack=[" << data_end << ".." << stack_high << ")"
      io << " heap_base=" << heap_base
      io << " table_base=" << table_base
      io << " table_size=" << table_size
    end

    private def align(value : UInt32, to : UInt32) : UInt32
      (value + to - 1) // to * to
    end
  end
end
