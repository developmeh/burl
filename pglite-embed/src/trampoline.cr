# A way to give a WASM module a callable function pointer to Crystal code.
#
# The problem: `initdb.wasm` takes its `system`/`popen`/`pclose` replacements
# as C function pointers, which in WASM means indices into the module's
# indirect function table. Putting a host function there is the obvious move,
# and wasmer refuses it outright:
#
#     dynamic functions cannot be used in tables or as funcrefs
#     (wasmer lib/api/src/backend/sys/entities/function/mod.rs)
#
# Every host function the C API can build is a "dynamic" one — `wasm_func_new`
# and `wasm_func_new_with_env` have no statically-typed variant — so via the C
# API there is no host function that may be a funcref at all. wasmer's Rust
# API has `Function::new_typed`, which may; the C API does not expose it.
#
# The way around it: a table entry has to hold a *WASM* function, so make one.
# This emits a tiny module — a few hundred bytes, assembled by hand — whose
# only content is N exported functions, each of which does nothing but call
# straight through to an imported host function of the same signature. The
# exports are ordinary static WASM functions, so wasmer is happy to put them
# in a table; the host function they forward to is an import, where dynamic
# functions are perfectly legal.
#
# Hand-assembling a WASM module is less alarming than it sounds: the binary
# format is small and stable, and this uses about eight opcodes of it. The
# alternative was a second WASM runtime.
module PGlite
  module Trampoline
    # Binary format constants — https://webassembly.github.io/spec/core/binary/
    MAGIC   = Bytes[0x00, 0x61, 0x73, 0x6d]
    VERSION = Bytes[0x01, 0x00, 0x00, 0x00]

    SECTION_TYPE     =  1_u8
    SECTION_IMPORT   =  2_u8
    SECTION_FUNCTION =  3_u8
    SECTION_EXPORT   =  7_u8
    SECTION_CODE     = 10_u8

    TYPE_I32      = 0x7f_u8
    TYPE_FUNCTION = 0x60_u8
    KIND_FUNCTION = 0x00_u8
    OP_LOCAL_GET  = 0x20_u8
    OP_CALL       = 0x10_u8
    OP_END        = 0x0b_u8

    NAMESPACE = "host"

    # Name of the exported forwarder for callback `index`.
    def self.export_name(index : Int32) : String
      "t#{index}"
    end

    # Name of the host function import that forwarder `index` calls.
    def self.import_name(index : Int32) : String
      "h#{index}"
    end

    # Builds the module. `arities` is the number of `i32` parameters each
    # callback takes; every one returns a single `i32`, which covers all three
    # of `system`, `popen` and `pclose`.
    def self.build(arities : Array(Int32)) : Bytes
      raise "no trampolines requested" if arities.empty?

      # One function type per distinct arity, deduplicated so the type
      # section stays minimal and the indices are easy to follow.
      distinct = arities.uniq.sort!
      type_index = distinct.each_with_index.to_h

      io = IO::Memory.new
      io.write(MAGIC)
      io.write(VERSION)

      section(io, SECTION_TYPE) do |body|
        uleb(body, distinct.size)
        distinct.each do |arity|
          body.write_byte(TYPE_FUNCTION)
          uleb(body, arity)
          arity.times { body.write_byte(TYPE_I32) }
          uleb(body, 1)
          body.write_byte(TYPE_I32)
        end
      end

      section(io, SECTION_IMPORT) do |body|
        uleb(body, arities.size)
        arities.each_with_index do |arity, index|
          name(body, NAMESPACE)
          name(body, import_name(index))
          body.write_byte(KIND_FUNCTION)
          uleb(body, type_index[arity])
        end
      end

      section(io, SECTION_FUNCTION) do |body|
        uleb(body, arities.size)
        arities.each { |arity| uleb(body, type_index[arity]) }
      end

      section(io, SECTION_EXPORT) do |body|
        uleb(body, arities.size)
        arities.each_with_index do |_, index|
          name(body, export_name(index))
          body.write_byte(KIND_FUNCTION)
          # Defined functions come after the imported ones in the index space.
          uleb(body, arities.size + index)
        end
      end

      section(io, SECTION_CODE) do |body|
        uleb(body, arities.size)
        arities.each_with_index do |arity, index|
          code = IO::Memory.new
          uleb(code, 0) # no locals
          arity.times do |parameter|
            code.write_byte(OP_LOCAL_GET)
            uleb(code, parameter)
          end
          code.write_byte(OP_CALL)
          uleb(code, index) # the matching import
          code.write_byte(OP_END)
          bytes = code.to_slice
          uleb(body, bytes.size)
          body.write(bytes)
        end
      end

      io.to_slice
    end

    private def self.section(io : IO, id : UInt8, &) : Nil
      body = IO::Memory.new
      yield body
      bytes = body.to_slice
      io.write_byte(id)
      uleb(io, bytes.size)
      io.write(bytes)
    end

    private def self.name(io : IO, value : String) : Nil
      uleb(io, value.bytesize)
      io.write(value.to_slice)
    end

    private def self.uleb(io : IO, value : Int32) : Nil
      raise "negative LEB128" if value < 0
      remaining = value
      loop do
        byte = (remaining & 0x7f).to_u8
        remaining >>= 7
        if remaining == 0
          io.write_byte(byte)
          break
        end
        io.write_byte(byte | 0x80_u8)
      end
    end
  end
end
