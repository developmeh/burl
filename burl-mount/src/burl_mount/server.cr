require "./wire"
require "./tree"

module Burl
  module Mount
    # Answers FUSE requests from the current `Tree`, one request in and one
    # reply msg. It does no IO of its own, so it can be driven by a spec.
    #
    # A file's node is one version of one note, and its bytes never change.
    # A note that changes is a new node the next time its name is looked up,
    # with the same inode number. That is what keeps an open file at one
    # version however it is read, a memory map included.
    class Server
      # What a successful open of a file tells the read log.
      record Opened, stable_id : String, version : String, handle : UInt64, pid : UInt32

      # The most one reply to READ carries.
      MAX_READ = 1 << 20

      # What makes two looks at a name the same node: folder or file, the note,
      # its version, and the text itself, so a version hash that lags the body
      # cannot leave old text in the kernel's cache.
      private alias Key = {Bool, String, String, UInt64}

      private class Node
        getter folder, stable_id, version, ino, mtime, content, key
        property lookups = 0_u64

        def initialize(@folder : Bool, @stable_id : String, @version : String,
                       @ino : UInt64, @mtime : Time, @content : Bytes, @key : Key)
        end
      end

      private record Listed, name : String, ino : UInt64, type : UInt32

      private class Refused < Exception
        getter errno : Errno

        def initialize(@errno : Errno)
          super(errno.to_s)
        end
      end

      @nodes = {} of UInt64 => Node
      @keys = {} of Key => UInt64
      @files = {} of UInt64 => Bytes
      @listings = {} of UInt64 => Array(Listed)
      @last_node : UInt64 = ROOT_NODE
      @last_handle = 0_u64

      # `tree` answers the notes as they stand now. `opened` is told of each
      # file opened. `on_error` is told of a request that failed inside, with
      # the exception's class and nothing of the notebook's.
      def initialize(@tree : -> Tree, @uid : UInt32, @gid : UInt32,
                     @opened : Opened -> = ->(_o : Opened) { },
                     @on_error : String -> = ->(_s : String) { })
      end

      # The reply to `request`, or nil for one that takes none. Never raises.
      def handle(request : Bytes) : Bytes?
        return nil if request.size < sizeof(Wire::InHeader)
        header = load(Wire::InHeader, request)
        body = request[sizeof(Wire::InHeader)..]
        begin
          answer = dispatch(header, body)
          answer ? reply(header.unique, 0, answer) : nil
        rescue ex : Refused
          reply(header.unique, -ex.errno.value, Bytes.empty)
        rescue ex
          @on_error.call("request #{header.opcode} failed: #{ex.class}")
          reply(header.unique, -Errno::EIO.value, Bytes.empty)
        end
      end

      # How many files are open.
      def open_files : Int32
        @files.size
      end

      # How many file and folder nodes the kernel holds.
      def node_count : Int32
        @nodes.size
      end

      private def dispatch(header : Wire::InHeader, body : Bytes) : Bytes?
        case header.opcode
        when Op::INIT       then init(body)
        when Op::LOOKUP     then lookup(header.nodeid, body)
        when Op::GETATTR    then getattr(header.nodeid)
        when Op::OPEN       then open(header, body)
        when Op::READ       then read(body)
        when Op::RELEASE    then release(@files, body)
        when Op::OPENDIR    then opendir(header.nodeid)
        when Op::READDIR    then readdir(body)
        when Op::RELEASEDIR then release(@listings, body)
        when Op::FLUSH      then Bytes.empty
        when Op::STATFS     then statfs
        when Op::DESTROY    then Bytes.empty
        when Op::FORGET
          forget(header.nodeid, take(Wire::ForgetIn, body).nlookup)
          nil
        when Op::BATCH_FORGET then batch_forget(body)
        when Op::INTERRUPT    then nil
        else                       raise Refused.new(Errno::ENOSYS)
        end
      end

      private def init(body : Bytes) : Bytes
        # The first 16 bytes are all that every kernel sends.
        raise Refused.new(Errno::EPROTO) if body.size < 16
        major = IO::ByteFormat::SystemEndian.decode(UInt32, body[0, 4])
        minor = IO::ByteFormat::SystemEndian.decode(UInt32, body[4, 4])
        raise Refused.new(Errno::EPROTO) if major != MAJOR || minor < MINOR
        msg = Wire::InitOut.new
        msg.major = MAJOR
        msg.minor = MINOR
        msg.max_readahead = IO::ByteFormat::SystemEndian.decode(UInt32, body[8, 4])
        msg.max_background = 12_u16
        msg.congestion_threshold = 9_u16
        msg.max_write = 4096_u32
        msg.time_gran = 1_u32
        bytes_of(msg)
      end

      # The note a folder node stands for, nil at the top. Refuses a node
      # that is not a folder any more.
      private def folder_of(tree : Tree, nodeid : UInt64) : String?
        return nil if nodeid == ROOT_NODE
        node = @nodes[nodeid]? || raise Refused.new(Errno::ENOENT)
        raise Refused.new(Errno::ENOTDIR) unless node.folder
        raise Refused.new(Errno::ENOENT) unless tree.folder?(node.stable_id)
        node.stable_id
      end

      private def lookup(parent : UInt64, body : Bytes) : Bytes
        stop = body.index(0_u8) || raise Refused.new(Errno::EINVAL)
        tree = @tree.call
        child = tree.child(folder_of(tree, parent), String.new(body[0, stop])) ||
                raise Refused.new(Errno::ENOENT)
        nodeid = node_for(child)
        node = @nodes[nodeid]
        node.lookups += 1
        entry = Wire::EntryOut.new
        entry.nodeid = nodeid
        entry.attr = attr_of(node)
        bytes_of(entry)
      end

      private def node_for(child : Child) : UInt64
        note = child.note
        # A folder is the same node for as long as it is a folder; a file is
        # one node for each version.
        key = child.folder ? {true, note.stable_id, "", 0_u64} : {false, note.stable_id, note.version, note.body.hash}
        @keys[key]? || begin
          @last_node += 1
          content = child.folder ? Bytes.empty : note.body.to_slice
          @nodes[@last_node] = Node.new(child.folder, note.stable_id, key[2],
            ino_of(note, child.folder), note.updated_at, content, key)
          @keys[key] = @last_node
        end
      end

      # The same for every version of a note, and for every mount of it.
      private def ino_of(note : NoteRow, folder : Bool) : UInt64
        note.id.to_u64 * 2 + (folder ? 1 : 0)
      end

      private def getattr(nodeid : UInt64) : Bytes
        msg = Wire::AttrOut.new
        msg.attr = if nodeid == ROOT_NODE
                     attr(ROOT_NODE, 4096_u64, MODE_DIR, Time.utc)
                   else
                     node = @nodes[nodeid]? || raise Refused.new(Errno::ENOENT)
                     attr_of(node)
                   end
        bytes_of(msg)
      end

      private def attr_of(node : Node) : Wire::Attr
        if node.folder
          attr(node.ino, 4096_u64, MODE_DIR, node.mtime)
        else
          attr(node.ino, node.content.size.to_u64, MODE_FILE, node.mtime)
        end
      end

      private def attr(ino : UInt64, size : UInt64, mode : UInt32, time : Time) : Wire::Attr
        msg = Wire::Attr.new
        msg.ino = ino
        msg.size = size
        msg.blocks = (size + 511) // 512
        seconds = time.to_unix.to_u64
        nanos = time.nanosecond.to_u32
        msg.atime = msg.mtime = msg.ctime = seconds
        msg.atimensec = msg.mtimensec = msg.ctimensec = nanos
        msg.mode = mode
        msg.nlink = mode == MODE_DIR ? 2_u32 : 1_u32
        msg.uid = @uid
        msg.gid = @gid
        msg.blksize = 4096_u32
        msg
      end

      private def open(header : Wire::InHeader, body : Bytes) : Bytes
        flags = take(Wire::OpenIn, body).flags
        # The mount is `ro`, so the kernel refuses a writing open itself; this
        # holds if the folder is ever mounted without it.
        raise Refused.new(Errno::EROFS) unless flags & 3 == 0
        node = @nodes[header.nodeid]? || raise Refused.new(Errno::ENOENT)
        raise Refused.new(Errno::EISDIR) if node.folder
        @last_handle += 1
        # Recorded first: an open that cannot be recorded is refused and keeps
        # nothing.
        @opened.call(Opened.new(node.stable_id, node.version, @last_handle, header.pid))
        @files[@last_handle] = node.content
        open_out(@last_handle, OPEN_KEEP_CACHE)
      end

      private def open_out(handle : UInt64, flags : UInt32) : Bytes
        msg = Wire::OpenOut.new
        msg.fh = handle
        msg.open_flags = flags
        bytes_of(msg)
      end

      private def read(body : Bytes) : Bytes
        ask = take(Wire::ReadIn, body)
        content = @files[ask.fh]? || raise Refused.new(Errno::EBADF)
        from = {ask.offset, content.size.to_u64}.min.to_i
        size = {ask.size.to_u64, (content.size - from).to_u64, MAX_READ.to_u64}.min.to_i
        content[from, size]
      end

      private def release(table, body : Bytes) : Bytes
        table.delete(take(Wire::ReleaseIn, body).fh)
        Bytes.empty
      end

      private def opendir(nodeid : UInt64) : Bytes
        tree = @tree.call
        folder = folder_of(tree, nodeid)
        own = nodeid == ROOT_NODE ? ROOT_NODE : @nodes[nodeid].ino
        entries = [Listed.new(".", own, DT_DIR), Listed.new("..", own, DT_DIR)]
        tree.children(folder).each do |child|
          entries << Listed.new(child.name, ino_of(child.note, child.folder),
            child.folder ? DT_DIR : DT_REG)
        end
        @last_handle += 1
        @listings[@last_handle] = entries
        open_out(@last_handle, 0_u32)
      end

      # The entries from `offset`, as many whole ones as fit.
      private def readdir(body : Bytes) : Bytes
        ask = take(Wire::ReadIn, body)
        entries = @listings[ask.fh]? || raise Refused.new(Errno::EBADF)
        room = {ask.size.to_u64, MAX_READ.to_u64}.min
        io = IO::Memory.new
        index = {ask.offset, entries.size.to_u64}.min.to_i
        while entry = entries[index]?
          head = sizeof(Wire::Dirent)
          length = head + (entry.name.bytesize + 7) // 8 * 8
          break if io.bytesize + length > room
          dirent = Wire::Dirent.new
          dirent.ino = entry.ino
          dirent.off = (index + 1).to_u64
          dirent.namelen = entry.name.bytesize.to_u32
          dirent.type = entry.type
          io.write(bytes_of(dirent))
          io << entry.name
          (length - head - entry.name.bytesize).times { io.write_byte(0_u8) }
          index += 1
        end
        io.to_slice
      end

      private def statfs : Bytes
        msg = Wire::StatfsOut.new
        msg.bsize = 4096_u32
        msg.frsize = 4096_u32
        msg.namelen = 255_u32
        bytes_of(msg)
      end

      private def forget(nodeid : UInt64, count : UInt64) : Nil
        return unless node = @nodes[nodeid]?
        node.lookups -= {count, node.lookups}.min
        return unless node.lookups == 0
        @nodes.delete(nodeid)
        @keys.delete(node.key)
      end

      private def batch_forget(body : Bytes) : Nil
        count = take(Wire::BatchForgetIn, body).count
        rest = body[sizeof(Wire::BatchForgetIn)..]
        {count.to_i64, (rest.size // sizeof(Wire::ForgetOne)).to_i64}.min.times do |i|
          one = load(Wire::ForgetOne, rest[i * sizeof(Wire::ForgetOne)..])
          forget(one.nodeid, one.nlookup)
        end
        nil
      end

      # A request body that must be a `T`, or a refusal.
      private def take(type : T.class, body : Bytes) : T forall T
        raise Refused.new(Errno::EINVAL) if body.size < sizeof(T)
        load(T, body)
      end

      # Copied out, since a slice of the request buffer is not aligned.
      private def load(type : T.class, bytes : Bytes) : T forall T
        value = uninitialized T
        bytes[0, sizeof(T)].copy_to(pointerof(value).as(UInt8*), sizeof(T))
        value
      end

      private def bytes_of(value : T) : Bytes forall T
        copy = Bytes.new(sizeof(T))
        copy.copy_from(pointerof(value).as(UInt8*), sizeof(T))
        copy
      end

      private def reply(unique : UInt64, error : Int32, body : Bytes) : Bytes
        head = Wire::OutHeader.new
        head.len = (sizeof(Wire::OutHeader) + body.size).to_u32
        head.error = error
        head.unique = unique
        msg = Bytes.new(head.len)
        bytes_of(head).copy_to(msg)
        body.copy_to(msg[sizeof(Wire::OutHeader)..])
        msg
      end
    end
  end
end
