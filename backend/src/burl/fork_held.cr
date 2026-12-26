require "./fork"
require "sqlite3"

# The shard does not bind it; the `lib` is reopened, as `replacement.cr` does.
lib LibSQLite3
  fun progress_handler = sqlite3_progress_handler(db : SQLite3, ops : Int32, cb : Void* -> Int32, arg : Void*) : Void
end

module Burl
  class Database
    # Kept for the life of the handle: SQLite holds a pointer to it.
    @stale_read : Pointer(Void)? = nil

    # Every read on this handle raises `interrupted` once `stale` answers
    # true, so work nobody waits for any more lets go of the file. Meant for
    # `.open_reader`'s single connection. `stale` runs inside SQLite, on the
    # reading thread, and only reads.
    def stop_reads_when(&stale : -> Bool) : Nil
      data = Box.box(stale)
      @stale_read = data
      @db.using_connection do |conn|
        LibSQLite3.progress_handler(conn.as(SQLite3::Connection).to_unsafe, 1000,
          ->(arg : Void*) { Box(Proc(Bool)).unbox(arg).call ? 1 : 0 }, data)
      end
    end
  end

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
      if title = Notes.title_by_stable_id(db.db, sid)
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

    # A fork a serve made for a phone as it is listed, before what it holds
    # is known.
    record Listed, copy_id : String, note : String?, created_at : String,
      consumed_at : String?

    # The forks served to a phone and not forgotten, newest first, which is
    # `burl-backend forks`'s list, without their sizes. Read only, and quick.
    def self.listed_forks(home : Database) : Array(Listed)
      served = served_ids(home)
      home.published_copies.select { |row| served.includes?(row.copy_id) }.map do |row|
        Listed.new(row.copy_id, note_of(home, row), row.created_at, row.consumed_at)
      end
    end

    # The bytes forgetting each of `copy_ids` would free, read for all of
    # them at once (`Merkle#held_only_by`). One that was forgotten has no
    # entry.
    def self.held_sizes(home : Database, copy_ids : Array(String)) : Hash(String, Int64)
      home.merkle.held_only_by(copy_ids.map { |id| "fork:#{id}" })
        .to_h { |name, (_, bytes)| {name.lchop("fork:"), bytes} }
    end

    # `.listed_forks` with what each holds. Read only; `.held_sizes` is the
    # part that takes long on a large notebook.
    def self.held_forks(home : Database) : Array(Held)
      listed = listed_forks(home)
      sizes = held_sizes(home, listed.map(&.copy_id))
      listed.compact_map do |fork|
        sizes[fork.copy_id]?.try { |bytes| Held.new(fork.copy_id, fork.note, fork.created_at, fork.consumed_at, bytes) }
      end
    end

    # One `.held_forks` of the notebook at a path, read on a thread of its own
    # and a read-only handle, in one snapshot: a fiber that `#wait`s is all
    # that stands, and every other fiber of its thread goes on. For the router
    # service, which answers its window and serves phones from one thread, and
    # stops the count before the notebook closes or is compacted.
    class Count
      {% unless flag?(:without_mt) && !flag?(:execution_context) %}
        @@aside : Fiber::ExecutionContext::Concurrent? = nil
      {% end %}

      getter? stopped = false

      @stop = Atomic(Bool).new(false)
      @done = Channel(Nil).new
      @found : Array(Held) | Exception = [] of Held

      def initialize(path : String, count : Proc(Database, Array(Held)))
        work = -> do
          @found = read(path, count)
          @done.close
        end
        {% if flag?(:without_mt) && !flag?(:execution_context) %}
          spawn { work.call }
        {% else %}
          (@@aside ||= Fiber::ExecutionContext::Concurrent.new("burl-forks")).spawn { work.call }
        {% end %}
      end

      # What was counted; raises what stopped the count.
      def wait : Array(Held)
        @done.receive?
        found = @found
        found.is_a?(Exception) ? raise(found) : found
      end

      # Ends the count, and returns once its handle on the notebook is closed.
      def stop : Nil
        @stopped = true
        @stop.set(true)
        @done.receive?
      end

      private def read(path : String, count : Proc(Database, Array(Held))) : Array(Held) | Exception
        reader = Database.open_reader(path, read_only: true)
        begin
          reader.stop_reads_when { @stop.get }
          reader.snapshot { count.call(reader) }
        ensure
          reader.close
        end
      rescue ex
        ex
      end
    end
  end
end
