require "db"

module Burl
  # "Export SQL...": a real `sqlite3 .dump` equivalent -- the schema as
  # `CREATE` statements plus every row as an `INSERT`, as plain text a
  # human can read and a stock `sqlite3` can replay. Not a new burl file
  # format: the output is ordinary SQL, and the thing that proves it is
  # the round-trip spec (`backend/spec/sql_export_spec.cr`), which feeds
  # the export straight back into a blank SQLite file and reopens the
  # result with `Database.open`.
  #
  # Takes a `DB::Database` rather than a `Burl::Database` on purpose:
  # nothing here knows what a note is, and the one thing it *would* have
  # to know about a `.burl` (the ZIP tail) is deliberately not exported.
  # A tail is a derived artifact of `Database#save` (ADR-0011) and is
  # rebuilt from the notes on the next save of whatever file this script
  # is replayed into.
  #
  # ## Why this is not just "run sqlite3 .dump"
  #
  # The shell's own `.dump` is not replayable into a plain connection
  # here. Checked by running it against this exact schema rather than
  # assumed: it prints `/* WARNING: Script requires that
  # SQLITE_DBCONFIG_DEFENSIVE be disabled */`, then reconstructs
  # `notes_fts` by writing a row into `sqlite_schema` under `PRAGMA
  # writable_schema=ON` and dumping the FTS5 shadow tables
  # (`notes_fts_data`/`_idx`/`_docsize`/`_config`) as raw blobs. That is
  # the right call for a tool that must reproduce a corrupt or
  # unknown-extension database byte for byte, and the wrong one for an
  # export burl offers a user: it depends on a connection flag the
  # importer has to have set, and it copies an index burl can simply
  # rebuild.
  #
  # So this emits the ordinary `CREATE VIRTUAL TABLE` and, once the data
  # is in, one `INSERT INTO notes_fts(notes_fts) VALUES('rebuild');` --
  # FTS5's own documented reindex command, which is exactly right for an
  # external-content index whose content table has just been repopulated
  # (`backend/db/schema.sql`). Shadow tables are skipped entirely; they
  # are the index's private storage, and re-creating them by hand while
  # also asking FTS5 to rebuild would be two conflicting sources for one
  # fact.
  #
  # ## Statement order, and why triggers come last
  #
  # Tables (and their rows) first, then indexes/triggers/views, then the
  # FTS rebuild. That ordering is load-bearing rather than tidy:
  # `schema.sql`'s `notes_fts_ai` trigger inserts into `notes_fts` on
  # every `INSERT INTO notes`, so creating it before the data would index
  # every row on the way in and *then* be asked to rebuild -- and
  # `notes_set_updated_at` would rewrite `updated_at` on rows whose
  # timestamps this export is trying to preserve exactly. Deferring every
  # trigger until after the last `INSERT` is the same thing the sqlite3
  # shell does, for the same reason.
  #
  # ## The one thing `sqlite_schema` cannot tell you (#55)
  #
  # `PRAGMA user_version` lives in the database *header*, not in
  # `sqlite_schema` -- so a dump built by walking that table (this one,
  # and the sqlite3 shell's own `.dump`, which omits it for the same
  # reason) reproduces the schema exactly and says nothing at all about
  # the stamp. Replaying one produced a file reading 0 while holding
  # whatever schema it was handed. This emits the stamp, inside the same
  # transaction as the rows, so a replay is atomic in the number as well
  # as in the data: `PRAGMA user_version` is journalled, and a `ROLLBACK`
  # takes it back with everything else. Checked against sqlite rather
  # than assumed, because a header write that ignored the transaction
  # would leave a half-restored file claiming to be current.
  #
  # **The source file's own number, never `Migrate::CURRENT_VERSION`**,
  # and that is ADR-0025 rather than fastidiousness. The stamp is
  # bookkeeping with three uncoordinated allocators behind it -- a file
  # another lineage carried past this build's constant keeps its number
  # -- so substituting the constant here would invent a fact about
  # somebody else's file. Reproducing what is there is the whole job.
  #
  # None of this makes the restore *depend* on the number, which is the
  # property that had to survive the fix. No migration step reads
  # `PRAGMA user_version` (ADR-0025) and neither does
  # `Burl::SchemaKnowledge` (#108), so `Burl::Migrate.run`'s existence
  # guards -- `#stable_id_column?`, `#table?`, `#column?`,
  # `#live_tree_current?` -- run on a restored dump identically whether
  # it arrives stamped 0 or stamped current. The only line in `.run` the
  # number reaches is the forward-only stamp at the bottom, which a
  # correct dump simply leaves with nothing to do. The guards are not
  # retired by this and cannot be: they never see the number.
  module SqlExport
    # Objects the export skips outright: SQLite's own internal ones
    # (`sqlite_sequence`, `sqlite_autoindex_*`, ...), which the engine
    # recreates for itself.
    INTERNAL_PREFIX = "sqlite_"

    private record SchemaObject, type : String, name : String, sql : String

    # Tables written with their schema and no rows: `note_log` is this
    # machine's history, and an export is a new notebook (ADR-0067). The
    # versions it named stay in the dump as unreachable objects, as other
    # garbage does, and the replayed file's first compaction frees them.
    ROWS_LEFT_OUT = %w[note_log]

    def self.write(db : DB::Database, io : IO) : Nil
      objects = schema_objects(db)
      virtual = objects.select { |o| o.type == "table" && virtual_table?(o.sql) }
      shadow_prefixes = virtual.map { |o| "#{o.name}_" }

      io << "-- burl SQL export (see backend/src/burl/sql_export.cr).\n"
      io << "-- Replay into an empty database:  sqlite3 new.db < this-file.sql\n"
      # Off while replaying, on the way every dump does it: rows arrive in
      # `sqlite_master` order, not in an order that satisfies every
      # foreign key at every intermediate step (`notes.parent_id`
      # references `notes` itself, so even one table is enough to hit
      # this). The constraints are still in the schema and still enforced
      # by whatever opens the result afterwards.
      io << "PRAGMA foreign_keys=OFF;\n"
      io << "BEGIN TRANSACTION;\n"
      # Inside the transaction, so a replay that dies half way through
      # leaves neither the rows nor a stamp describing them. Emitted
      # unconditionally, `= 0` included: a 0.x file's dump saying so out
      # loud is the honest answer and a no-op on the way into a blank
      # database, and an export with no branch in it has no branch to get
      # wrong.
      io << "PRAGMA user_version = " << user_version(db) << ";\n"

      objects.each do |object|
        next unless object.type == "table"
        next if shadow_prefixes.any? { |p| object.name.starts_with?(p) }
        io << object.sql << ";\n"
        next if virtual_table?(object.sql)
        next if ROWS_LEFT_OUT.includes?(object.name)
        write_rows(db, object.name, object.sql, io)
      end

      objects.each do |object|
        next if object.type == "table"
        io << object.sql << ";\n"
      end

      virtual.each do |object|
        next unless fts5_table?(object.sql)
        quoted = quote_identifier(object.name)
        io << "INSERT INTO " << quoted << "(" << quoted << ") VALUES('rebuild');\n"
      end

      io << "COMMIT;\n"
    end

    # The stamp the source file actually carries -- see the header for
    # why this is read off the database rather than taken from
    # `Burl::Migrate::CURRENT_VERSION`. `PRAGMA user_version` is a header
    # integer and can be nothing else, but `DB::Any` does not know that,
    # so it is narrowed here rather than at the call site.
    private def self.user_version(db : DB::Database) : Int64
      db.scalar("PRAGMA user_version").as(Int64)
    end

    # Every named object in the schema, in creation order (`sqlite_master`
    # is written in the order things were created, and its rowid is that
    # order). Materialised into an array before any row is read: the row
    # dump below opens its own queries, and holding this result set open
    # across them would pin a pooled connection for the whole export.
    private def self.schema_objects(db : DB::Database) : Array(SchemaObject)
      objects = [] of SchemaObject
      db.query("SELECT type, name, sql FROM sqlite_master WHERE sql IS NOT NULL ORDER BY rowid") do |rs|
        rs.each do
          type = rs.read(String)
          name = rs.read(String)
          sql = rs.read(String)
          next if name.starts_with?(INTERNAL_PREFIX)
          objects << SchemaObject.new(type, name, sql)
        end
      end
      objects
    end

    # Rows go out in rowid order, because a replay numbers them in the
    # order they arrive and a reader can mean that order: the author card
    # names the writer whose `line_attributions` row arrived last, by
    # rowid (plan 411). A bare `SELECT *` happens to scan in rowid order,
    # but no query plan promises it, and `reverse_unordered_selects` is
    # enough to turn it round (sql_export_spec.cr). A `WITHOUT ROWID`
    # table has no rowid, and so no arrival order to keep.
    private def self.write_rows(db : DB::Database, table : String, sql : String, io : IO) : Nil
      quoted = quote_identifier(table)
      order = without_rowid?(sql) ? "" : " ORDER BY rowid" # rule:exportrowid
      db.query("SELECT * FROM #{quoted}#{order}") do |rs|
        columns = (0...rs.column_count).map { |i| quote_identifier(rs.column_name(i)) }.join(", ")
        rs.each do
          values = (0...rs.column_count).map { literal(rs.read) }.join(", ")
          io << "INSERT INTO " << quoted << " (" << columns << ") VALUES (" << values << ");\n"
        end
      end
    end

    # `CREATE VIRTUAL TABLE` in any spacing/case SQLite accepted when the
    # table was declared -- matched against the stored `sql`, which is the
    # user's original text, not a normalised form.
    private def self.virtual_table?(sql : String) : Bool
      !!sql.match(/\A\s*CREATE\s+VIRTUAL\s+TABLE\b/i)
    end

    # A table's options follow its closing parenthesis, so only the text
    # after the last `)` is read: a column comment or a default naming
    # WITHOUT ROWID cannot match.
    private def self.without_rowid?(sql : String) : Bool
      options = sql[(sql.rindex(')') || -1) + 1..]
      !!options.match(/\bWITHOUT\s+ROWID\b/i)
    end

    private def self.fts5_table?(sql : String) : Bool
      !!sql.match(/\bUSING\s+fts5\b/i)
    end

    # Double-quoted, with any embedded quote doubled -- SQL's own escape,
    # and the reason identifiers are never interpolated raw even though
    # every name in this schema happens to be a plain word today.
    private def self.quote_identifier(name : String) : String
      %("#{name.gsub('"', "\"\"")}")
    end

    # One SQLite value as a literal.
    #
    # `Bytes` becomes a blob literal rather than anything text-shaped:
    # the attachment tables (`sqlar`, `file_chunks`) hold real binary, and
    # a blob written back as a string would not compare equal to what came
    # out. The float cases mirror what the sqlite3 shell's own dump emits
    # -- `9e999` overflows to infinity on the way back in, and there is no
    # literal at all for NaN, which is why it degrades to NULL.
    private def self.literal(value : DB::Any) : String
      case value
      when Nil    then "NULL"
      when Bool   then value ? "1" : "0"
      when Int    then value.to_s
      when String then "'#{value.gsub("'", "''")}'"
      when Bytes  then "X'#{value.hexstring}'"
      when Time   then "'#{value.to_rfc3339}'"
      when Float
        if value.nan?
          "NULL"
        elsif value.infinite?
          value > 0 ? "9e999" : "-9e999"
        else
          # Crystal's `Float64#to_s` is the shortest representation that
          # round-trips, so this is exact rather than merely close.
          # `notes.sort_key` used to be the reason this mattered; ticket
          # #44 made it TEXT, and no column in the schema is a REAL any
          # more. Kept because the exporter is generic over whatever a
          # query hands it, not because something needs it today.
          value.to_s
        end
      else
        raise "burl: cannot export a #{value.class} value as SQL"
      end
    end
  end
end
