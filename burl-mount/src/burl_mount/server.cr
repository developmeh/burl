require "./wire"
require "./tree"
require "./draft"
require "./kept_folder"
require "./temps"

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

      # Inode numbers above every note's, for what is in `_not-saved/`.
      private KEPT_INO = 1_u64 << 61

      private class Node
        getter folder, stable_id, version, ino, mtime, content, key
        property lookups = 0_u64

        def initialize(@folder : Bool, @stable_id : String, @version : String,
                       @ino : UInt64, @mtime : Time, @content : Bytes, @key : Key)
        end
      end

      private record Listed, name : String, ino : UInt64, type : UInt32

      # A file open for writing, and the node it was opened on.
      private record Writer, draft : Draft, node : Node

      private class Refused < Exception
        getter errno : Errno

        def initialize(@errno : Errno)
          super(errno.to_s)
        end
      end

      @nodes = {} of UInt64 => Node
      @keys = {} of Key => UInt64
      @files = {} of UInt64 => Bytes
      @writers = {} of UInt64 => Writer
      @listings = {} of UInt64 => Array(Listed)
      @temps = Temps.new
      @temp_handles = {} of UInt64 => Temps::Entry
      @last_node : UInt64 = ROOT_NODE
      @last_handle = 0_u64

      # `tree` answers the notes as they stand now. `opened` is told of each
      # file opened. `on_error` is told of a request that failed inside, with
      # the exception's class and nothing of the notebook's.
      # Without `writing` every file is read-only.
      def initialize(@tree : -> Tree, @uid : UInt32, @gid : UInt32,
                     @opened : Opened -> = ->(_o : Opened) { },
                     @on_error : String -> = ->(_s : String) { },
                     @writing : Draft::Hooks? = nil)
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
        @files.size + @writers.size + @temp_handles.size
      end

      # How many file and folder nodes the kernel holds.
      def node_count : Int32
        @nodes.size
      end

      # Hands over what files still open hold unsaved. For a mount that is
      # ending, when nothing more will be written.
      def abandon : Nil
        return unless hooks = @writing
        if @temps.copies_left?
          hooks.said.call("an editor's new copy was not renamed over its note, and is gone")
        end
        @writers.each_value do |writer|
          draft = writer.draft
          hooks.refused.call(draft.note, draft.content.dup, nil) if draft.unsaved?
        end
        @writers.clear
      end

      private def dispatch(header : Wire::InHeader, body : Bytes) : Bytes?
        case header.opcode
        when Op::INIT       then init(body)
        when Op::LOOKUP     then lookup(header.nodeid, body)
        when Op::GETATTR    then getattr(header.nodeid, body)
        when Op::SETATTR    then setattr(header.nodeid, body)
        when Op::OPEN       then open(header, body)
        when Op::READ       then read(body)
        when Op::WRITE      then write(header.pid, body)
        when Op::FSYNC      then fsync(body)
        when Op::RELEASE    then close(body)
        when Op::OPENDIR    then opendir(header.nodeid)
        when Op::READDIR    then readdir(body)
        when Op::RELEASEDIR then release(@listings, body)
        when Op::CREATE     then create(header, body)
        when Op::UNLINK     then unlink(header.nodeid, body)
        when Op::RENAME then rename(header.nodeid, take(Wire::RenameIn, body).newdir,
          body[sizeof(Wire::RenameIn)..])
        when Op::RENAME2 then rename2(header.nodeid, body)
        when Op::MKNOD, Op::MKDIR, Op::RMDIR, Op::LINK, Op::SYMLINK
          raise Refused.new(@writing ? Errno::EPERM : Errno::ENOSYS)
        when Op::FLUSH   then flush(header.pid, body)
        when Op::STATFS  then statfs
        when Op::DESTROY then Bytes.empty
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
        if @writing
          msg.flags = IO::ByteFormat::SystemEndian.decode(UInt32, body[12, 4]) & ATOMIC_O_TRUNC
        end
        msg.time_gran = 1_u32
        bytes_of(msg)
      end

      # The note a folder node stands for, nil at the top. Refuses a node
      # that is not a folder any more.
      private def folder_of(tree : Tree, nodeid : UInt64) : String?
        return nil if nodeid == ROOT_NODE
        node = @nodes[nodeid]? || raise Refused.new(Errno::ENOENT)
        raise Refused.new(Errno::ENOTDIR) unless node.folder
        return KeptFolder::NAME if node.stable_id == KeptFolder::NAME
        raise Refused.new(Errno::ENOENT) unless tree.folder?(node.stable_id)
        node.stable_id
      end

      private def lookup(parent : UInt64, body : Bytes) : Bytes
        name, _ = name_in(body)
        tree = @tree.call
        folder = folder_of(tree, parent)
        return lookup_kept(tree, name) if folder == KeptFolder::NAME
        return lookup_kept_folder if !folder && name == KeptFolder::NAME
        child = tree.child(folder, name)
        return lookup_temp(folder, name) unless child
        nodeid = node_for(child)
        node = @nodes[nodeid]
        node.lookups += 1
        entry = Wire::EntryOut.new
        entry.nodeid = nodeid
        entry.attr = attr_of(node)
        bytes_of(entry)
      end

      private def texts : Array(NotSaved::Text)
        @writing.try(&.kept.call) || [] of NotSaved::Text
      end

      private def lookup_kept_folder : Bytes
        raise Refused.new(Errno::ENOENT) if texts.empty?
        key = {true, KeptFolder::NAME, "", 0_u64}
        found_node(key) do
          Node.new(true, KeptFolder::NAME, "", KEPT_INO, Time.utc, Bytes.empty, key)
        end
      end

      private def lookup_kept(tree : Tree, name : String) : Bytes
        found = KeptFolder.files(texts, tree).find { |(known, _)| known == name }
        raise Refused.new(Errno::ENOENT) unless found
        text = found[1]
        content = text.content
        key = {false, text.note, "#{KeptFolder::VERSION} #{name}", content.hash}
        found_node(key) do
          Node.new(false, text.note, KeptFolder::VERSION, KEPT_INO + @last_node, text.at, content, key)
        end
      end

      private def found_node(key : Key, & : -> Node) : Bytes
        nodeid = @keys[key]? || begin
          @last_node += 1
          @nodes[@last_node] = yield
          @keys[key] = @last_node
        end
        node = @nodes[nodeid]
        node.lookups += 1
        entry = Wire::EntryOut.new
        entry.nodeid = nodeid
        entry.attr = attr_of(node)
        bytes_of(entry)
      end

      private def lookup_temp(folder : String?, name : String) : Bytes
        temp = @temps.find(folder, name) || raise Refused.new(Errno::ENOENT)
        temp.lookups += 1
        entry_of(temp)
      end

      private def entry_of(temp : Temps::Entry) : Bytes
        entry = Wire::EntryOut.new
        entry.nodeid = temp.node
        entry.attr = attr_of(temp)
        bytes_of(entry)
      end

      # The terminated name at the start of `body`, and what follows it.
      private def name_in(body : Bytes) : {String, Bytes}
        stop = body.index(0_u8) || raise Refused.new(Errno::EINVAL)
        {String.new(body[0, stop]), body[(stop + 1)..]}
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

      private def getattr(nodeid : UInt64, body : Bytes) : Bytes
        msg = Wire::AttrOut.new
        msg.attr = if nodeid == ROOT_NODE
                     attr(ROOT_NODE, 4096_u64, dir_mode, Time.utc)
                   elsif temp = @temps[nodeid]?
                     attr_of(temp)
                   elsif writer = named_writer(body)
                     attr_of(writer.node, writer.draft.size)
                   else
                     node = @nodes[nodeid]? || raise Refused.new(Errno::ENOENT)
                     attr_of(node)
                   end
        bytes_of(msg)
      end

      # The file open for writing that a GETATTR names, whose size is what
      # it holds now.
      private def named_writer(body : Bytes) : Writer?
        return nil if body.size < sizeof(Wire::GetattrIn)
        ask = load(Wire::GetattrIn, body)
        @writers[ask.fh]? unless ask.getattr_flags & GETATTR_FH == 0
      end

      # Only a size is changed, and only of a file open for writing. Times
      # and modes are answered as they are.
      private def setattr(nodeid : UInt64, body : Bytes) : Bytes
        raise Refused.new(Errno::ENOSYS) unless @writing
        ask = take(Wire::SetattrIn, body)
        if temp = @temps[nodeid]?
          return set_temp(temp, ask)
        end
        writer = @writers[ask.fh]? unless ask.valid & FATTR_FH == 0
        unless ask.valid & FATTR_SIZE == 0
          raise Refused.new(Errno::EPERM) unless writer
          writer.draft.resize(ask.size).try { |errno| raise Refused.new(errno) }
        end
        msg = Wire::AttrOut.new
        msg.attr = if writer
                     attr_of(writer.node, writer.draft.size)
                   else
                     attr_of(@nodes[nodeid]? || raise Refused.new(Errno::ENOENT))
                   end
        bytes_of(msg)
      end

      private def set_temp(temp : Temps::Entry, ask : Wire::SetattrIn) : Bytes
        unless ask.valid & FATTR_SIZE == 0
          @temps.resize(temp, ask.size).try { |errno| raise Refused.new(errno) }
        end
        msg = Wire::AttrOut.new
        msg.attr = attr_of(temp)
        bytes_of(msg)
      end

      # A number no note's file or folder has.
      private def attr_of(temp : Temps::Entry) : Wire::Attr
        attr((1_u64 << 62) + temp.node, temp.held.size.to_u64, MODE_WRITABLE, temp.mtime)
      end

      private def dir_mode : UInt32
        @writing ? MODE_DIR_WRITABLE : MODE_DIR
      end

      private def attr_of(node : Node, size : Int32 = node.content.size) : Wire::Attr
        return attr(node.ino, 4096_u64, MODE_DIR, node.mtime) if node.stable_id == KeptFolder::NAME
        return attr(node.ino, size.to_u64, MODE_FILE, node.mtime) if node.version == KeptFolder::VERSION
        if node.folder
          attr(node.ino, 4096_u64, dir_mode, node.mtime)
        else
          attr(node.ino, size.to_u64, @writing ? MODE_WRITABLE : MODE_FILE, node.mtime)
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
        msg.nlink = mode == MODE_DIR || mode == MODE_DIR_WRITABLE ? 2_u32 : 1_u32
        msg.uid = @uid
        msg.gid = @gid
        msg.blksize = 4096_u32
        msg
      end

      private def open(header : Wire::InHeader, body : Bytes) : Bytes
        flags = take(Wire::OpenIn, body).flags.to_i32!
        truncated = flags & LibC::O_TRUNC != 0
        access = flags & 3
        writes = access != 0 || truncated
        # Without saves the mount is `ro`, so the kernel refuses a writing open
        # itself; this holds if the folder is ever mounted without it.
        raise Refused.new(Errno::EROFS) if writes && !@writing
        if temp = @temps[header.nodeid]?
          seen(temp, header.pid)
          return open_temp(temp, truncated)
        end
        node = @nodes[header.nodeid]? || raise Refused.new(Errno::ENOENT)
        raise Refused.new(Errno::EISDIR) if node.folder
        raise Refused.new(Errno::EROFS) if writes && node.version == KeptFolder::VERSION
        # A writing open holds the whole text, so never more than a save may be.
        if writes && !truncated && node.content.size > Saver::LIMIT
          raise Refused.new(Errno::EFBIG)
        end
        raise Refused.new(Errno::EROFS) if writes && @writing.try(&.shut.call(node.stable_id))
        @last_handle += 1
        # Recorded first: an open that cannot be recorded is refused and keeps
        # nothing.
        @opened.call(Opened.new(node.stable_id, node.version, @last_handle, header.pid))
        if hooks = @writing
          caller = hooks.who.call(header.pid)
          if access != 1 && !truncated && node.version != KeptFolder::VERSION
            hooks.read.call(caller, node.stable_id, node.version, node.content)
          end
          return open_to_write(header.nodeid, node, flags, caller) if writes
        end
        @files[@last_handle] = node.content
        open_out(@last_handle, OPEN_KEEP_CACHE)
      end

      private def open_to_write(nodeid : UInt64, node : Node, flags : Int32,
                                caller : ReadLog::Caller) : Bytes
        draft = Draft.new(node.stable_id, node.content, node.version,
          truncated: flags & LibC::O_TRUNC != 0, append: flags & LibC::O_APPEND != 0,
          opener: Draft.owner(caller), program: caller.program)
        @writers[@last_handle] = Writer.new(draft, node)
        # The kernel changes this node's size as it is written, so whoever looks
        # the name up from now on gets another.
        @keys.delete(node.key) if @keys[node.key]? == nodeid
        open_out(@last_handle, OPEN_DIRECT_IO)
      end

      # A temp file holds note text. Its own program's opens are not logged;
      # anyone else's is, and an open that cannot be logged is refused.
      private def seen(temp : Temps::Entry, tid : UInt32) : Nil
        return unless hooks = @writing
        owner = Draft.owner(hooks.who.call(tid))
        return if owner && (owner == temp.held.opener || temp.held.writers.includes?(owner))
        @opened.call(Opened.new(temp.about, "temp", @last_handle + 1, tid))
      end

      private def open_temp(temp : Temps::Entry, truncated : Bool) : Bytes
        @temps.resize(temp, 0_u64) if truncated
        @temp_handles[@last_handle += 1] = temp
        temp.opens += 1
        open_out(@last_handle, OPEN_DIRECT_IO)
      end

      private def create(header : Wire::InHeader, body : Bytes) : Bytes
        raise Refused.new(Errno::ENOSYS) unless hooks = @writing
        take(Wire::CreateIn, body)
        name, _ = name_in(body[sizeof(Wire::CreateIn)..])
        tree = @tree.call
        folder = folder_of(tree, header.nodeid)
        raise Refused.new(Errno::EPERM) if folder == KeptFolder::NAME
        raise Refused.new(Errno::EEXIST) if tree.child(folder, name) || @temps.find(folder, name)
        about = nil.as(String?)
        taken = Temps.name?(name) do |beside|
          note = tree.child(folder, beside)
          next false if note.nil? || note.folder
          about = note.note.stable_id
          true
        end
        raise Refused.new(Errno::EPERM) unless taken
        raise Refused.new(Errno::ENOSPC) if @temps.full?
        caller = hooks.who.call(header.pid)
        held = Draft.new("", Bytes.empty, "", truncated: true, append: false,
          opener: Draft.owner(caller), program: caller.program)
        temp = @temps.add(folder, name, @last_node += 1, held, Time.utc, about || folder || "")
        temp.lookups = 1_u64
        entry = entry_of(temp)
        opened = open_temp(temp, false)
        msg = Bytes.new(entry.size + opened.size)
        entry.copy_to(msg)
        opened.copy_to(msg[entry.size..])
        msg
      end

      private def unlink(parent : UInt64, body : Bytes) : Bytes
        raise Refused.new(Errno::ENOSYS) unless @writing
        name, _ = name_in(body)
        tree = @tree.call
        folder = folder_of(tree, parent)
        raise Refused.new(Errno::EPERM) if folder == KeptFolder::NAME
        @temps.unlink(temp_named(tree, folder, name))
        Bytes.empty
      end

      # A temp file to remove or rename. A note is neither.
      private def temp_named(tree : Tree, folder : String?, name : String) : Temps::Entry
        @temps.find(folder, name) ||
          raise Refused.new(tree.child(folder, name) ? Errno::EPERM : Errno::ENOENT)
      end

      private def rename2(parent : UInt64, body : Bytes) : Bytes
        ask = take(Wire::Rename2In, body)
        raise Refused.new(Errno::EINVAL) unless ask.flags == 0
        rename(parent, ask.newdir, body[sizeof(Wire::Rename2In)..])
      end

      # A temp file renamed over a note of its own folder is a save of that
      # note, and every other rename is refused. Which note is written comes
      # from the name it lands on alone.
      private def rename(parent : UInt64, newdir : UInt64, names : Bytes) : Bytes
        raise Refused.new(Errno::ENOSYS) unless hooks = @writing
        from, rest = name_in(names)
        to, _ = name_in(rest)
        tree = @tree.call
        folder = folder_of(tree, parent)
        into = folder_of(tree, newdir)
        temp = temp_named(tree, folder, from)
        target = tree.child(into, to)
        if into != folder || !target || target.folder
          raise Refused.new(Errno::EPERM)
        end
        held = temp.held
        draft = Draft.new(target.note.stable_id, Bytes.empty, "", truncated: true,
          append: false, opener: held.opener, program: held.program)
        draft.adopt(held)
        draft.commit(hooks).try { |errno| raise Refused.new(errno) }
        @temps.unlink(temp)
        Bytes.empty
      end

      private def write(tid : UInt32, body : Bytes) : Bytes
        raise Refused.new(Errno::ENOSYS) unless hooks = @writing
        ask = take(Wire::WriteIn, body)
        data = body[sizeof(Wire::WriteIn)..]
        raise Refused.new(Errno::EINVAL) if ask.size > data.size
        if temp = @temp_handles[ask.fh]?
          @temps.write(temp, ask.offset, data[0, ask.size], hooks.who.call(tid))
            .try { |errno| raise Refused.new(errno) }
          return written(ask.size)
        end
        writer = @writers[ask.fh]? || raise Refused.new(Errno::EBADF)
        failed = writer.draft.write(ask.offset, data[0, ask.size], hooks.who.call(tid))
        failed.try { |errno| raise Refused.new(errno) }
        written(ask.size)
      end

      private def written(size : UInt32) : Bytes
        msg = Wire::WriteOut.new
        msg.size = size
        bytes_of(msg)
      end

      private def flush(tid : UInt32, body : Bytes) : Bytes
        hooks = @writing
        return Bytes.empty if !hooks || @writers.empty?
        draft = @writers[take(Wire::FlushIn, body).fh]?.try(&.draft)
        if draft && draft.due_at_flush?(Draft.owner(hooks.who.call(tid)))
          draft.commit(hooks).try { |errno| raise Refused.new(errno) }
        end
        Bytes.empty
      end

      private def fsync(body : Bytes) : Bytes
        raise Refused.new(Errno::ENOSYS) unless hooks = @writing
        if writer = @writers[take(Wire::FsyncIn, body).fh]?
          writer.draft.commit(hooks).try { |errno| raise Refused.new(errno) }
        end
        Bytes.empty
      end

      # The last close. It names no process and the kernel reads no answer, so
      # a save refused here is told only to `refused`.
      private def close(body : Bytes) : Bytes
        handle = take(Wire::ReleaseIn, body).fh
        if (hooks = @writing) && (writer = @writers.delete(handle))
          writer.draft.close(hooks)
        end
        @files.delete(handle)
        @temp_handles.delete(handle).try { |temp| @temps.closed(temp) }
        Bytes.empty
      end

      private def open_out(handle : UInt64, flags : UInt32) : Bytes
        msg = Wire::OpenOut.new
        msg.fh = handle
        msg.open_flags = flags
        bytes_of(msg)
      end

      private def read(body : Bytes) : Bytes
        ask = take(Wire::ReadIn, body)
        content = @files[ask.fh]? || @writers[ask.fh]?.try(&.draft.content) ||
                  @temp_handles[ask.fh]?.try(&.held.content) ||
                  raise Refused.new(Errno::EBADF)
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
        if folder == KeptFolder::NAME
          KeptFolder.files(texts, tree).each_with_index do |(name, _), i|
            entries << Listed.new(name, KEPT_INO + i + 1, DT_REG)
          end
        elsif !folder && !texts.empty?
          entries << Listed.new(KeptFolder::NAME, KEPT_INO, DT_DIR)
        end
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
        if temp = @temps[nodeid]?
          return @temps.forget(temp, count)
        end
        return unless node = @nodes[nodeid]?
        node.lookups -= {count, node.lookups}.min
        return unless node.lookups == 0
        @nodes.delete(nodeid)
        @keys.delete(node.key) if @keys[node.key]? == nodeid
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
