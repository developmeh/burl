# An in-memory POSIX-ish filesystem, and the thing burl's file syscalls are
# implemented against (HANDOFF.md B2).
#
# Why in-memory rather than passing the syscalls through to the real one:
# because the filesystem *is* the database file. ADR-0010 says one burl
# database is one portable file; hosting PGlite from Crystal means Crystal
# owns the filesystem PGlite runs on, so "save" is "serialise this subtree"
# and "open" is "deserialise into this subtree" (see `burl_file.cr`). Passing
# through to the host would give the datadir-as-a-directory model that
# ADR-0010 exists to avoid.
#
# It also collapses a problem PGlite's JS runtime has to solve: initdb is a
# separate WASM module, and the JS mounts the main module's filesystem into
# it over PROXYFS. Two modules, one `VFS` instance, no proxying.
#
# Scope: what Postgres actually asks for. No permissions enforcement (there is
# one user), no hard links, no mmap of file contents. Symlinks are stored and
# resolved because initdb creates them.
module PGlite
  # errno values, **WASI numbering, not Linux's**.
  #
  # This is the single most dangerous constant table in the project to get
  # wrong, and the obvious choice is the wrong one. Emscripten builds musl
  # against WASI's errno assignments, so inside pglite.wasm `ENOENT` is 44,
  # not 2 — and 2 is `EACCES`. A syscall layer that returned Linux numbers
  # would have Postgres read "permission denied" every time a file was
  # missing, which is exactly the kind of failure that looks like a
  # filesystem bug for a week.
  #
  # Taken from `ERRNO_CODES` in ElectricSQL's own `dist/index.js`
  # (`packages.pglite-js`), i.e. from the runtime this module was built
  # against, not from a WASI spec that might have moved.
  #
  # Crystal's stdlib `Errno` enum is deliberately not used: it carries the
  # *host's* numbering, which would be right on Linux by accident and wrong
  # on macOS, for a value that has nothing to do with the host at all.
  module Errno
    EACCES       =   2
    EAGAIN       =   6
    EBADF        =   8
    EEXIST       =  20
    EFAULT       =  21
    EINTR        =  27
    EINVAL       =  28
    EISDIR       =  31
    ELOOP        =  32
    EMFILE       =  33
    ENAMETOOLONG =  37
    ENFILE       =  41
    ENOENT       =  44
    ENOMEM       =  48
    ENOSPC       =  51
    ENOSYS       =  52
    ENOTDIR      =  54
    ENOTEMPTY    =  55
    ENOTTY       =  59
    EOVERFLOW    =  61
    EPERM        =  63
    EPIPE        =  64
    ERANGE       =  68
    EROFS        =  69
    ESPIPE       =  70
    EXDEV        =  75
    ENOTSUP      = 138
  end

  # Raised by every `VFS` operation that fails. The syscall layer turns it
  # into `-errno`; nothing else should be catching it.
  class VFSError < Exception
    getter errno : Int32
    getter path : String?

    def initialize(@errno : Int32, @path : String? = nil, detail : String? = nil)
      super(String.build { |s|
        s << "errno " << @errno
        s << " for " << @path if @path
        s << ": " << detail if detail
      })
    end
  end

  class VFS
    # st_mode type bits.
    S_IFMT  = 0o170000
    S_IFREG = 0o100000
    S_IFDIR = 0o040000
    S_IFLNK = 0o120000
    S_IFCHR = 0o020000
    S_IFIFO = 0o010000

    # `open` flags, Linux numbering (what Emscripten's musl passes through).
    O_ACCMODE   =       0o3
    O_RDONLY    =         0
    O_WRONLY    =       0o1
    O_RDWR      =       0o2
    O_CREAT     =     0o100
    O_EXCL      =     0o200
    O_NOCTTY    =     0o400
    O_TRUNC     =    0o1000
    O_APPEND    =    0o2000
    O_NONBLOCK  =    0o4000
    O_DIRECTORY =  0o200000
    O_NOFOLLOW  =  0o400000
    O_CLOEXEC   = 0o2000000

    # `openat`/`fstatat` "resolve relative to cwd" sentinel.
    AT_FDCWD            =  -100
    AT_SYMLINK_NOFOLLOW = 0x100
    AT_REMOVEDIR        = 0x200

    SEEK_SET = 0
    SEEK_CUR = 1
    SEEK_END = 2

    # A resolution that walks through more than this many symlinks is a loop.
    SYMLINK_MAX = 40

    # Growable byte storage for one regular file.
    #
    # Deliberately not `IO::Memory`: writes here are random-access (`pwrite`
    # at an arbitrary offset, possibly past the end, which must zero-fill the
    # gap) rather than stream-shaped, and the syscall layer needs to hand out
    # the raw slice without copying.
    class Blob
      getter size : Int32

      def initialize
        @buf = Bytes.new(0)
        @size = 0
      end

      def self.from(bytes : Bytes) : Blob
        blob = new
        blob.write_at(0, bytes)
        blob
      end

      # A view of the live content. Invalidated by any write that grows the
      # buffer, so don't hold it across one.
      def to_slice : Bytes
        @buf[0, @size]
      end

      def read_at(offset : Int64, dst : Bytes) : Int32
        return 0 if offset >= @size || dst.empty?
        n = Math.min(dst.size, @size - offset).to_i
        dst[0, n].copy_from(@buf[offset.to_i, n])
        n
      end

      def write_at(offset : Int64, src : Bytes) : Int32
        return 0 if src.empty?
        finish = offset + src.size
        raise VFSError.new(Errno::ENOSPC, detail: "file would exceed 2 GiB") if finish > Int32::MAX
        grow(finish.to_i)
        # Anything between the old end and `offset` is a hole, and holes read
        # as zero. `grow` zeroes on reallocation but not when the buffer
        # already had the capacity, so zero it explicitly.
        @buf[@size, (offset - @size).to_i].fill(0) if offset > @size
        @buf[offset.to_i, src.size].copy_from(src)
        @size = finish.to_i if finish > @size
        src.size
      end

      def truncate(new_size : Int64) : Nil
        raise VFSError.new(Errno::EINVAL, detail: "negative size") if new_size < 0
        raise VFSError.new(Errno::ENOSPC, detail: "file would exceed 2 GiB") if new_size > Int32::MAX
        n = new_size.to_i
        if n > @size
          grow(n)
          @buf[@size, n - @size].fill(0)
        end
        @size = n
      end

      private def grow(needed : Int32) : Nil
        return if needed <= @buf.size
        # Double, so repeated small appends stay amortised — Postgres writes
        # 8 KiB pages into files that end up megabytes long.
        capacity = Math.max(needed, Math.max(@buf.size * 2, 4096))
        bigger = Bytes.new(capacity)
        bigger.copy_from(@buf[0, @size]) if @size > 0
        @buf = bigger
      end
    end

    abstract class Node
      property mode : UInt32
      # Whole seconds since the epoch. Postgres only ever compares these.
      property mtime : Int64
      property ctime : Int64
      property atime : Int64
      getter ino : UInt64

      def initialize(@mode : UInt32, @ino : UInt64, now : Int64)
        @mtime = now
        @ctime = now
        @atime = now
      end

      abstract def size : Int64

      def dir?
        (mode & S_IFMT) == S_IFDIR
      end

      def file?
        (mode & S_IFMT) == S_IFREG
      end

      def symlink?
        (mode & S_IFMT) == S_IFLNK
      end

      def device?
        (mode & S_IFMT) == S_IFCHR
      end

      def pipe?
        (mode & S_IFMT) == S_IFIFO
      end
    end

    class FileNode < Node
      getter blob : Blob

      def initialize(mode : UInt32, ino : UInt64, now : Int64, @blob : Blob = Blob.new)
        super(mode, ino, now)
      end

      def size : Int64
        blob.size.to_i64
      end
    end

    class DirNode < Node
      getter children = {} of String => Node

      def size : Int64
        # Real filesystems report a block-ish size here; Postgres never uses
        # it, but zero looks like a corrupt directory to some callers.
        4096_i64
      end
    end

    class SymlinkNode < Node
      getter target : String

      def initialize(mode : UInt32, ino : UInt64, now : Int64, @target : String)
        super(mode, ino, now)
      end

      def size : Int64
        target.bytesize.to_i64
      end
    end

    # An anonymous pipe. Postgres creates one for its own latch/self-pipe
    # before it will start at all, so `pipe()` returning ENOSYS stops it with
    # "FATAL: pipe() failed" long before anything interesting happens.
    #
    # Nothing here blocks: there is exactly one thread, so a read that waited
    # for a writer would wait forever. An empty pipe reads as end-of-file,
    # which is the honest answer when no other execution context exists to
    # fill it.
    class PipeNode < Node
      def initialize(mode : UInt32, ino : UInt64, now : Int64)
        super(mode, ino, now)
        @buffer = Deque(UInt8).new
      end

      def size : Int64
        @buffer.size.to_i64
      end

      def read(dst : Bytes) : Int32
        count = Math.min(dst.size, @buffer.size)
        count.times { |i| dst[i] = @buffer.shift }
        count
      end

      def write(src : Bytes) : Int32
        src.each { |byte| @buffer << byte }
        src.size
      end
    end

    # /dev/null and the tty streams. Reads and writes go to the host rather
    # than to storage, so these never appear in a saved `.burl` file.
    class DeviceNode < Node
      getter on_read : Proc(Bytes, Int32)
      getter on_write : Proc(Bytes, Int32)

      def initialize(mode : UInt32, ino : UInt64, now : Int64, @on_read : Proc(Bytes, Int32), @on_write : Proc(Bytes, Int32))
        super(mode, ino, now)
      end

      def size : Int64
        0_i64
      end
    end

    # One entry in the descriptor table.
    class FD
      getter node : Node
      property pos : Int64
      getter flags : Int32
      # The path it was opened by. Needed because `openat` resolves a
      # relative path against a *directory descriptor*, and because
      # `getdents64` re-reads the directory by path rather than by node.
      getter path : String
      # Snapshot of the directory's names, taken on the first getdents call.
      # POSIX lets a directory stream miss concurrent changes, and Postgres
      # deletes entries while scanning (it does exactly that when cleaning up
      # after a crash), which is unsafe against a live hash.
      property dirents : Array(String)?

      def initialize(@node : Node, @flags : Int32, @path : String = "", @pos : Int64 = 0_i64)
      end

      def readable?
        (flags & O_ACCMODE) != O_WRONLY
      end

      def writable?
        (flags & O_ACCMODE) != O_RDONLY
      end
    end

    getter root : DirNode
    property cwd : String

    # Whole seconds since the epoch, supplied by the caller rather than read
    # from the clock, so a `.burl` round-trip in a spec is reproducible.
    property now : Int64

    def initialize(@now : Int64 = 0_i64)
      @next_ino = 1_u64
      @root = DirNode.new((S_IFDIR | 0o755).to_u32, next_ino, @now)
      @cwd = "/"
      @fds = {} of Int32 => FD
      @next_fd = 3
    end

    protected def next_ino : UInt64
      ino = @next_ino
      @next_ino += 1
      ino
    end

    # ------------------------------------------------------------- lookup

    # Splits an absolute or cwd-relative path into components, discarding
    # "." and resolving ".." lexically. ".." is applied to the accumulated
    # component list rather than to the resolved node, which matches how
    # Linux resolves it for everything Postgres does and avoids a second
    # walk per component.
    private def split(path : String) : Array(String)
      raise VFSError.new(Errno::ENOENT, path, "empty path") if path.empty?
      base = path.starts_with?('/') ? [] of String : split_absolute(cwd)
      path.split('/').each do |part|
        case part
        when "", "." then next
        when ".."    then base.pop?
        else              base << part
        end
      end
      base
    end

    private def split_absolute(path : String) : Array(String)
      path.split('/').reject { |p| p.empty? || p == "." }
    end

    # Resolves every component but the last, returning the containing
    # directory and the final name. The parent is always followed through
    # symlinks; the caller decides about the last component.
    private def resolve_parent(path : String) : {DirNode, String}
      parts = split(path)
      raise VFSError.new(Errno::EINVAL, path, "cannot operate on the root itself") if parts.empty?
      name = parts.pop
      dir = walk(parts, path, 0)
      {dir, name}
    end

    private def walk(parts : Array(String), original : String, depth : Int32) : DirNode
      raise VFSError.new(Errno::ELOOP, original) if depth > SYMLINK_MAX
      node : Node = @root
      parts.each_with_index do |part, i|
        dir = node.as?(DirNode) || raise VFSError.new(Errno::ENOTDIR, original)
        child = dir.children[part]? || raise VFSError.new(Errno::ENOENT, original)
        if link = child.as?(SymlinkNode)
          # Re-resolve from the link target, then continue with what's left.
          prefix = link.target.starts_with?('/') ? [] of String : parts[0, i]
          rest = split_absolute(link.target)
          node = walk(prefix + rest, original, depth + 1)
        else
          node = child
        end
      end
      node.as?(DirNode) || raise VFSError.new(Errno::ENOTDIR, original)
    end

    # The node at `path`, or nil if the final component doesn't exist.
    # Intermediate components that don't exist are still an error — that
    # distinction is what tells `open(O_CREAT)` whether to create.
    def lookup?(path : String, follow : Bool = true, depth : Int32 = 0) : Node?
      parts = split(path)
      return @root if parts.empty?
      dir, name = resolve_parent(path)
      node = dir.children[name]?
      return nil unless node
      if follow && (link = node.as?(SymlinkNode))
        raise VFSError.new(Errno::ELOOP, path) if depth > SYMLINK_MAX
        target = link.target.starts_with?('/') ? link.target : join(parent_of(path), link.target)
        return lookup?(target, true, depth + 1)
      end
      node
    end

    def lookup(path : String, follow : Bool = true) : Node
      lookup?(path, follow) || raise VFSError.new(Errno::ENOENT, path)
    end

    def exists?(path : String) : Bool
      !lookup?(path).nil?
    rescue VFSError
      false
    end

    # The canonical absolute form of `path`: rooted at `/`, relative to `cwd`
    # if it wasn't already, with `.` and `..` folded out.
    def absolute(path : String) : String
      parts = split(path)
      parts.empty? ? "/" : "/#{parts.join('/')}"
    end

    private def parent_of(path : String) : String
      parts = split(path)
      parts.pop?
      "/" + parts.join("/")
    end

    private def join(dir : String, name : String) : String
      dir.ends_with?('/') ? "#{dir}#{name}" : "#{dir}/#{name}"
    end

    # --------------------------------------------------------- directories

    def mkdir(path : String, mode : UInt32 = 0o755_u32) : Nil
      dir, name = resolve_parent(path)
      raise VFSError.new(Errno::EEXIST, path) if dir.children.has_key?(name)
      dir.children[name] = DirNode.new((S_IFDIR | (mode & 0o7777)).to_u32, next_ino, now)
      touch(dir)
    end

    # Every ancestor too, and an existing directory is not an error. Not a
    # syscall — this is for setting up a tree from Crystal.
    def mkdir_p(path : String, mode : UInt32 = 0o755_u32) : Nil
      built = ""
      split(path).each do |part|
        built = "#{built}/#{part}"
        mkdir(built, mode) unless exists?(built)
      end
    end

    def rmdir(path : String) : Nil
      dir, name = resolve_parent(path)
      node = dir.children[name]? || raise VFSError.new(Errno::ENOENT, path)
      target = node.as?(DirNode) || raise VFSError.new(Errno::ENOTDIR, path)
      raise VFSError.new(Errno::ENOTEMPTY, path) unless target.children.empty?
      dir.children.delete(name)
      touch(dir)
    end

    def readdir(path : String) : Array(String)
      node = lookup(path)
      dir = node.as?(DirNode) || raise VFSError.new(Errno::ENOTDIR, path)
      dir.children.keys
    end

    # ---------------------------------------------------------- open/close

    def open(path : String, flags : Int32, mode : UInt32 = 0o644_u32) : Int32
      follow = (flags & O_NOFOLLOW) == 0
      node = lookup?(path, follow)

      if node.nil?
        raise VFSError.new(Errno::ENOENT, path) if (flags & O_CREAT) == 0
        dir, name = resolve_parent(path)
        node = FileNode.new((S_IFREG | (mode & 0o7777)).to_u32, next_ino, now)
        dir.children[name] = node
        touch(dir)
      elsif (flags & (O_CREAT | O_EXCL)) == (O_CREAT | O_EXCL)
        raise VFSError.new(Errno::EEXIST, path)
      end

      raise VFSError.new(Errno::ENOTDIR, path) if (flags & O_DIRECTORY) != 0 && !node.dir?
      if node.dir? && (flags & O_ACCMODE) != O_RDONLY
        raise VFSError.new(Errno::EISDIR, path)
      end

      if (flags & O_TRUNC) != 0 && (file = node.as?(FileNode))
        file.blob.truncate(0_i64)
        touch(file)
      end

      fd = FD.new(node, flags, absolute(path))
      fd.pos = node.size if (flags & O_APPEND) != 0 && node.file?
      allocate_fd(fd)
    end

    private def allocate_fd(fd : FD) : Int32
      number = @next_fd
      while @fds.has_key?(number)
        number += 1
      end
      @next_fd = number + 1
      @fds[number] = fd
      number
    end

    def close(fd : Int32) : Nil
      @fds.delete(fd) || raise VFSError.new(Errno::EBADF, detail: "fd #{fd}")
    end

    def fd(number : Int32) : FD
      @fds[number]? || raise VFSError.new(Errno::EBADF, detail: "fd #{number}")
    end

    def fd?(number : Int32) : FD?
      @fds[number]?
    end

    # dup/dup3: a second descriptor onto the same node. The position is
    # shared in POSIX; here it is copied, which is the same thing for
    # everything Postgres does with a duplicated fd (redirecting stdio).
    def dup(number : Int32, to : Int32? = nil) : Int32
      source = fd(number)
      copy = FD.new(source.node, source.flags, source.path, source.pos)
      if to
        @fds[to] = copy
        to
      else
        allocate_fd(copy)
      end
    end

    # Every open descriptor pointing at `path`. Used to rewind the two files
    # the WASM modules use as a pipe between them: the descriptors outlive a
    # single run, so their positions have to be reset explicitly.
    def fds_for(path : String) : Array(FD)
      wanted = absolute(path)
      @fds.values.select { |handle| handle.path == wanted }
    end

    def register_fd(number : Int32, fd : FD) : Nil
      @fds[number] = fd
    end

    # ---------------------------------------------------------- read/write

    def read(number : Int32, dst : Bytes) : Int32
      handle = fd(number)
      raise VFSError.new(Errno::EBADF, detail: "fd #{number} not open for reading") unless handle.readable?
      case node = handle.node
      when DeviceNode
        node.on_read.call(dst)
      when PipeNode
        node.read(dst)
      when FileNode
        n = node.blob.read_at(handle.pos, dst)
        handle.pos += n
        n
      else
        raise VFSError.new(Errno::EISDIR, detail: "fd #{number}")
      end
    end

    def pread(number : Int32, dst : Bytes, offset : Int64) : Int32
      handle = fd(number)
      node = handle.node.as?(FileNode) || raise VFSError.new(Errno::ESPIPE, detail: "fd #{number}")
      node.blob.read_at(offset, dst)
    end

    def write(number : Int32, src : Bytes) : Int32
      handle = fd(number)
      raise VFSError.new(Errno::EBADF, detail: "fd #{number} not open for writing") unless handle.writable?
      case node = handle.node
      when DeviceNode
        node.on_write.call(src)
      when PipeNode
        touch(node)
        node.write(src)
      when FileNode
        handle.pos = node.size if (handle.flags & O_APPEND) != 0
        n = node.blob.write_at(handle.pos, src)
        handle.pos += n
        touch(node)
        n
      else
        raise VFSError.new(Errno::EISDIR, detail: "fd #{number}")
      end
    end

    def pwrite(number : Int32, src : Bytes, offset : Int64) : Int32
      handle = fd(number)
      node = handle.node.as?(FileNode) || raise VFSError.new(Errno::ESPIPE, detail: "fd #{number}")
      n = node.blob.write_at(offset, src)
      touch(node)
      n
    end

    def seek(number : Int32, offset : Int64, whence : Int32) : Int64
      handle = fd(number)
      base = case whence
             when SEEK_SET then 0_i64
             when SEEK_CUR then handle.pos
             when SEEK_END then handle.node.size
             else               raise VFSError.new(Errno::EINVAL, detail: "whence #{whence}")
             end
      target = base + offset
      raise VFSError.new(Errno::EINVAL, detail: "negative offset") if target < 0
      handle.pos = target
    end

    def ftruncate(number : Int32, size : Int64) : Nil
      handle = fd(number)
      node = handle.node.as?(FileNode) || raise VFSError.new(Errno::EINVAL, detail: "fd #{number}")
      node.blob.truncate(size)
      touch(node)
    end

    def truncate(path : String, size : Int64) : Nil
      node = lookup(path).as?(FileNode) || raise VFSError.new(Errno::EINVAL, path)
      node.blob.truncate(size)
      touch(node)
    end

    # ------------------------------------------------------- names on disk

    def unlink(path : String) : Nil
      dir, name = resolve_parent(path)
      node = dir.children[name]? || raise VFSError.new(Errno::ENOENT, path)
      raise VFSError.new(Errno::EISDIR, path) if node.dir?
      dir.children.delete(name)
      touch(dir)
    end

    def rename(from : String, to : String) : Nil
      from_dir, from_name = resolve_parent(from)
      node = from_dir.children[from_name]? || raise VFSError.new(Errno::ENOENT, from)
      to_dir, to_name = resolve_parent(to)
      if existing = to_dir.children[to_name]?
        # POSIX: renaming onto an existing name replaces it, but only
        # like-for-like, and only if the target directory is empty.
        raise VFSError.new(Errno::EISDIR, to) if existing.dir? && !node.dir?
        raise VFSError.new(Errno::ENOTDIR, to) if !existing.dir? && node.dir?
        if (dir = existing.as?(DirNode)) && !dir.children.empty?
          raise VFSError.new(Errno::ENOTEMPTY, to)
        end
      end
      from_dir.children.delete(from_name)
      to_dir.children[to_name] = node
      touch(from_dir)
      touch(to_dir)
    end

    def symlink(target : String, path : String) : Nil
      dir, name = resolve_parent(path)
      raise VFSError.new(Errno::EEXIST, path) if dir.children.has_key?(name)
      dir.children[name] = SymlinkNode.new((S_IFLNK | 0o777).to_u32, next_ino, now, target)
      touch(dir)
    end

    def readlink(path : String) : String
      link = lookup(path, follow: false).as?(SymlinkNode) || raise VFSError.new(Errno::EINVAL, path)
      link.target
    end

    def chmod(path : String, mode : UInt32) : Nil
      node = lookup(path)
      node.mode = (node.mode & S_IFMT) | (mode & 0o7777)
      node.ctime = now
    end

    def utimes(path : String, atime : Int64, mtime : Int64) : Nil
      node = lookup(path)
      node.atime = atime
      node.mtime = mtime
    end

    # ------------------------------------------------------------- content

    # Convenience for setting a tree up from Crystal, and for specs. Creates
    # missing parents, which `open(O_CREAT)` deliberately does not.
    def write_file(path : String, content : Bytes | String, mode : UInt32 = 0o644_u32) : Nil
      bytes = content.is_a?(String) ? content.to_slice : content
      parent = parent_of(path)
      mkdir_p(parent) unless parent == "/" || exists?(parent)
      dir, name = resolve_parent(path)
      node = dir.children[name]?.as?(FileNode)
      unless node
        node = FileNode.new((S_IFREG | (mode & 0o7777)).to_u32, next_ino, now)
        dir.children[name] = node
        touch(dir)
      end
      node.blob.truncate(0_i64)
      node.blob.write_at(0_i64, bytes)
      touch(node)
    end

    def read_file(path : String) : Bytes
      node = lookup(path).as?(FileNode) || raise VFSError.new(Errno::EISDIR, path)
      node.blob.to_slice
    end

    # Attaches an already-built blob without copying it. `fs_image.cr` uses
    # this to hang 699 slices off one 6 MB buffer rather than 699 copies.
    def graft_file(path : String, blob : Blob, mode : UInt32 = 0o644_u32) : Nil
      parent = parent_of(path)
      mkdir_p(parent) unless parent == "/"
      dir, name = resolve_parent(path)
      dir.children[name] = FileNode.new((S_IFREG | (mode & 0o7777)).to_u32, next_ino, now, blob)
      touch(dir)
    end

    # Returns the read and write descriptors, as `pipe(2)` does. The node is
    # unnamed — it exists only as long as a descriptor refers to it, which is
    # why it never appears in a `.burl` file.
    def pipe : {Int32, Int32}
      node = PipeNode.new((S_IFIFO | 0o600).to_u32, next_ino, now)
      read_fd = allocate_fd(FD.new(node, O_RDONLY, "pipe:[#{node.ino}]"))
      write_fd = allocate_fd(FD.new(node, O_WRONLY, "pipe:[#{node.ino}]"))
      {read_fd, write_fd}
    end

    def device(path : String, on_read : Proc(Bytes, Int32), on_write : Proc(Bytes, Int32)) : DeviceNode
      parent = parent_of(path)
      mkdir_p(parent) unless parent == "/"
      dir, name = resolve_parent(path)
      node = DeviceNode.new((S_IFCHR | 0o666).to_u32, next_ino, now, on_read, on_write)
      dir.children[name] = node
      touch(dir)
      node
    end

    # ------------------------------------------------------------ walking

    # Every path under `root`, depth-first, directories before their
    # contents. Paths come back absolute. Devices are skipped — they are host
    # plumbing, not content, and must not end up in a saved file.
    def walk_tree(root_path : String = "/", &block : String, Node ->) : Nil
      node = lookup(root_path)
      walk_node(root_path.chomp('/'), node, block)
    end

    private def walk_node(path : String, node : Node, block : String, Node ->) : Nil
      return if node.device?
      block.call(path.empty? ? "/" : path, node)
      if dir = node.as?(DirNode)
        dir.children.keys.sort!.each do |name|
          walk_node("#{path}/#{name}", dir.children[name], block)
        end
      end
    end

    private def touch(node : Node) : Nil
      node.mtime = now
      node.ctime = now
    end
  end
end
