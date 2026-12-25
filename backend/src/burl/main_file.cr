# `sqlite3_file_control`, which `Burl::MainFile` calls. The shard does not
# bind it; the `lib` is reopened rather than declared afresh, as
# `database.cr` does for `db_config`.
lib LibSQLite3
  SQLITE_FCNTL_FILE_POINTER =  7
  SQLITE_FCNTL_VFS_POINTER  = 27

  fun file_control = sqlite3_file_control(db : SQLite3, db_name : UInt8*, op : Int32, arg : Void*) : Int32
end

module Burl
  # The main database file of one SQLite connection, read and written
  # through SQLite's own descriptor.
  #
  # `Database#save` truncates the `.burl` and appends the ZIP tail
  # (ADR-0011), and it must not do that through a descriptor of its own.
  # POSIX record locks belong to the process, so closing any descriptor of
  # the file releases every lock the process holds on it, SQLite's SHARED
  # lock included, while SQLite's bookkeeping goes on saying it is held.
  # A peer that closes next then believes it is the last connection,
  # checkpoints and unlinks `-wal` and `-shm` under this one: its
  # `data_version` stops moving and its later commits go to a WAL nobody
  # else reads (`shared_lock_spec.cr`; plan 285, lane-cliadopt). Going
  # through SQLite's descriptor opens and closes nothing.
  #
  # Valid while the connection it came from is open.
  class MainFile
    # An `IO::Error`, as a failed write through a `File` was before this
    # class, so a caller that rescues a failed save still does.
    class Error < IO::Error
      # SQLite's result code, so a full disk can be told from a failed one.
      getter code : Int32

      def initialize(path : String, op : String, @code : Int32)
        super("#{op} on #{path}: SQLite I/O error #{code}")
      end
    end

    def self.of(conn : SQLite3::Connection, path : String) : MainFile
      file = Pointer(Void).null
      code = LibSQLite3.file_control(conn.to_unsafe, "main", LibSQLite3::SQLITE_FCNTL_FILE_POINTER,
        pointerof(file).as(Void*))
      raise Error.new(path, "SQLITE_FCNTL_FILE_POINTER", code) unless code.zero? && file
      new(file, path)
    end

    # The device and inode of the file this connection has open, read
    # with `fstat` on SQLite's own descriptor, so a rename onto the path
    # cannot change the answer. Nil when the connection's VFS is not
    # SQLite's `unix` family, whose file layout this reads, and for a
    # connection that is not SQLite's; the caller then falls back to a
    # `stat` of the path (`Database#initialize`).
    def self.key_of(conn : DB::Connection) : {UInt64, UInt64}?
      {% unless flag?(:bits64) %}
        return nil # the slot offsets below are 64-bit ones
      {% end %}
      return nil unless conn.is_a?(SQLite3::Connection)
      handle = conn.to_unsafe
      vfs = Pointer(Void).null
      return nil unless LibSQLite3.file_control(handle, "main", LibSQLite3::SQLITE_FCNTL_VFS_POINTER,
                          pointerof(vfs).as(Void*)).zero? && vfs
      # `sqlite3_vfs` opens with three ints and `pNext`, so on 64-bit its
      # name is the fourth pointer-sized slot and `szOsFile` the second int.
      name = String.new(vfs.as(UInt8**)[VFS_NAME])
      return nil unless name == "unix" || name.starts_with?("unix-")
      return nil if vfs.as(Int32*)[VFS_SZ_OS_FILE] < UNIX_FILE_HEAD
      file = Pointer(Void).null
      return nil unless LibSQLite3.file_control(handle, "main", LibSQLite3::SQLITE_FCNTL_FILE_POINTER,
                          pointerof(file).as(Void*)).zero? && file
      descriptor = (file.as(Void**) + UNIX_FILE_H).as(Int32*).value
      return nil if descriptor < 0
      return nil unless LibC.fstat(descriptor, out stat).zero?
      {stat.st_dev.to_u64, stat.st_ino.to_u64}
    end

    # Slots `.key_of` reads. `unixFile`, which `sqlite3.h` does not
    # declare, begins with `pMethod`, `pVfs` and `pInode`, so its
    # descriptor `h` is the fourth pointer-sized slot, and the head up to
    # and including it is 28 bytes (`os_unix.c`). `main_file_spec.cr`
    # checks the descriptor read against `/proc/self/fd`.
    VFS_SZ_OS_FILE =  1
    VFS_NAME       =  3
    UNIX_FILE_H    =  3
    UNIX_FILE_HEAD = 28

    def initialize(@file : Void*, @path : String)
    end

    def size : Int64
      bytes = 0_i64
      check("xFileSize", Proc(Void*, Int64*, Int32).new(method_at(X_FILE_SIZE), Pointer(Void).null).call(@file, pointerof(bytes)))
      bytes
    end

    # The most one `xRead` or `xWrite` is asked to move: the largest page
    # SQLite itself ever moves in one call. A 6 MB tail written in one
    # call came back `SQLITE_FULL` under SQLite 3.53.3
    # (`concurrency_spec.cr`'s #311 example, 2026-10-16).
    CHUNK = 65536

    def read_at(offset : Int64, buffer : Bytes) : Nil
      each_chunk(offset, buffer) do |at, part|
        check("xRead", Proc(Void*, Void*, Int32, Int64, Int32).new(method_at(X_READ), Pointer(Void).null).call(@file, part.to_unsafe.as(Void*), part.size, at))
      end
    end

    def write_at(offset : Int64, bytes : Bytes) : Nil
      each_chunk(offset, bytes) do |at, part|
        check("xWrite", Proc(Void*, Void*, Int32, Int64, Int32).new(method_at(X_WRITE), Pointer(Void).null).call(@file, part.to_unsafe.as(Void*), part.size, at))
      end
    end

    # Exact only while nobody sets `SQLITE_FCNTL_CHUNK_SIZE` on the
    # connection: with a chunk size, the unix VFS rounds a truncate up to
    # a whole chunk, and the tail would land after the padding. burl sets
    # none.
    def truncate(size : Int64) : Nil
      check("xTruncate", Proc(Void*, Int64, Int32).new(method_at(X_TRUNCATE), Pointer(Void).null).call(@file, size))
    end

    private def each_chunk(offset : Int64, bytes : Bytes, &) : Nil
      done = 0
      while done < bytes.size
        part = bytes[done, Math.min(CHUNK, bytes.size - done)]
        yield offset + done, part
        done += part.size
      end
    end

    # Slots of `sqlite3_io_methods`, read as an array of pointers: in
    # `sqlite3.h`'s order, `iVersion` (an `int`, padded to a pointer on
    # 64-bit and the size of one on 32-bit), `xClose`, `xRead`, `xWrite`,
    # `xTruncate`, `xSync`, `xFileSize`.
    X_READ      = 2
    X_WRITE     = 3
    X_TRUNCATE  = 4
    X_FILE_SIZE = 6

    # A `sqlite3_file` begins with its `sqlite3_io_methods*`, for every VFS.
    private def method_at(slot : Int32) : Void*
      @file.as(Void**).value.as(Void**)[slot]
    end

    private def check(op : String, code : Int32) : Nil
      raise Error.new(@path, op, code) unless code.zero?
    end
  end
end
