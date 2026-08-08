# The host side of pglite.wasm's and initdb.wasm's imports: the ~60 `env.*`
# syscalls and 13 `wasi_snapshot_preview1.*` calls, implemented against the
# in-memory `VFS` (HANDOFF.md B2/B3).
#
# Two calling conventions live here, and mixing them up is silent corruption
# rather than a crash, so it is worth stating plainly:
#
#   * `env.__syscall_*` return **negative** errno on failure, and a
#     non-negative result on success — the Linux kernel convention.
#   * `wasi_snapshot_preview1.*` return **positive** errno, with `0` for
#     success, and deliver their real result by writing through a pointer.
#
# Both use WASI's errno *numbering* (see `PGlite::Errno`), because Emscripten
# builds musl that way. Every structure layout below was read out of
# ElectricSQL's `dist/index.js` (`packages.pglite-js`) — the runtime these
# modules were actually compiled against — rather than from a kernel header
# that would have been subtly different.
require "wasmer"
require "./vfs"
require "./machine"
require "./paths"

module PGlite
  class Syscalls
    alias Handler = Proc(Array(Wasmer::Value), Array(Wasmer::Value))

    # Emscripten's `struct stat` for wasm32, 96 bytes. Field offsets from
    # `SYSCALLS.doStat`.
    module Stat
      SIZE       = 96
      DEV        =  0 # i32
      MODE       =  4 # i32
      NLINK      =  8 # u32
      UID        = 12 # i32
      GID        = 16 # i32
      RDEV       = 20 # i32
      FILE_SIZE  = 24 # i64
      BLKSIZE    = 32 # i32
      BLOCKS     = 36 # i32
      ATIME_SEC  = 40 # i64
      ATIME_NSEC = 48 # u32
      MTIME_SEC  = 56 # i64
      MTIME_NSEC = 64 # u32
      CTIME_SEC  = 72 # i64
      CTIME_NSEC = 80 # u32
      INO        = 88 # i64
    end

    # `struct linux_dirent64` as Emscripten writes it. The stride is a fixed
    # 280 bytes rather than packed, and the directory offset is counted in
    # whole strides — `__syscall_getdents64` seeks the stream by `n * 280`,
    # so the two have to agree exactly or the second call to a large
    # directory returns the wrong entries.
    module Dirent
      STRIDE = 280
      INO    =   0 # i64
      OFF    =   8 # i64
      RECLEN =  16 # i16
      TYPE   =  18 # i8
      NAME   =  19 # char[256], NUL-terminated

      # d_type values.
      CHR =  2
      DIR =  4
      REG =  8
      LNK = 10
    end

    # WASI `fdstat`, 24 bytes: filetype at 0, flags at 2, rights at 8 and 16.
    module FdStat
      SIZE     = 24
      FILETYPE =  0
      FLAGS    =  2

      CHARACTER_DEVICE = 2
      DIRECTORY        = 3
      REGULAR_FILE     = 4
      SYMBOLIC_LINK    = 7
    end

    # `fcntl` commands Emscripten answers.
    F_DUPFD  =  0
    F_GETFD  =  1
    F_SETFD  =  2
    F_GETFL  =  3
    F_SETFL  =  4
    F_GETLK  = 12
    F_SETLK  = 13
    F_SETLKW = 14

    getter vfs : VFS
    getter machine : Machine
    getter handlers : Hash(String, Handler)

    # Names that were asked for but have no implementation here. Recorded
    # rather than silently stubbed, because "which syscall stopped us" is the
    # only question that matters while this is being built out.
    getter unimplemented = Hash(String, Int32).new(0)

    # Set by `proc_exit`/`exit`. The WASM module unwinds by trapping, so the
    # code has to be stashed somewhere the caller can find it afterwards.
    property exit_code : Int32?

    # Set by `Instance`: calls one of the module's own exports. `mmap` needs
    # `malloc`, which only the module can provide.
    property call_export : Proc(String, Array(Int32), Int32)?

    # Set by `Instance` once it can hand out its own memory and table. Nil for
    # a module that has no business loading libraries.
    property linker : DynamicLinker?

    # `KEY=value` strings, built once — Emscripten asks for the size and the
    # contents in two separate calls and they must agree.
    @environ_strings : Array(String)?
    @temp_ret0 : Int32 = 0
    @started_at : Time::Instant = Time.instant
    @trace : Bool = !ENV["PGLITE_TRACE"]?.nil?

    def initialize(@vfs : VFS, @machine : Machine,
                   @environment : Hash(String, String) = Paths.environment,
                   @program : String = Paths::POSTGRES,
                   @log : IO? = nil)
      @handlers = {} of String => Handler
      register_wasi
      register_file_syscalls
      register_process_syscalls
      register_runtime
    end

    def []?(name : String) : Handler?
      @handlers[name]?
    end

    # ------------------------------------------------------- registration

    # An `env.__syscall_*`: Linux convention, so a raised `VFSError` becomes
    # a negative errno.
    private def kernel(name : String, &block : Array(Wasmer::Value) -> Int32) : Nil
      @handlers["env.#{name}"] = ->(args : Array(Wasmer::Value)) do
        result = begin
          block.call(args)
        rescue error : VFSError
          -error.errno
        end
        trace(name, args, result)
        [Wasmer::Value.new(result, Wasmer::ValueKind::I32)]
      end
    end

    # Set `PGLITE_TRACE=1` to see every syscall with its arguments and result.
    # Indispensable once something goes wrong *inside* Postgres rather than in
    # the host: the syscall log is the only view of what the module believes
    # it is doing.
    private def trace(name : String, args : Array(Wasmer::Value), result : Int32) : Nil
      return unless @trace
      formatted = args.map { |value| value.kind.i32? ? value.as_i.to_s : value.unwrap.to_s }
      @log.try &.puts("  syscall #{name}(#{formatted.join(", ")}) = #{result}")
    end

    # A `wasi_snapshot_preview1.*`: positive errno, 0 for success.
    private def wasi(name : String, &block : Array(Wasmer::Value) -> Int32) : Nil
      @handlers["wasi_snapshot_preview1.#{name}"] = ->(args : Array(Wasmer::Value)) do
        result = begin
          block.call(args)
        rescue error : VFSError
          error.errno
        end
        trace(name, args, result)
        [Wasmer::Value.new(result, Wasmer::ValueKind::I32)]
      end
    end

    private def raw(name : String, kind : Wasmer::ValueKind, &block : Array(Wasmer::Value) -> Wasmer::Value) : Nil
      @handlers[name] = ->(args : Array(Wasmer::Value)) { [block.call(args)] }
    end

    private def void(name : String, &block : Array(Wasmer::Value) -> Nil) : Nil
      @handlers[name] = ->(args : Array(Wasmer::Value)) do
        block.call(args)
        [] of Wasmer::Value
      end
    end

    private def i32(value : Int32) : Wasmer::Value
      Wasmer::Value.new(value, Wasmer::ValueKind::I32)
    end

    private def f64(value : Float64) : Wasmer::Value
      Wasmer::Value.new(value, Wasmer::ValueKind::F64)
    end

    # ------------------------------------------------------------- helpers

    # `openat` and friends take a directory descriptor plus a path. Emscripten
    # calls this `calculateAt`.
    private def resolve_at(dirfd : Int32, path : String, allow_empty : Bool = false) : String
      return path if path.starts_with?('/')
      raise VFSError.new(Errno::ENOENT, path) if path.empty? && !allow_empty
      base = dirfd == VFS::AT_FDCWD ? vfs.cwd : vfs.fd(dirfd).path
      return base if path.empty?
      base.ends_with?('/') ? "#{base}#{path}" : "#{base}/#{path}"
    end

    private def filetype(node : VFS::Node) : Int32
      case
      when node.dir?     then Dirent::DIR
      when node.symlink? then Dirent::LNK
      when node.device?  then Dirent::CHR
      else                    Dirent::REG
      end
    end

    private def write_stat(address : Int32, node : VFS::Node) : Nil
      machine.write_i32(address + Stat::DEV, 1)
      machine.write_i32(address + Stat::MODE, node.mode.to_i32!)
      machine.write_u32(address + Stat::NLINK, 1_u32)
      machine.write_i32(address + Stat::UID, 0)
      machine.write_i32(address + Stat::GID, 0)
      machine.write_i32(address + Stat::RDEV, 0)
      machine.write_i64(address + Stat::FILE_SIZE, node.size)
      machine.write_i32(address + Stat::BLKSIZE, 4096)
      machine.write_i32(address + Stat::BLOCKS, ((node.size + 511) // 512).to_i32!)
      machine.write_i64(address + Stat::ATIME_SEC, node.atime)
      machine.write_u32(address + Stat::ATIME_NSEC, 0_u32)
      machine.write_i64(address + Stat::MTIME_SEC, node.mtime)
      machine.write_u32(address + Stat::MTIME_NSEC, 0_u32)
      machine.write_i64(address + Stat::CTIME_SEC, node.ctime)
      machine.write_u32(address + Stat::CTIME_NSEC, 0_u32)
      machine.write_i64(address + Stat::INO, node.ino.to_i64!)
    end

    # A WASI iovec array: pairs of (pointer, length), 8 bytes each.
    private def each_iovec(address : Int32, count : Int32, &block : Bytes ->) : Nil
      count.times do |i|
        base = address + i * 8
        pointer = machine.read_i32(base)
        length = machine.read_i32(base + 4)
        next if length <= 0
        block.call(machine.slice(pointer, length))
      end
    end

    private def note_unimplemented(name : String) : Nil
      @unimplemented[name] += 1
      @log.try &.puts("pglite: unimplemented syscall #{name}")
    end

    # ---------------------------------------------------------------- WASI

    private def register_wasi : Nil
      wasi("environ_sizes_get") do |a|
        strings = environ_strings
        machine.write_i32(a[0].as_i, strings.size)
        machine.write_i32(a[1].as_i, strings.sum(&.bytesize) + strings.size)
        0
      end

      wasi("environ_get") do |a|
        pointers = a[0].as_i
        buffer = a[1].as_i
        environ_strings.each_with_index do |entry, i|
          machine.write_i32(pointers + i * 4, buffer)
          buffer += machine.write_cstring(buffer, entry, entry.bytesize + 1)
        end
        0
      end

      wasi("fd_close") do |a|
        vfs.close(a[0].as_i)
        0
      end

      wasi("fd_read") do |a|
        fd = a[0].as_i
        total = 0
        short = false
        each_iovec(a[1].as_i, a[2].as_i) do |buffer|
          # Once a read comes back short the file is at its end, so the
          # remaining iovecs are left alone rather than re-reading EOF.
          next if short
          n = vfs.read(fd, buffer)
          total += n
          short = true if n < buffer.size
        end
        machine.write_i32(a[3].as_i, total)
        0
      end

      wasi("fd_write") do |a|
        fd = a[0].as_i
        total = 0
        each_iovec(a[1].as_i, a[2].as_i) { |buffer| total += vfs.write(fd, buffer) }
        machine.write_i32(a[3].as_i, total)
        0
      end

      wasi("fd_pread") do |a|
        fd = a[0].as_i
        offset = a[3].as_i64
        total = 0
        short = false
        each_iovec(a[1].as_i, a[2].as_i) do |buffer|
          next if short
          n = vfs.pread(fd, buffer, offset + total)
          total += n
          short = true if n < buffer.size
        end
        machine.write_i32(a[4].as_i, total)
        0
      end

      wasi("fd_pwrite") do |a|
        fd = a[0].as_i
        offset = a[3].as_i64
        total = 0
        each_iovec(a[1].as_i, a[2].as_i) do |buffer|
          total += vfs.pwrite(fd, buffer, offset + total)
        end
        machine.write_i32(a[4].as_i, total)
        0
      end

      wasi("fd_seek") do |a|
        fd = a[0].as_i
        position = vfs.seek(fd, a[1].as_i64, a[2].as_i)
        machine.write_i64(a[3].as_i, position)
        # Emscripten drops a cached directory listing when the stream is
        # rewound; `readdir` depends on that to restart a scan.
        vfs.fd(fd).dirents = nil if a[1].as_i64 == 0 && a[2].as_i == VFS::SEEK_SET
        0
      end

      # Everything is in memory, so there is nothing to flush. Durability
      # comes from writing a `.burl` file, not from fsync (ADR-0010, and
      # HANDOFF.md E1 is the consequence).
      wasi("fd_sync") do |a|
        vfs.fd(a[0].as_i)
        0
      end

      wasi("fd_fdstat_get") do |a|
        node = vfs.fd(a[0].as_i).node
        type = case
               when node.device?  then FdStat::CHARACTER_DEVICE
               when node.dir?     then FdStat::DIRECTORY
               when node.symlink? then FdStat::SYMBOLIC_LINK
               else                    FdStat::REGULAR_FILE
               end
        machine.write_i8(a[1].as_i + FdStat::FILETYPE, type)
        machine.write_i16(a[1].as_i + FdStat::FLAGS, 0)
        machine.write_i64(a[1].as_i + 8, 0_i64)
        machine.write_i64(a[1].as_i + 16, 0_i64)
        0
      end

      wasi("clock_time_get") do |a|
        # Nanoseconds, for both the realtime and monotonic clocks.
        machine.write_i64(a[2].as_i, Time.utc.to_unix_ns.to_i64)
        0
      end

      wasi("random_get") do |a|
        Random::Secure.random_bytes(machine.slice(a[0].as_i, a[1].as_i))
        0
      end

      void("wasi_snapshot_preview1.proc_exit") { |a| @exit_code = a[0].as_i }
    end

    private def environ_strings : Array(String)
      @environ_strings ||= @environment.map { |key, value| "#{key}=#{value}" }
    end

    # ------------------------------------------------------ file syscalls

    private def register_file_syscalls : Nil
      kernel("__syscall_openat") do |a|
        path = resolve_at(a[0].as_i, machine.cstring(a[1].as_i))
        flags = a[2].as_i
        varargs = a[3].as_i
        mode = varargs == 0 ? 0o666_u32 : (machine.read_i32(varargs) & 0o7777).to_u32
        vfs.open(path, flags, mode)
      end

      kernel("__syscall_stat64") do |a|
        write_stat(a[1].as_i, vfs.lookup(machine.cstring(a[0].as_i)))
        0
      end

      kernel("__syscall_lstat64") do |a|
        write_stat(a[1].as_i, vfs.lookup(machine.cstring(a[0].as_i), follow: false))
        0
      end

      kernel("__syscall_fstat64") do |a|
        write_stat(a[1].as_i, vfs.fd(a[0].as_i).node)
        0
      end

      kernel("__syscall_newfstatat") do |a|
        flags = a[3].as_i
        path = resolve_at(a[0].as_i, machine.cstring(a[1].as_i),
          allow_empty: (flags & 0x1000) != 0) # AT_EMPTY_PATH
        follow = (flags & VFS::AT_SYMLINK_NOFOLLOW) == 0
        write_stat(a[2].as_i, vfs.lookup(path, follow))
        0
      end

      kernel("__syscall_mkdirat") do |a|
        vfs.mkdir(resolve_at(a[0].as_i, machine.cstring(a[1].as_i)), (a[2].as_i & 0o7777).to_u32)
        0
      end

      kernel("__syscall_rmdir") do |a|
        vfs.rmdir(machine.cstring(a[0].as_i))
        0
      end

      kernel("__syscall_unlinkat") do |a|
        path = resolve_at(a[0].as_i, machine.cstring(a[1].as_i))
        (a[2].as_i & VFS::AT_REMOVEDIR) != 0 ? vfs.rmdir(path) : vfs.unlink(path)
        0
      end

      kernel("__syscall_renameat") do |a|
        from = resolve_at(a[0].as_i, machine.cstring(a[1].as_i))
        to = resolve_at(a[2].as_i, machine.cstring(a[3].as_i))
        vfs.rename(from, to)
        0
      end

      kernel("__syscall_symlinkat") do |a|
        target = machine.cstring(a[0].as_i)
        path = resolve_at(a[1].as_i, machine.cstring(a[2].as_i))
        vfs.symlink(target, path)
        0
      end

      kernel("__syscall_readlinkat") do |a|
        path = resolve_at(a[0].as_i, machine.cstring(a[1].as_i))
        target = vfs.readlink(path)
        limit = a[3].as_i
        raise VFSError.new(Errno::EINVAL, path) if limit <= 0
        # readlink does *not* NUL-terminate, and returns bytes written.
        written = Math.min(target.bytesize, limit)
        machine.slice(a[2].as_i, written).copy_from(target.to_slice[0, written])
        written
      end

      kernel("__syscall_chmod") do |a|
        vfs.chmod(machine.cstring(a[0].as_i), (a[1].as_i & 0o7777).to_u32)
        0
      end

      kernel("__syscall_fchmod") do |a|
        node = vfs.fd(a[0].as_i).node
        node.mode = (node.mode & VFS::S_IFMT) | (a[1].as_i & 0o7777).to_u32
        0
      end

      kernel("__syscall_fchmodat2") do |a|
        vfs.chmod(resolve_at(a[0].as_i, machine.cstring(a[1].as_i)), (a[2].as_i & 0o7777).to_u32)
        0
      end

      kernel("__syscall_utimensat") do |a|
        path = resolve_at(a[0].as_i, machine.cstring(a[1].as_i), allow_empty: true)
        times = a[2].as_i
        if times == 0
          stamp = Time.utc.to_unix
          vfs.utimes(path, stamp, stamp)
        else
          # Two `struct timespec`, 16 bytes each: seconds as i64, then
          # nanoseconds. UTIME_NOW/UTIME_OMIT live in the nanoseconds field.
          atime = timespec_at(times, vfs.lookup(path).atime)
          mtime = timespec_at(times + 16, vfs.lookup(path).mtime)
          vfs.utimes(path, atime, mtime)
        end
        0
      end

      kernel("__syscall_truncate64") do |a|
        vfs.truncate(machine.cstring(a[0].as_i), a[1].as_i64)
        0
      end

      kernel("__syscall_ftruncate64") do |a|
        vfs.ftruncate(a[0].as_i, a[1].as_i64)
        0
      end

      kernel("__syscall_fallocate") do |a|
        # offset + length, and the file must be at least that long afterwards.
        fd = a[0].as_i
        wanted = a[2].as_i64 + a[3].as_i64
        vfs.ftruncate(fd, wanted) if vfs.fd(fd).node.size < wanted
        0
      end

      kernel("__syscall_getcwd") do |a|
        limit = a[1].as_i
        raise VFSError.new(Errno::EINVAL, detail: "zero-length getcwd buffer") if limit == 0
        needed = vfs.cwd.bytesize + 1
        raise VFSError.new(Errno::ERANGE, detail: "getcwd buffer too small") if limit < needed
        machine.write_cstring(a[0].as_i, vfs.cwd, limit)
        needed
      end

      kernel("__syscall_chdir") do |a|
        path = machine.cstring(a[0].as_i)
        raise VFSError.new(Errno::ENOTDIR, path) unless vfs.lookup(path).dir?
        vfs.cwd = vfs.absolute(path)
        0
      end

      kernel("__syscall_getdents64") do |a|
        handle = vfs.fd(a[0].as_i)
        address = a[1].as_i
        limit = a[2].as_i

        # Snapshot on first use, the way a real directory stream does — and
        # with "." and ".." prepended, which `VFS#readdir` deliberately does
        # not include but `getdents` must.
        names = handle.dirents ||= [".", ".."] + vfs.readdir(handle.path)

        start = (handle.pos // Dirent::STRIDE).to_i
        finish = Math.min(names.size, start + limit // Dirent::STRIDE)
        written = 0
        (start...finish).each do |index|
          name = names[index]
          raise VFSError.new(Errno::ENAMETOOLONG, name) if name.bytesize > 255
          node = case name
                 when "."  then vfs.lookup(handle.path)
                 when ".." then vfs.lookup("#{handle.path}/..")
                 else           vfs.lookup?("#{handle.path}/#{name}", follow: false)
                 end
          next unless node
          base = address + written
          machine.write_i64(base + Dirent::INO, node.ino.to_i64!)
          machine.write_i64(base + Dirent::OFF, ((index + 1) * Dirent::STRIDE).to_i64)
          machine.write_i16(base + Dirent::RECLEN, Dirent::STRIDE)
          machine.write_i8(base + Dirent::TYPE, filetype(node))
          machine.write_cstring(base + Dirent::NAME, name, 256)
          written += Dirent::STRIDE
        end
        handle.pos = (finish * Dirent::STRIDE).to_i64
        written
      end

      kernel("__syscall_faccessat") do |a|
        path = resolve_at(a[0].as_i, machine.cstring(a[1].as_i))
        # Existence is the only check: there is one user and it owns
        # everything, so R_OK/W_OK/X_OK cannot fail on a node that exists.
        vfs.lookup(path)
        0
      end

      kernel("__syscall_fcntl64") do |a|
        fd = a[0].as_i
        command = a[1].as_i
        varargs = a[2].as_i
        case command
        when F_DUPFD
          lowest = varargs == 0 ? 0 : machine.read_i32(varargs)
          raise VFSError.new(Errno::EINVAL, detail: "negative F_DUPFD target") if lowest < 0
          target = lowest
          while vfs.fd?(target)
            target += 1
          end
          vfs.dup(fd, target)
        when F_GETFD, F_SETFD, F_SETFL
          vfs.fd(fd)
          0
        when F_GETFL
          vfs.fd(fd).flags
        when F_GETLK
          # Report the lock as unheld: F_UNLCK in `l_type`, the first field.
          machine.write_i16(machine.read_i32(varargs), 2)
          0
        when F_SETLK, F_SETLKW
          # A single process cannot contend with itself for a lock.
          vfs.fd(fd)
          0
        else
          -Errno::EINVAL
        end
      end

      kernel("__syscall_ioctl") do |a|
        handle = vfs.fd(a[0].as_i)
        # TCGETS and friends: only a tty answers these, and Postgres uses the
        # result solely to decide whether it is talking to a terminal.
        handle.node.device? ? 0 : -Errno::ENOTTY
      end

      kernel("__syscall_dup") { |a| vfs.dup(a[0].as_i) }

      kernel("__syscall_dup3") do |a|
        from = a[0].as_i
        to = a[1].as_i
        raise VFSError.new(Errno::EINVAL, detail: "dup3 onto itself") if from == to
        vfs.close(to) if vfs.fd?(to)
        vfs.dup(from, to)
      end

      kernel("__syscall_statfs64") do |a|
        # Emscripten reports a fixed, generous filesystem. The only field
        # Postgres reads is the block size.
        address = a[2].as_i
        machine.write_i32(address + 4, 4096)  # f_bsize
        machine.write_i32(address + 40, 4096) # f_frsize
        machine.write_i32(address + 8, 1000000)
        machine.write_i32(address + 12, 500000)
        machine.write_i32(address + 16, 500000)
        machine.write_i32(address + 20, 4096)
        machine.write_i32(address + 24, 1000)
        machine.write_i32(address + 28, 42)
        machine.write_i32(address + 36, 255)
        machine.write_i32(address + 44, 2)
        0
      end

      # Nothing to advise, nothing to sync, and one user who owns everything.
      kernel("__syscall_fadvise64") { |_a| 0 }
      kernel("__syscall_fdatasync") { |a| vfs.fd(a[0].as_i); 0 }
      kernel("__syscall_fchown32") { |_a| 0 }
      kernel("__syscall_fchownat") { |_a| 0 }
    end

    # A `struct timespec` at `address`, honouring UTIME_NOW and UTIME_OMIT.
    private def timespec_at(address : Int32, current : Int64) : Int64
      seconds = machine.read_i64(address)
      nanoseconds = machine.read_i32(address + 8)
      case nanoseconds
      when 1073741823 then Time.utc.to_unix # UTIME_NOW
      when 1073741822 then current          # UTIME_OMIT
      else                 seconds
      end
    end

    # ------------------------------------------------- process and sockets

    private def register_process_syscalls : Nil
      void("env.exit") { |a| @exit_code = a[0].as_i }
      void("env._emscripten_runtime_keepalive_clear") { |_a| }
      kernel("__syscall_pipe") do |a|
        read_fd, write_fd = vfs.pipe
        machine.write_i32(a[0].as_i, read_fd)
        machine.write_i32(a[0].as_i + 4, write_fd)
        0
      end
      void("env.__call_sighandler") { |_a| }
      kernel("_setitimer_js") { |_a| 0 }

      # `--single` never listens on a socket: the wire protocol travels
      # through `pgl_set_rw_cbs` callbacks instead (HANDOFF.md B7). These are
      # imported because the same libc is linked either way, not because this
      # configuration reaches them.
      %w[__syscall_socket __syscall_bind __syscall_connect __syscall_listen
        __syscall_accept4 __syscall_sendto __syscall_recvfrom
        __syscall_getsockopt __syscall__newselect].each do |name|
        kernel(name) do |_a|
          note_unimplemented("env.#{name}")
          -Errno::ENOSYS
        end
      end

      raw("env.getaddrinfo", Wasmer::ValueKind::I32) do |_a|
        note_unimplemented("env.getaddrinfo")
        i32(-Errno::ENOSYS)
      end
      raw("env.getnameinfo", Wasmer::ValueKind::I32) do |_a|
        note_unimplemented("env.getnameinfo")
        i32(-Errno::ENOSYS)
      end

      # Loading a WASM side module. Postgres needs this before a database
      # exists at all — `dict_snowball` is part of the standard catalog — so
      # despite ADR-0009 assuming otherwise, it is on the critical path.
      # See `side_module.cr`.
      raw("env._dlopen_js", Wasmer::ValueKind::I32) do |a|
        if dynamic = linker
          i32(dynamic.dlopen(a[0].as_i))
        else
          note_unimplemented("env._dlopen_js")
          i32(0)
        end
      end
      raw("env._dlsym_js", Wasmer::ValueKind::I32) do |a|
        if dynamic = linker
          i32(dynamic.dlsym(a[0].as_i, a[1].as_i, a[2].as_i))
        else
          note_unimplemented("env._dlsym_js")
          i32(0)
        end
      end
    end

    # ---------------------------------------------------- runtime services

    private def register_runtime : Nil
      # Emscripten's scratch register for the high half of a 64-bit return
      # value crossing a JS boundary. One cell per runtime, shared by the
      # main module and every side module — plpgsql.so imports it (B4a).
      void("env.setTempRet0") { |a| @temp_ret0 = a[0].as_i }
      raw("env.getTempRet0", Wasmer::ValueKind::I32) { |_a| i32(@temp_ret0) }

      raw("env.emscripten_resize_heap", Wasmer::ValueKind::I32) do |a|
        # The argument is an unsigned byte count that may exceed Int32::MAX.
        wanted = a[0].as_i.to_u32.to_i64
        i32(machine.resize_heap(wanted) ? 1 : 0)
      end

      raw("env.emscripten_get_heap_max", Wasmer::ValueKind::I32) do |_a|
        i32(Machine::HEAP_MAX.to_i32!)
      end

      raw("env.emscripten_date_now", Wasmer::ValueKind::F64) do |_a|
        f64(Time.utc.to_unix_ms.to_f)
      end

      # A monotonic millisecond clock. Anchored to a fixed instant taken at
      # construction so it never runs backwards, which is the only property
      # Postgres relies on here.
      raw("env.emscripten_get_now", Wasmer::ValueKind::F64) do |_a|
        f64((Time.instant - @started_at).total_milliseconds)
      end

      # `mmap`, as Emscripten shapes it:
      #   _mmap_js(length, prot, flags, fd, offset, allocated_out, address_out)
      #
      # There is no address space to map into — the module's world is one
      # linear memory — so a mapping is a `malloc` from the module's own heap
      # with the file's bytes copied in, and `munmap` copies them back out
      # for a shared writable mapping. That is what Emscripten's own JS does,
      # and it is enough for Postgres: it wants this for the shared memory
      # segment it insists on creating before it will start at all.
      raw("env._mmap_js", Wasmer::ValueKind::I32) do |a|
        length = a[0].as_i
        prot = a[1].as_i
        _flags = a[2].as_i
        fd = a[3].as_i
        offset = a[4].as_i64
        allocated_out = a[5].as_i
        address_out = a[6].as_i
        i32(mmap(length, prot, fd, offset, allocated_out, address_out))
      end

      raw("env._munmap_js", Wasmer::ValueKind::I32) do |a|
        address = a[0].as_i
        length = a[1].as_i
        prot = a[2].as_i
        flags = a[3].as_i
        fd = a[4].as_i
        offset = a[5].as_i64
        i32(munmap(address, length, prot, flags, fd, offset))
      end

      # TZ is fixed to UTC in `Paths.environment`, so the offsets are zero
      # and both zone names are "UTC". `_tzset_js(timezone, daylight, std,
      # dst)` writes through four pointers.
      void("env._tzset_js") do |a|
        machine.write_i32(a[0].as_i, 0)
        machine.write_i32(a[1].as_i, 0)
        utc = "UTC"
        machine.write_cstring(a[2].as_i, utc, utc.bytesize + 1)
        machine.write_cstring(a[3].as_i, utc, utc.bytesize + 1)
      end

      void("env._localtime_js") { |a| write_tm(a[1].as_i, Time.unix(a[0].as_i64)) }
      void("env._gmtime_js") { |a| write_tm(a[1].as_i, Time.unix(a[0].as_i64)) }

      # `abort()` and a failed assertion both mean the module has given up.
      # Raising here turns into a WASM trap, which is what the caller wants:
      # a stack, not a silently wrong answer.
      void("env._abort_js") { |_a| raise "pglite.wasm called abort()" }
      void("env.__assert_fail") do |a|
        condition = machine.cstring(a[0].as_i)
        file = machine.cstring(a[1].as_i)
        line = a[2].as_i
        function = a[3].as_i == 0 ? "?" : machine.cstring(a[3].as_i)
        raise "pglite.wasm assertion failed: #{condition} at #{file}:#{line} in #{function}"
      end

      # Emscripten's longjmp path. Raising here *is* the implementation: the
      # nearest `invoke_*` trampoline frame rescues it, restores the stack
      # pointer and calls `setThrew`, which is exactly Emscripten's unwind. A
      # longjmp with no invoke frame on the stack is a real failure.
      void("env._emscripten_throw_longjmp") { |_a| raise "pglite.wasm longjmp'd with no invoke_* frame to catch it" }
    end

    PROT_WRITE = 2
    MAP_SHARED = 1

    private def mmap(length : Int32, prot : Int32, fd : Int32, offset : Int64,
                     allocated_out : Int32, address_out : Int32) : Int32
      caller = call_export || return -Errno::ENOSYS
      return -Errno::EINVAL if length <= 0
      address = caller.call("malloc", [length])
      return -Errno::ENOMEM if address == 0

      region = machine.slice(address, length)
      region.fill(0)
      if fd >= 0
        # A file mapping: seed the region from the file. Anything past the end
        # of the file stays zero, which is what mmap guarantees.
        handle = vfs.fd?(fd)
        if handle && (node = handle.node.as?(VFS::FileNode))
          node.blob.read_at(offset, region)
        end
      end

      machine.write_i32(allocated_out, 1)
      machine.write_u32(address_out, address.to_u32!)
      0
    rescue error : VFSError
      -error.errno
    end

    private def munmap(address : Int32, length : Int32, prot : Int32, flags : Int32,
                       fd : Int32, offset : Int64) : Int32
      caller = call_export || return -Errno::ENOSYS
      if fd >= 0 && (flags & MAP_SHARED) != 0 && (prot & PROT_WRITE) != 0
        handle = vfs.fd?(fd)
        if handle && (node = handle.node.as?(VFS::FileNode))
          node.blob.write_at(offset, machine.slice(address, length))
        end
      end
      caller.call("free", [address])
      0
    rescue error : VFSError
      -error.errno
    end

    # Emscripten's `struct tm`, as written by `__localtime_js`.
    private def write_tm(address : Int32, time : Time) : Nil
      machine.write_i32(address + 0, time.second)
      machine.write_i32(address + 4, time.minute)
      machine.write_i32(address + 8, time.hour)
      machine.write_i32(address + 12, time.day)
      machine.write_i32(address + 16, time.month - 1)
      machine.write_i32(address + 20, time.year - 1900)
      machine.write_i32(address + 24, time.day_of_week.to_i % 7)
      machine.write_i32(address + 28, time.day_of_year - 1)
      machine.write_i32(address + 32, 0) # tm_isdst — UTC has no DST
      machine.write_i32(address + 36, 0) # tm_gmtoff
    end
  end
end
