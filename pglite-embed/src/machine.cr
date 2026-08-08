# Typed access to a WASM module's linear memory from Crystal.
#
# Every pointer a syscall receives is an offset into this, so this is the
# boundary where a bad address has to become an error rather than a segfault
# in the host process. `slice` bounds-checks and raises `EFAULT`, which the
# syscall layer already knows how to return.
require "wasmer"
require "./vfs"

module PGlite
  class Machine
    # Emscripten's own ceiling: `getHeapMax()` returns 2 GiB, which is also
    # the most a 32-bit `size_t` can address.
    HEAP_MAX = 2147483648_i64

    PAGE_SIZE = 65536

    getter memory : Wasmer::Memory

    def initialize(@memory : Wasmer::Memory)
    end

    # Re-fetched rather than cached: `grow` can move the backing allocation,
    # and a stale slice would silently read freed memory.
    def bytes : Bytes
      memory.data
    end

    def size : Int32
      memory.bytesize.to_i
    end

    def slice(address : Int32, length : Int32) : Bytes
      raise VFSError.new(Errno::EFAULT, detail: "address #{address} length #{length}") if address < 0 || length < 0
      all = bytes
      raise VFSError.new(Errno::EFAULT, detail: "address #{address} length #{length} past #{all.size}") if address.to_i64 + length > all.size
      all[address, length]
    end

    # WASM linear memory is little-endian by specification, independent of
    # whatever the host is.
    def read_i32(address : Int32) : Int32
      IO::ByteFormat::LittleEndian.decode(Int32, slice(address, 4))
    end

    def read_u32(address : Int32) : UInt32
      IO::ByteFormat::LittleEndian.decode(UInt32, slice(address, 4))
    end

    def read_i64(address : Int32) : Int64
      IO::ByteFormat::LittleEndian.decode(Int64, slice(address, 8))
    end

    def write_i8(address : Int32, value : Int32) : Nil
      slice(address, 1)[0] = value.to_u8!
    end

    def write_i16(address : Int32, value : Int32) : Nil
      IO::ByteFormat::LittleEndian.encode(value.to_i16!, slice(address, 2))
    end

    def write_i32(address : Int32, value : Int32) : Nil
      IO::ByteFormat::LittleEndian.encode(value, slice(address, 4))
    end

    def write_u32(address : Int32, value : UInt32) : Nil
      IO::ByteFormat::LittleEndian.encode(value, slice(address, 4))
    end

    def write_i64(address : Int32, value : Int64) : Nil
      IO::ByteFormat::LittleEndian.encode(value, slice(address, 8))
    end

    # A NUL-terminated C string. Bounded by the end of memory rather than
    # scanning forever if the terminator is missing.
    def cstring(address : Int32) : String
      raise VFSError.new(Errno::EFAULT, detail: "null pointer") if address == 0
      all = bytes
      raise VFSError.new(Errno::EFAULT, detail: "address #{address}") if address < 0 || address >= all.size
      tail = all[address, all.size - address]
      length = tail.index(0_u8) || raise VFSError.new(Errno::EFAULT, detail: "unterminated string at #{address}")
      String.new(tail[0, length])
    end

    # Writes `value` plus its NUL terminator, truncating to `limit` bytes
    # total. Returns the number of bytes the whole string *would* have taken,
    # which is what `getcwd` and `readlink` need to report.
    def write_cstring(address : Int32, value : String, limit : Int32) : Int32
      needed = value.bytesize + 1
      return needed if limit <= 0
      copied = Math.min(value.bytesize, limit - 1)
      slice(address, copied).copy_from(value.to_slice[0, copied]) if copied > 0
      write_i8(address + copied, 0)
      needed
    end

    # Grows linear memory to at least `wanted` bytes. Returns false rather
    # than raising, because that is what `emscripten_resize_heap` reports and
    # malloc is expected to cope with it.
    def resize_heap(wanted : Int64) : Bool
      return true if wanted <= size
      return false if wanted > HEAP_MAX
      target = ((wanted + PAGE_SIZE - 1) // PAGE_SIZE) * PAGE_SIZE
      delta = ((target - size) // PAGE_SIZE).to_u32
      # Straight to the C API: wasmer-crystal's `Memory#grow` passes its
      # `Pages` wrapper where the binding declares a `UInt32`, so it does not
      # compile.
      Wasmer::LibWasmer.wasm_memory_grow(memory, delta)
    end
  end
end
