require "./draft"

module Burl
  module Mount
    # The files an editor makes beside a note: its swap, its backup or the new
    # copy it renames over the note. Held in memory only, never listed, never
    # logged, and gone at unmount. Only the names those editors were measured
    # to use are taken, since a file taken by mistake would look saved and be
    # gone.
    class Temps
      # The most files held at once, and the most bytes in all of them. One
      # file holds no more than a save may be.
      MAX       = 32
      MAX_BYTES = 16 * 1024 * 1024

      # vim's swap and backup, named after the note they stand beside.
      BESIDE = {/\A\.(.+)\.sw[a-z]\z/, /\A(.+)~\z/}
      # sed's and GLib's new copy, renamed over the note.
      ALONE = {/\Ased[A-Za-z0-9]{6}\z/, /\A\.goutputstream-[A-Z0-9]{6}\z/}

      class Entry
        getter folder : String?
        getter name : String
        getter node : UInt64
        getter held : Draft
        getter mtime : Time
        # The note it stands beside, else its folder, empty at the top.
        getter about : String
        property lookups = 0_u64
        property opens = 0
        property? linked = true

        def initialize(@folder : String?, @name : String, @node : UInt64, @held : Draft,
                       @mtime : Time, @about : String)
        end
      end

      @entries = {} of UInt64 => Entry
      @names = {} of {String?, String} => UInt64

      # Whether an editor's file may be called `name`. The block says whether
      # the folder has a note's file of a given name.
      def self.name?(name : String, & : String -> Bool) : Bool
        return false unless name.valid_encoding?
        return true if ALONE.any?(&.matches?(name))
        BESIDE.any? do |pattern|
          found = pattern.match(name)
          !found.nil? && (yield found[1])
        end
      end

      def full? : Bool
        @entries.size >= MAX
      end

      def add(folder : String?, name : String, node : UInt64, held : Draft, mtime : Time,
              about : String) : Entry
        @names[{folder, name}] = node
        @entries[node] = Entry.new(folder, name, node, held, mtime, about)
      end

      def find(folder : String?, name : String) : Entry?
        @names[{folder, name}]?.try { |node| @entries[node] }
      end

      def []?(node : UInt64) : Entry?
        @entries[node]?
      end

      # Whether a new copy holds text that was never renamed over its note.
      def copies_left? : Bool
        @entries.each_value.any? do |entry|
          entry.linked? && entry.held.size > 0 && ALONE.any?(&.matches?(entry.name))
        end
      end

      # An errno, and a file that is never saved, past a limit.
      def write(entry : Entry, offset : UInt64, bytes : Bytes, caller : ReadLog::Caller) : Errno?
        return full(entry) unless room?(entry, offset, bytes.size.to_u64)
        entry.held.write(offset, bytes, caller) ? Errno::ENOSPC : nil
      end

      def resize(entry : Entry, size : UInt64) : Errno?
        return full(entry) unless room?(entry, size, 0_u64)
        entry.held.resize(size) ? Errno::ENOSPC : nil
      end

      # Takes the name away. The bytes stay while a handle or the kernel holds
      # the file.
      def unlink(entry : Entry) : Nil
        @names.delete({entry.folder, entry.name})
        entry.linked = false
        drop_if_done(entry)
      end

      def closed(entry : Entry) : Nil
        entry.opens -= 1
        drop_if_done(entry)
      end

      def forget(entry : Entry, count : UInt64) : Nil
        entry.lookups -= {count, entry.lookups}.min
        drop_if_done(entry)
      end

      private def full(entry : Entry) : Errno
        entry.held.spoil
        Errno::ENOSPC
      end

      private def drop_if_done(entry : Entry) : Nil
        return if entry.linked? || entry.lookups > 0 || entry.opens > 0
        @entries.delete(entry.node)
      end

      private def room?(entry : Entry, at : UInt64, length : UInt64) : Bool
        return false if at > Saver::LIMIT || length > Saver::LIMIT - at
        grown = at + length
        return true if grown <= entry.held.size
        total = @entries.each_value.sum(0_u64, &.held.size.to_u64)
        total - entry.held.size + grown <= MAX_BYTES
      end
    end
  end
end
