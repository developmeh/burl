module Burl
  # A note's history on this machine (ADR-0067, plan 285 DELETEGUARD F2):
  # one `note_log` row per change this machine's own writers made, outside
  # the hash, never drained or synced, and emptied in every copy of the
  # file. Restore reads a deleted note's old place from it; the history
  # view (HV1, HV2) is to read the rest.
  #
  # A row is written in its change's own write window where the writer
  # has one, so the two commit together or not at all.
  module NoteLog
    KINDS = %w[save create rename move delete restore purge rollback]

    # Who made the changes this process logs: nil for the person at this
    # machine (burl-ui, the phone, the CLI), `mcp:<client name>` for
    # burl-mcp, set from the client's `initialize`.
    class_property by : String? = nil

    # A replayed write's source, time and writer (ADR-0070 section 4,
    # WLOG-4): set only inside `.replaying`, so every row written there has
    # `via = 'log'` and the entry's own `by` and `at`. Nil outside it, so
    # a write made directly logs `via` NULL and the time it ran.
    class_getter via : String? = nil
    class_getter replayed_at : String? = nil

    # Runs the block with this process's rows attributed to a write-log
    # entry: `via` 'log', or 'queue' for the window's queue (ADR-0074),
    # and the entry's `by` and `at`. Restores the three on the way out,
    # raise or not.
    def self.replaying(by : String?, at : String, via : String = "log", &)
      saved = {@@by, @@via, @@replayed_at}
      @@by, @@via, @@replayed_at = by, via, at
      begin
        yield
      ensure
        @@by, @@via, @@replayed_at = saved
      end
    end

    record Entry,
      seq : Int64,
      at : String,
      note : String,
      kind : String,
      version : String?,
      from_parent : String?,
      from_sort_key : String?,
      by : String?

    # Appends one row for note `id`, whose `stable_id` and current hash
    # are read on `conn`, so a caller inside a window logs the note as
    # that window leaves it. `from_parent_id` and `from_sort_key` are
    # where a `move` or a `delete` took the note from: a nil parent with a
    # sort key is the top of the tree.
    def self.append!(conn : DB::Connection, id : Int64, kind : String,
                     from_parent_id : Int64? = nil, from_sort_key : String? = nil) : Nil
      raise ArgumentError.new("#{kind.inspect} is not a note_log kind") unless KINDS.includes?(kind)
      Merkle.settle(conn, id)
      conn.exec <<-SQL, replayed_at, kind, from_parent_id, from_sort_key, by, via, id
        INSERT INTO note_log (at, note, kind, version, from_parent, from_sort_key, by, via)
        SELECT COALESCE(:at, strftime('%Y-%m-%dT%H:%M:%fZ', 'now')), n.stable_id, :kind, h.hash,
               (SELECT p.stable_id FROM notes p WHERE p.id = :from_parent),
               :from_sort_key, :by, :via
          FROM notes n LEFT JOIN note_hashes h ON h.note_id = n.id
         WHERE n.id = :id
        SQL
    end

    # A `purge` row for each of `stable_ids`, notes already removed, and
    # `version` cleared on every earlier row of theirs: a purged note's
    # bytes then live only as long as its `delete` history point.
    def self.purged!(conn : DB::Connection, stable_ids : Array(String)) : Nil
      stable_ids.each do |stable_id|
        conn.exec "UPDATE note_log SET version = NULL WHERE note = ? AND version IS NOT NULL", stable_id
        conn.exec <<-SQL, stable_id, "purge", by
          INSERT INTO note_log (at, note, kind, by)
          VALUES (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'), ?, ?, ?)
          SQL
      end
    end

    # Clears `version` on every row of note `id` and every note under it,
    # just before `Notes#delete` removes them (HV1). Deleted.purge! adds
    # its `purge` rows after; any other removal, such as undoing a
    # create, writes no row, but leaves no bytes pinned either.
    # Otherwise a removed note's `create` row would keep one version a
    # day past thinning, for good.
    def self.forget_subtree!(conn : DB::Connection, id : Int64) : Nil
      conn.exec <<-SQL, id
        UPDATE note_log SET version = NULL
         WHERE version IS NOT NULL AND note IN (
           WITH RECURSIVE sub(id) AS (
             SELECT ? UNION ALL SELECT n.id FROM notes n JOIN sub ON n.parent_id = sub.id)
           SELECT stable_id FROM notes WHERE id IN (SELECT id FROM sub))
        SQL
    end

    # Note `id`'s current hash on `conn`, or nil for a note not hashed
    # yet. `Notes#publishing` reads it either side of a body write, so a
    # write that changed nothing logs no `save`.
    def self.version_of(conn : DB::Connection, id : Int64) : Bytes?
      Merkle.settle(conn, id)
      conn.query_one?("SELECT hash FROM note_hashes WHERE note_id = ?", id, as: Bytes)
    end

    # How long every logged version is kept before `.thin!` keeps one a
    # day (Paul, REVIEW 2082 Q3: "Every save for 30 days, then one a day").
    KEEP_EVERY_DAYS = 30

    # Thins the log as Paul ruled (REVIEW 2082 Q3, HV1): every row younger
    # than `KEEP_EVERY_DAYS` keeps its version; past that, a note keeps
    # the version of its last row of each calendar day in `location`, and
    # its other rows of that day keep the row with `version` NULL. Every
    # kind is thinned alike, so a day keeps the note as it stood when the
    # day ended, whether a save, a rename, a move or a delete left it so.
    # A row keeps `from_parent` and `from_sort_key`, so Restore still
    # finds a thinned `delete`'s old place. Returns how many versions it
    # cleared.
    #
    # The day is the machine's local calendar day at thinning time
    # (`Time::Location.load_local` in production, read on every run), not
    # UTC's: "one a day" is the person's day. A zone that changes between
    # two thinnings can leave two versions on a day thinned under each,
    # never none.
    #
    # Rows already cleared are not read again, so each run reads the rows
    # that crossed the cutoff since the last one, plus each note's one
    # survivor per day before them.
    def self.thin!(db : DB::Database | DB::Connection, now : Time, location : Time::Location,
                   keep_every_days : Int32 = KEEP_EVERY_DAYS) : Int64
      cutoff = (now - keep_every_days.days).to_utc.to_s("%Y-%m-%dT%H:%M:%S.%LZ")
      newest = {} of {String, String} => Int64
      older = [] of Int64
      db.query(<<-SQL, cutoff) do |rs|
        SELECT seq, note, at FROM note_log
         WHERE version IS NOT NULL AND at <= ?
         ORDER BY seq
        SQL
        rs.each do
          seq, note, at = rs.read(Int64), rs.read(String), rs.read(String)
          key = {note, Time.parse_rfc3339(at).in(location).to_s("%F")}
          newest[key]?.try { |kept| older << kept }
          newest[key] = seq
        end
      end
      older.each_slice(500) do |slice|
        db.exec "UPDATE note_log SET version = NULL WHERE seq IN (#{Array.new(slice.size, "?").join(", ")})",
          args: slice.map(&.as(DB::Any))
      end
      older.size.to_i64
    end

    # Where the newest `delete` row says `stable_id` was: its parent's
    # `stable_id` (nil for the top of the tree) and its sort key. Nil when
    # no `delete` row names it, such as a delete from before the log.
    def self.deleted_from(db : DB::Database | DB::Connection, stable_id : String) : {String?, String}?
      db.query_one?(<<-SQL, stable_id, as: {String?, String?}).try do |(parent, sort_key)|
        SELECT from_parent, from_sort_key FROM note_log
         WHERE note = ? AND kind = 'delete'
         ORDER BY seq DESC LIMIT 1
        SQL
        sort_key ? {parent, sort_key} : nil
      end
    end

    # Empties `note_log` in the copy at `path` (ADR-0067): a copy is a new
    # notebook and this machine's history is not part of it. Nothing is
    # collected here. The versions only the log kept become garbage in the
    # copy, as every unreachable object a copy is made with already is,
    # and the copy's first compaction frees them: collecting here took a
    # Save As of a 230k-object notebook from about 0.9 s to about 15 s.
    def self.strip_copy!(path : String) : Nil
      encoded = URI.encode_path(File.expand_path(path))
      DB.open("sqlite3://#{encoded}?initial_pool_size=1&max_pool_size=1&max_idle_pool_size=1") do |db|
        # A file copied as it stands, never migrated (a schema-0 snapshot,
        # `cli_spec`), has no log to strip.
        next unless db.scalar("SELECT count(*) FROM sqlite_schema WHERE type = 'table' AND name = 'note_log'").as(Int64) > 0
        next if db.scalar("SELECT count(*) FROM note_log").as(Int64).zero?
        clear!(db)
      end
    end

    # Empties the log on `session`: a copy starts with none (ADR-0067).
    # `Fork.write!` calls it on the fork it has just built, whose linked
    # folder logged a `create` (plan 2184 RECORDS-1).
    def self.clear!(session : DB::Database | DB::Connection) : Nil
      session.exec "DELETE FROM note_log"
    end

    # Entry `seq`'s note and the version it kept, or nil for no such entry.
    def self.kept_at(db : DB::Database | DB::Connection, seq : Int64) : {String, Bytes?}?
      db.query_one?("SELECT note, version FROM note_log WHERE seq = ?", seq, as: {String, Bytes?})
    end

    # The newest entry's `seq`, or 0 for an empty log.
    def self.last_seq(conn : DB::Connection) : Int64
      conn.scalar("SELECT IFNULL(MAX(seq), 0) FROM note_log").as(Int64)
    end

    # Turns note `stable_id`'s `save` rows after entry `after` into
    # `rollback` rows naming entry `seq` in `from_sort_key` (plan 285 HV2,
    # `Notes#roll_back!`). Whether any row was turned.
    def self.mark_rollback!(conn : DB::Connection, stable_id : String, seq : Int64, after : Int64) : Bool
      conn.exec(<<-SQL, seq.to_s, stable_id, after).rows_affected > 0
        UPDATE note_log SET kind = 'rollback', from_sort_key = ?
         WHERE note = ? AND kind = 'save' AND seq > ?
        SQL
    end

    # Every row for `stable_id`, oldest first.
    # Has this machine ever logged a change to the note? A note whose
    # `create` the window's queue set aside never was (ADR-0074).
    def self.any?(db : DB::Database | DB::Connection, stable_id : String) : Bool
      !db.query_one?("SELECT 1 FROM note_log WHERE note = ? LIMIT 1", stable_id, as: Int64).nil?
    end

    def self.entries(db : DB::Database | DB::Connection, stable_id : String) : Array(Entry)
      entries = [] of Entry
      db.query(<<-SQL, stable_id) do |rs|
        SELECT seq, at, note, kind, version, from_parent, from_sort_key, by
          FROM note_log WHERE note = ? ORDER BY seq
        SQL
        rs.each do
          entries << Entry.new(rs.read(Int64), rs.read(String), rs.read(String), rs.read(String),
            rs.read(Bytes?).try { |b| Merkle.hex(b) }, rs.read(String?), rs.read(String?), rs.read(String?))
        end
      end
      entries
    end
  end
end
