require "json"
require "./write_transaction"
require "./note_log"
require "./version"

module Burl
  # The write log (ADR-0070, plan 2320): the one table an older burl may
  # append to on a file a newer burl upgraded. This module is its only
  # writer, and it writes one kind of row, a `save` (WLOG-2). Replay is
  # WLOG-4's.
  #
  # **Nothing else is allowed.** `.keep_save!` opens `WriteTransaction`'s
  # `log_only` window, which skips only the newer-file refusals, and
  # under the lock it checks the table still has the frozen v42 shape
  # (`SchemaKnowledge.log_frozen?`) before its one INSERT. A file that is
  # replaced, moved away, damaged, unwritable on disk or held elsewhere
  # still refuses, as section 5 rules.
  module WriteLog
    # Log format 1 is `write_log` (Paul, REVIEW 2322 Q1): its columns and
    # the JSON in `base` and `change`. A change to either is a new table.
    TABLE = "write_log"

    # `write_log`'s columns at v42, as `pragma_table_xinfo` reads them:
    # name, declared type, NOT NULL, primary-key position. Frozen: no
    # later format changes them (ADR-0070 section 3).
    FROZEN_COLUMNS = [
      {"seq", "INTEGER", false, 1_i64},
      {"at", "TEXT", true, 0_i64},
      {"note", "TEXT", true, 0_i64},
      {"kind", "TEXT", true, 0_i64},
      {"base", "TEXT", false, 0_i64},
      {"change", "TEXT", true, 0_i64},
      {"from_parent", "TEXT", false, 0_i64},
      {"from_sort_key", "TEXT", false, 0_i64},
      {"by", "TEXT", false, 0_i64},
      {"writer", "TEXT", true, 0_i64},
    ]

    # A save's `base` when its writer took no read of the note:
    # `Notes#set_body`, `#append_body`, `#set_body_lines`, and a forced
    # `#merge_body_lines` (coordinator, 2026-12-07, WLOG-2 Q2). The note's
    # current lines would be the newer burl's text, which this writer
    # never saw. Replay asks about every line such an entry changes
    # (WLOG-5), and never applies it clean.
    UNKNOWN_BASE = %("unknown")

    # A `base` of the lines a writer read: `[stable_id, text]` pairs.
    def self.base_of(blocks : Array(Blocks::Block)) : String
      blocks.map { |block| {block.stable_id, block.text} }.to_json
    end

    # The kinds this build appends and replays (ADR-0070 section 2): a
    # `save` (WLOG-2), a `create` and a `rename` (WLOG-6), a `move`, a
    # `delete` and a `restore` (WLOG-7).
    KINDS = %w[save create rename move delete restore]

    # Appends a `save` entry for note `id` in place of the write `refused`
    # stood for, and raises `KeptInLog` once it commits (`.keep!`).
    def self.keep_save!(session : Merkle::Session, id : Int64, base : String,
                        change : Array({String?, String}), refused : Exception) : NoReturn
      keep!(session, "save", id, base, change.to_json, refused)
    end

    # Appends one entry of `kind` in place of the write `refused` stood
    # for, and raises `KeptInLog` once it commits. `note` is the note's
    # row id, read for its `stable_id` under the lock, or, for a
    # `create`, the `stable_id` its writer minted. Raises `refused`
    # unchanged when the log cannot take it: a session that is a
    # connection (an outer window owns the refusal), a log whose shape is
    # not the frozen one, or a note that is not there.
    #
    # `from_parent` (a parent's row id, nil for the top of the tree) and
    # `from_sort_key` are a `move`'s and a `delete`'s old place, in the
    # columns `note_log` keeps them in (ADR-0070 section 1).
    #
    # **Or the window's queue takes it** (ADR-0074 section 2): on a
    # database burl-ui attached a queue to, a write refused by the lock,
    # or made while earlier changes still wait, becomes a queue entry of
    # the same shape, and `Queued` is raised instead. Any refusal that is
    # neither the lock nor a newer file is raised unchanged, and so is any
    # inside `WriteQueue#refusing`.
    def self.keep!(session : Merkle::Session, kind : String, note : Int64 | String,
                   base : String?, change : String, refused : Exception,
                   from_parent : Int64? = nil, from_sort_key : String? = nil) : NoReturn
      raise ArgumentError.new("#{kind.inspect} is not a write_log kind") unless KINDS.includes?(kind)
      raise refused unless session.is_a?(DB::Database)
      if (queue = WriteQueue.for(session)) && !queue.landing? && !queue.refusing? && !queue.acting? && (WriteQueue.lock?(refused) || queue.waiting?)
        queue!(queue, session, kind, note, base, change, refused, from_parent, from_sort_key)
      end
      raise refused unless refused.is_a?(NewerFileRefused | UnknownSchemaRefused)
      seq, stable_id = WriteTransaction.open(session, log_only: true) do |conn|
        raise refused unless SchemaKnowledge.log_frozen?(conn)
        stable = note.is_a?(String) ? note : conn.query_one?("SELECT stable_id FROM notes WHERE id = ?", note, as: String)
        raise refused unless stable
        parent = from_parent.try { |pid| conn.query_one?("SELECT stable_id FROM notes WHERE id = ?", pid, as: String) }
        conn.exec <<-SQL, stable, kind, base, change, parent, from_sort_key, NoteLog.by, VERSION
          INSERT INTO write_log (at, note, kind, base, change, from_parent, from_sort_key, by, writer)
          VALUES (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'), ?, ?, ?, ?, ?, ?, ?, ?)
          SQL
        {conn.scalar("SELECT last_insert_rowid()").as(Int64), stable}
      end
      raise KeptInLog.new(seq, stable_id, refused, SchemaKnowledge.refused_while_open?(session))
    end

    # `.keep!`'s queue arm: the entry `.keep!` would have logged, appended
    # to the window's queue file, then `Queued`. The ids are read without
    # the lock, which reads do not need.
    private def self.queue!(queue : WriteQueue, session : DB::Database, kind : String, note : Int64 | String,
                            base : String?, change : String, refused : Exception,
                            from_parent : Int64?, from_sort_key : String?) : NoReturn
      # A waiting note's id names it in the queue alone (slice 2b).
      stable = note.is_a?(String) ? note : queue.provisional_stable(note) || session.query_one?("SELECT stable_id FROM notes WHERE id = ?", note, as: String)
      raise refused unless stable
      parent = from_parent.try { |pid| queue.provisional_stable(pid) || session.query_one?("SELECT stable_id FROM notes WHERE id = ?", pid, as: String) }
      seq = queue.append!(kind, stable, base, change, parent, from_sort_key)
      raise Queued.new(seq, stable, refused)
    end

    # A `move`'s and a `restore`'s change (ADR-0070 section 1, shapes named
    # on 2026-12-08, before any such entry was written): where the note
    # goes, `parent` as its `stable_id` (nil for the top of the tree).
    # A `delete`'s change is `{}`: Deleted is where it goes.
    struct Placed
      include JSON::Serializable

      getter parent : String?
      getter sort_key : String

      def initialize(@parent, @sort_key)
      end
    end

    # A `create` entry's change (ADR-0070 section 1, with `icon` and
    # `extension` named on 2026-12-08, before any create entry was
    # written): the note as its writer would have inserted it. `parent`
    # is the parent's `stable_id`, or nil for the top of the tree.
    struct Created
      include JSON::Serializable

      getter title : String
      getter format : String
      getter parent : String?
      getter sort_key : String?
      getter icon : String?
      getter extension : String?
      getter lines : Array(String)

      def initialize(@title, @format, @parent, @sort_key, @icon, @extension, @lines)
      end
    end

    # One row of the log, as replay reads it. `from_parent`, the note's
    # parent when the change was made, is read only by the window's queue
    # (`Notes#replay_queued_move!`).
    record Entry, seq : Int64, at : String, note : String, kind : String,
      base : String?, change : String, by : String?, from_parent : String? = nil do
      # The base's `[stable_id, text]` pairs, or nil when there is none to
      # trust: `"unknown"`, NULL, or anything that is not that JSON.
      def known_base : Array({String, String})?
        text = base || return nil
        return nil if text == UNKNOWN_BASE
        Array({String, String}).from_json(text)
      rescue JSON::ParseException | TypeCastError
        nil
      end

      # The change's lines, as `Notes#merge_body_lines` takes them.
      def lines : Array({String?, String})
        Array({String?, String}).from_json(change)
      end
    end

    # Replays every entry this build may apply, on the home file a burl
    # opened to write (ADR-0070 section 4, plan 2320 WLOG-4). Called at
    # exactly five places: burl-ui's open at start, its notebook switch,
    # and its pickup of another process's commit (`App#detect_external_
    # change!`, WLOG-9); burl-mcp's start, and its first tool call after
    # another process's commit (`Tools#call`, WLOG-9). Never by an opener,
    # since copies, forks, sync pulls and imports open files too, and
    # never on a read-only open. Returns how many entries it applied.
    #
    # A file this build may not write (held elsewhere, unwritable,
    # damaged, replaced, or a newer burl's) is left as it is. Entries go
    # in `at` order, then `seq`: `write_log` is the only log this build
    # knows. Each is its own window (`Notes#replay_kept!`), so a crash
    # between two leaves the rest for the next open, and a second burl
    # replaying the same entries finds each one gone and skips it.
    #
    # **An empty log costs one query** (coordinator, 2026-12-08, WLOG-9),
    # since burl-mcp asks after every outside commit: whether `write_log`
    # has a row, by its rowid key. A file with no log table answers no.
    def self.replay!(session : DB::Database) : Int32
      begin
        WriteTransaction.refuse_unwritable!(session)
      rescue SQLite3::Exception
        return 0
      end
      return 0 if SchemaKnowledge.refused_while_open?(session)
      return 0 unless any?(session)
      entries = session.query_all(<<-SQL, as: {Int64, String, String, String, String?, String, String?, String?})
        SELECT seq, at, note, kind, base, change, by, from_parent FROM write_log ORDER BY at, seq
        SQL
      return 0 if entries.empty?
      # A kept change is added without a writer, as at launch: no write
      # row, whichever open replays it. History keeps the entry's own `by`
      # and `at`, with via 'log'.
      notes = Notes.new(session, writer: nil)
      # A kept move the notebook cannot take is not made, and why is kept
      # for the window to say once (WLOG-7, `.take_not_moved`).
      not_moved = {} of String => WriteQueue::NotMoved
      replayed = notes.replaying_kept_moves(not_moved) do
        entries.count { |row| notes.replay_kept!(Entry.new(*row)) }
      end
      not_moved!(session, not_moved.values)
      replayed
    end

    # Does `write_log` hold a row? One query. A file without the table (a
    # copy of an older file before its migration) answers false.
    def self.any?(session : DB::Database) : Bool
      session.query_one("SELECT EXISTS (SELECT 1 FROM write_log)", as: Bool)
    rescue ex : SQLite3::Exception
      raise ex unless ex.message.try(&.includes?("no such table"))
      false
    end

    # Empties every log in the copy at `path`: a copy carries no entries
    # (ADR-0070 section 4). A burl that can write replayed them already,
    # and one that cannot left them in its own file for the next replay.
    # A copy that kept them would be replayed twice, once from each file.
    def self.strip_copy!(path : String) : Nil
      encoded = URI.encode_path(File.expand_path(path))
      DB.open("sqlite3://#{encoded}?initial_pool_size=1&max_pool_size=1&max_idle_pool_size=1") do |db|
        next unless db.scalar("SELECT count(*) FROM sqlite_schema WHERE type = 'table' AND name = ?", TABLE).as(Int64) > 0
        db.exec "DELETE FROM write_log"
      end
    end
  end
end

require "./write_log_not_moved"
