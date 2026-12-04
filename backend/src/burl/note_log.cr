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
      conn.exec <<-SQL, kind, from_parent_id, from_sort_key, by, id
        INSERT INTO note_log (at, note, kind, version, from_parent, from_sort_key, by)
        SELECT strftime('%Y-%m-%dT%H:%M:%fZ', 'now'), n.stable_id, :kind, h.hash,
               (SELECT p.stable_id FROM notes p WHERE p.id = :from_parent),
               :from_sort_key, :by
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
        db.exec "DELETE FROM note_log"
      end
    end

    # Every row for `stable_id`, oldest first.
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
