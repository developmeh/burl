require "./fork"

module Burl
  # The read-only half of the forks a serve made for a phone: which are
  # held, and for which note (plan 280, ORPHANFORKS). Here rather than in
  # `fork.cr` for that file's length.
  module Fork
    # The note a fork was forked from, quoted, read off the `fork_of` pin
    # (plan 412 F2; Paul, item 2: "Command line only"). Home's title when
    # home has the note, else the fork's, said as such. Nil for a
    # whole-notebook copy, which has no such pin, and for a tree that can
    # no longer be read.
    #
    # Read from the tree home's `fork:<copy_id>` pin holds, not from
    # `fork_root`: a drain moves the pin to the tree it read, after which
    # nothing roots the tree the fork was written as, and `compact!` frees
    # it (burl-support, on F2a). The pinned tree is the fork's latest, so
    # the note may sit anywhere in it, and the whole tree is searched.
    def self.note_of(db : Database, row : Database::PublishedCopy) : String?
      store = db.merkle
      root = store.root_hash_named("fork:#{row.copy_id}") || row.fork_root
      sid = store.root_settings(root).try(&.pairs.to_h["fork_of"]?) || return nil
      if title = db.db.query_one?("SELECT title FROM notes WHERE stable_id = :sid", sid, as: String)
        return title.inspect
      end
      queue = store.root_children(root)
      while hash = queue.pop?
        object = store.note_object(hash)
        return "#{object.title.inspect} (not in this notebook now)" if object.stable_id == sid
        queue.concat(object.children)
      end
      nil
    rescue Merkle::Error
      nil
    end

    # One fork a serve made for a phone, as the list of held forks shows
    # it (plan 280, ORPHANFORKS): which note, when it was served, whether it
    # has drained, and what forgetting it would free. `note` is nil for a
    # fork whose note cannot be read.
    record Held, copy_id : String, note : String?, created_at : String,
      consumed_at : String?, bytes : Int64 do
      def drained? : Bool
        !consumed_at.nil?
      end
    end

    # The forks served to a phone and not forgotten, newest first, which is
    # `burl-backend forks`'s list. Read only. Each row costs `held`'s two
    # walks of the store.
    def self.held_forks(home : Database) : Array(Held)
      served = served_ids(home)
      home.published_copies.select { |row| served.includes?(row.copy_id) }.map do |row|
        _, bytes = held(home, row.copy_id)
        Held.new(row.copy_id, note_of(home, row), row.created_at, row.consumed_at, bytes)
      end
    end
  end
end
