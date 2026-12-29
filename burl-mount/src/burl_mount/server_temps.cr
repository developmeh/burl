module Burl
  module Mount
    # An editor's own files, held in memory, and the rename that saves one.
    class Server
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
    end
  end
end
