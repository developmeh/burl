require "db"
require "sqlite3"
require "./database"

module Burl
  # Answers one question about an *open* `.burl`, once, and remembers the
  # answer: does its live schema contain anything this build's own
  # `schema.sql` does not declare? Ticket #108's write guard is built on
  # this rather than on `PRAGMA user_version`, and the reason is ADR-0025,
  # extended rather than contradicted -- see that ADR's amendment for the
  # full argument. The short version: this codebase spent #162 proving
  # that the number is bookkeeping with three uncoordinated allocators
  # behind it, and a write guard that reads it anyway reopens exactly the
  # hazard #162 closed, one layer up.
  #
  # ## Why the schema and not the number, concretely
  #
  # Two files can carry the identical `user_version` above
  # `Burl::Migrate::CURRENT_VERSION` for opposite reasons. `~/Documents/
  # untitled.burl` and `~/repos/burl/burl.burl` were stamped 7 by the
  # shader branch months before it merged (ADR-0025's own context table);
  # `Burl::Migrate.run`'s schema probes bring a file like that fully
  # current regardless of what number it carries, so by the time this
  # asks, its schema is byte-for-byte what a fresh database has. A file
  # `ticket #108`'s reproduction actually built -- hand-stamped past
  # `CURRENT_VERSION` with nothing done to its schema -- carries the same
  # kind of "too high" number while genuinely holding structure this
  # build has never seen. `WriteTransaction.open` cannot tell those two
  # apart by reading a header integer, because the integer is identical
  # either way. It can tell them apart by asking what tables, indexes,
  # triggers and views are actually there.
  #
  # ## The asymmetry, and why it has to be one
  #
  # A schema *missing* something this build knows about is not this
  # module's business -- that is `Burl::Migrate`'s job, and reporting it
  # here as "unknown" would refuse every `.sql` import on the way in (a
  # dump is replayed into a blank file and reaches this before
  # `Migrate.run` has repaired anything, so a dump of an older schema
  # arrives genuinely behind; before ticket #55 it also arrived stamped
  # 0, which is a separate fact this module has never read) and every
  # 0.x file mid-migration. Only *extra* structure -- a table, an index,
  # a trigger, a view, or a column this build's `schema.sql` does not
  # mention -- is refused. Missing is quietly not this module's concern;
  # extra is the whole of it.
  #
  # ## What "extra" does not mean
  #
  # `sqlite_autoindex_*` and any other `sqlite_`-prefixed name are
  # SQLite's own bookkeeping for a `UNIQUE`/`PRIMARY KEY` constraint
  # without an explicit index -- deterministic given the constraint, not
  # an independent fact about the schema, and their exact names are not
  # something either side of this comparison controls closely enough to
  # trust. Comparing raw `sql` text the way `migrate_spec.cr`'s
  # `schema_of` does (correctly, for its own purpose: two databases built
  # by the *same* code) is not reused here for the same reason --
  # whitespace and quoting drift between a hand-built reference and a
  # decades-old file would read as "unknown" for nothing structural at
  # all. What is compared is a normalised **set**: `(type, name)` pairs
  # for every object, and column *names* per table.
  #
  # ## Cost
  #
  # Computed once, right after `Burl::Migrate.run` has done whatever
  # repair it is going to do, and cached against the `DB::Database`
  # pool's own identity -- not re-run per connection and never per write.
  # `Burl::WriteTransaction.open` reads the cached answer, which costs a
  # hash lookup.
  # **It caches two facts now, not one** (#563). The second is whether
  # the file's live tree was written by a *newer* burl, which the schema
  # cannot answer: a tag bump deliberately carries no schema change, so
  # a `burl-note-v8` notebook has a schema this build recognises down to
  # the last column and a tree it cannot read a word of.
  #
  # They live together rather than in a second module because they are
  # one question -- *may this build write to this file* -- asked of one
  # pool, computed at one moment, and dropped by one `#forget`. A
  # sibling module would need its own `remember!` at each of the three
  # open paths, which is a call somebody eventually forgets to add.
  module SchemaKnowledge
    @@unknown = {} of UInt64 => Array(String)
    @@from_the_future = {} of UInt64 => Bool
    @@format = {} of UInt64 => {Int64, Int64}
    # The highest `objects` rowid `#recheck_tags!` has looked past, per
    # pool; nil for a file with no `objects` table when it was opened.
    @@objects_seen = {} of UInt64 => Int64?
    @@held_elsewhere = Set(UInt64).new
    # Pools whose writes `#recheck!` refused because another process moved
    # the file past this build while it was open (BUG STALEUI, plan 284).
    @@refused_while_open = Set(UInt64).new
    @@damaged = {} of UInt64 => String
    # Pools whose file could not be written on disk when they were opened
    # (RO-CRASH, plan 2320): `chmod 444`, say. Every write is refused the
    # way a held file's is (`UnwritableRefused`).
    @@unwritable = Set(UInt64).new
    # Pools whose file holds this build's write log in its frozen shape
    # (`#log_frozen?`), asked at open and again when a write is refused
    # while open: a window on a newer file keeps taking typing only when
    # its saves can be kept (ADR-0070 section 6, plan 2320 WLOG-8).
    @@log_writable = Set(UInt64).new
    @@reference_objects : Set({String, String})? = nil
    @@reference_texts : Hash({String, String}, String)? = nil
    @@reference_special : Set({String, String})? = nil
    @@reference_columns : Hash(String, Set(String))? = nil
    @@reference_foreign_keys : Hash(String, Set(String))? = nil

    # Computes and remembers whether `db`'s current schema holds anything
    # this build's `schema.sql` does not declare, and whether its live
    # tree was written by a newer burl. Called once, from
    # `Burl::Database.open`/`.create`/`.in_memory`, after any migration
    # has already run -- calling this before that would ask the question
    # of a schema that is about to change and cache the wrong answer for
    # the rest of this database's life.
    def self.remember!(db : DB::Database) : Nil
      db.using_connection do |conn|
        @@unknown[db.object_id] = unknown_objects(conn)
        @@from_the_future[db.object_id] = Merkle.new(conn).live_tree_from_the_future?
        @@format[db.object_id] = format_of(conn)
        @@objects_seen[db.object_id] = objects_high_water(conn)
        if unwritable_on_disk?(conn)
          @@unwritable << db.object_id
        else
          @@unwritable.delete(db.object_id)
        end
        remember_log!(db, conn)
      end
    end

    # Does this pool's file hold this build's write log, so a save refused
    # because a newer burl owns the file is kept rather than lost
    # (WLOG-8)? A cached answer, safe to ask per frame.
    def self.log_writable?(db : DB::Database) : Bool
      @@log_writable.includes?(db.object_id)
    end

    private def self.remember_log!(db : DB::Database, conn : DB::Connection) : Nil
      if log_frozen?(conn)
        @@log_writable << db.object_id
      else
        @@log_writable.delete(db.object_id)
      end
    end

    # Was this pool's file not writable on disk when it was opened? A fifth
    # answer to *may this build write to this file*, and one SQLite would
    # otherwise give only at the first write, as "attempt to write a
    # readonly database", which burl-ui met at quit and died on (RO-CRASH,
    # measured in WLOG-0, note 2324). Asked at open only: a file whose mode
    # changes while it is open still meets SQLite's own error.
    def self.unwritable?(db : DB::Database) : Bool
      @@unwritable.includes?(db.object_id)
    end

    # May the write log take an INSERT on this connection, whatever else
    # the file holds (ADR-0070 section 3)? Only when `write_log` has
    # exactly its frozen v42 shape: the same columns, types, NOT NULLs and
    # key, STRICT, no default or hidden column, and no trigger or index on
    # it, since a trigger would run its own writes into tables this build
    # does not know. Asked under the log window's lock, on its connection.
    def self.log_frozen?(conn : DB::Connection) : Bool
      columns = [] of {String, String, Bool, Int64}
      extra = false
      conn.query(<<-SQL, WriteLog::TABLE) do |rs|
        SELECT name, type, "notnull", pk, dflt_value IS NOT NULL OR hidden <> 0
          FROM pragma_table_xinfo(?) ORDER BY cid
        SQL
        rs.each do
          columns << {rs.read(String), rs.read(String), rs.read(Int64) != 0, rs.read(Int64)}
          extra ||= rs.read(Int64) != 0
        end
      end
      return false if extra || columns != WriteLog::FROZEN_COLUMNS
      strict = conn.query_one?("SELECT strict FROM pragma_table_list WHERE schema = 'main' AND name = ?",
        WriteLog::TABLE, as: Int64)
      return false unless strict == 1
      conn.query_one("SELECT COUNT(*) FROM sqlite_schema WHERE tbl_name = ? AND type IN ('trigger', 'index')",
        WriteLog::TABLE, as: Int64) == 0
    end

    # The main database's file, as SQLite names it, is not writable by
    # this process. An in-memory database has no file and is writable.
    private def self.unwritable_on_disk?(conn : DB::Connection) : Bool
      file = conn.query_one?("SELECT file FROM pragma_database_list WHERE name = 'main'", as: String)
      return false if file.nil? || file.empty?
      File.exists?(file) && !File::Info.writable?(file)
    end

    # The two cached answers above are taken once, at open, and another
    # process can change the file under them: v1.70.0 migrated burl.burl
    # to v32 while a 1.69.1 burl-mcp had it open, and that server kept
    # writing (BUG MCPFORMATCHECK, plan 284). So `WriteTransaction.open`
    # calls this on every write, after `BEGIN IMMEDIATE` and on the
    # connection holding the lock, where nothing can move the file again
    # before the commit.
    #
    # The common case is two PRAGMAs that read the file header, compared
    # against what open saw. Only when something moved is there more:
    #
    # - `user_version` above `Migrate::CURRENT_VERSION` and different
    #   from open's is a newer burl's migration, and refused. A file that
    #   *arrived* stamped high is not refused here, because the open does
    #   not refuse it either (ADR-0025: the number alone is bookkeeping).
    # - `schema_version` (SQLite's schema cookie, which every DDL moves)
    #   re-asks the open's own question, `#unknown_objects`, on this
    #   connection. The incident was this arm: v32 added six tables.
    #
    # A refusal leaves the remembered pair alone, so every later write
    # refuses too. A change that passes is remembered, so a known
    # migration costs its re-ask once.
    #
    # A tag bump moves neither PRAGMA, so it has its own arm,
    # `#recheck_tags!` (plan 284's backlog).
    def self.recheck!(db : DB::Database, conn : DB::Connection) : Nil
      return unless remembered = @@format[db.object_id]?
      now = format_of(conn)
      unless now == remembered
        user_version, schema_version = now
        if user_version != remembered[0] && user_version > Migrate::CURRENT_VERSION
          @@refused_while_open << db.object_id
          remember_log!(db, conn)
          raise NewerFormatRefused.new(user_version)
        end
        if schema_version != remembered[1]
          unknown = unknown_objects(conn)
          unless unknown.empty?
            @@refused_while_open << db.object_id
            remember_log!(db, conn)
            raise UnknownSchemaRefused.new(unknown)
          end
        end
        @@format[db.object_id] = now
      end
      recheck_tags!(db, conn)
    end

    # **A newer burl's tag bump, caught on the next write here** (plan
    # 284's backlog, lane-mcpwrite's finding). A newer build rehashing the
    # file writes its objects under a tag this one does not know, and
    # moves neither `user_version` nor the schema cookie, so a server that
    # opened the file earlier kept writing old-tag objects beside them.
    # The open's question, `Merkle#live_tree_from_the_future?`, reads
    # every note's object: too much on every write.
    #
    # So this asks it of **only the objects another process wrote since
    # this one last wrote**: `objects` rows past the remembered highest
    # rowid, a range search on the rowid. The mark is taken again just
    # before each of this process's COMMITs, under the write lock
    # (`#mark_written!`, from `WriteTransaction.open`), and kept only once
    # the COMMIT lands, so a write never reads back its own objects --
    # only rows somebody else added. The cost is those rows, not the
    # notebook's size. A newer tag on any of them is refused, and nothing
    # is written; a refusal keeps the old mark, so every later write
    # refuses too, as the format arm does.
    #
    # **Stricter than the open, and ruled so** (burl-coordinator,
    # 2026-11-20, on burl-support2's read). The open asks only of the live
    # tree; this refuses any future-tagged row, a non-live one included.
    # The per-write arm catches a newer writer as it writes, and a newer
    # writer always moves the live tags too. After a restart the open's
    # live-tree question is authoritative: the new process takes its mark
    # at open and never rereads older rows, so a restart can clear a
    # refusal while an orphan future object stays in the store. That is
    # the intended behaviour, not a gap.
    #
    # Known limits, both missed refusals (the old behaviour), never a
    # false refusal: if another process deletes the newest rows and then
    # inserts, SQLite can reuse rowids at or below the mark, and those
    # rows are not read. If the highest rowid went *down*, a `VACUUM`
    # renumbered the table or the newest object was collected, and the
    # mark means nothing; the open's whole question (every note's
    # object) is asked once and the mark taken again. Rare, so left as a
    # full read rather than made clever.
    private def self.recheck_tags!(db : DB::Database, conn : DB::Connection) : Nil
      return unless seen = @@objects_seen[db.object_id]?
      return unless high = objects_high_water(conn)
      return if high == seen
      future =
        if high < seen
          Merkle.new(conn).live_tree_from_the_future?
        else
          tags_since(conn, seen).any? { |tag| Merkle.tag_from_the_future?(tag) }
        end
      if future
        @@refused_while_open << db.object_id
        remember_log!(db, conn)
        raise NewerTagRefused.new
      end
      @@objects_seen[db.object_id] = high
    end

    # After this process's own COMMIT: the mark moves past what it just
    # wrote, so the next write's `#recheck_tags!` reads none of it back.
    # Only for a pool `#remember!` asked; a no-op otherwise.
    def self.mark_written!(db : DB::Database, high : Int64?) : Nil
      return unless high && @@objects_seen.has_key?(db.object_id)
      @@objects_seen[db.object_id] = high
    end

    # The mark itself, for `merkle_tag_recheck_spec.cr` to hold against
    # the table: nil for a pool nobody asked.
    def self.objects_seen_mark(db : DB::Database) : Int64?
      @@objects_seen[db.object_id]?
    end

    # The highest rowid in `objects`, or nil when the file has no
    # `objects` table yet (a file from before the merkle tables).
    def self.objects_high_water(conn : DB::Connection) : Int64?
      present = conn.scalar("SELECT COUNT(*) FROM sqlite_schema WHERE type = 'table' AND name = 'objects'")
      return nil if present.as(Int64).zero?
      conn.scalar("SELECT COALESCE(MAX(rowid), 0) FROM objects").as(Int64)
    end

    # The distinct tags of the objects written since `seen`, read off each
    # body's `kind:tag,` header as `Merkle#live_tree_from_the_future?`
    # reads them. Public for its query plan, which is the cost this check
    # promises (`merkle_tag_recheck_spec.cr`).
    TAGS_SINCE = <<-SQL
      SELECT DISTINCT substr(body, instr(body, ':') + 1,
                             instr(body, ',') - instr(body, ':') - 1)
        FROM objects WHERE rowid > :seen
      SQL

    private def self.tags_since(conn : DB::Connection, seen : Int64) : Array(String)
      tags = [] of String
      conn.query(TAGS_SINCE, seen) { |rs| rs.each { tags << rs.read(String) } }
      tags
    end

    private def self.format_of(conn : DB::Connection) : {Int64, Int64}
      {conn.scalar("PRAGMA user_version").as(Int64),
       conn.scalar("PRAGMA schema_version").as(Int64)}
    end

    # Was this file's live tree written by a newer burl than this one?
    #
    # `false` for a pool nobody asked, which is the same default
    # `#unknown_objects_for` takes and for the same reason: a caller
    # that skipped `#remember!` has a bug, and refusing every write in
    # the process because of it would be a worse one.
    def self.from_the_future?(db : DB::Database) : Bool
      @@from_the_future[db.object_id]? || false
    end

    # Has `#recheck!` refused a write on this pool because another process
    # moved the file past this build while it was open? `#from_the_future?`
    # answers only what the open saw, so a file a newer burl upgraded
    # mid-session still read as writable to burl-ui, which stayed editable
    # while every write was refused (BUG STALEUI, plan 284). Kept for the
    # life of the pool, as the refusal itself is; a reopen asks the open's
    # questions again.
    def self.refused_while_open?(db : DB::Database) : Bool
      @@refused_while_open.includes?(db.object_id)
    end

    # What `#remember!` found, or an empty list if `db` was never asked
    # (which is itself a bug in a caller, not a reason to refuse -- see
    # `Burl::WriteTransaction.open`, which is the one caller that matters
    # and always calls `#remember!` first via `Burl::Database`).
    def self.unknown_objects_for(db : DB::Database) : Array(String)
      @@unknown[db.object_id]? || [] of String
    end

    # Open 360: is this pool open read-only because another process holds
    # the file's write lock? A third answer to *may this build write to
    # this file*, and the only one that changes while the file is open --
    # `Database.open_or_hold` sets it, `Database#upgrade_if_free!` clears
    # it. Here rather than on `Database` for the reason the other two are:
    # `WriteTransaction.open` is handed a pool, not a `Database`.
    #
    # `false` for a pool nobody marked, which is every pool but a held one.
    def self.held_elsewhere?(db : DB::Database) : Bool
      @@held_elsewhere.includes?(db.object_id)
    end

    def self.hold!(db : DB::Database) : Nil
      @@held_elsewhere << db.object_id
    end

    def self.release!(db : DB::Database) : Nil
      @@held_elsewhere.delete(db.object_id)
    end

    # The SQLite message of the first read that failed on this pool, once
    # burl-ui has marked it damaged (`DamagedRefused`), or nil. A fourth
    # answer to *may this build write to this file*, kept here for the
    # held answer's reason, and only ever set: a damaged file stays
    # damaged until it is closed. The first message stays, because each
    # further read that fails says the same thing (REVIEW 2026 item 2).
    def self.damaged(db : DB::Database) : String?
      @@damaged[db.object_id]?
    end

    def self.damage!(db : DB::Database, reason : String) : Nil
      @@damaged[db.object_id] ||= reason
    end

    # Drops the cached answer. `Burl::Database#close` calls this so a
    # long process opening many `.burl` files in turn -- or a spec suite
    # opening thousands -- does not grow this table forever.
    def self.forget(db : DB::Database) : Nil
      @@unknown.delete(db.object_id)
      @@from_the_future.delete(db.object_id)
      @@format.delete(db.object_id)
      @@objects_seen.delete(db.object_id)
      @@held_elsewhere.delete(db.object_id)
      @@refused_while_open.delete(db.object_id)
      @@damaged.delete(db.object_id)
      @@unwritable.delete(db.object_id)
      @@log_writable.delete(db.object_id)
    end

    # The `(type, name)` pairs and per-table column names this build's
    # own `schema.sql` declares, computed once ever (not once per
    # database) by applying it to a throwaway `:memory:` connection --
    # the same `sqlite3_exec` bootstrapping `Burl::Database.apply_schema`
    # uses, for the same reason: `schema.sql`'s triggers hold `;`-
    # separated statements inside their own `BEGIN..END`, which nothing
    # that prepares one statement at a time can apply.
    private def self.reference : {Set({String, String}), Hash(String, Set(String))}
      cached_objects = @@reference_objects
      cached_columns = @@reference_columns
      if cached_objects && cached_columns
        return {cached_objects, cached_columns}
      end

      objects = Set({String, String}).new
      columns = {} of String => Set(String)
      db = DB.open("sqlite3::memory:")
      begin
        db.using_connection do |conn|
          handle = conn.as(SQLite3::Connection).to_unsafe
          err = Pointer(UInt8).null
          code = LibSQLite3.exec(handle, Database::STORED_SCHEMA_SQL, nil, nil, pointerof(err))
          raise SQLite3::Exception.new(handle) unless code.zero?
          objects = objects_of(conn)
          columns = columns_of(conn, objects)
        end
      ensure
        db.close
      end
      @@reference_objects = objects
      @@reference_columns = columns
      {objects, columns}
    end

    # The references `db`'s tables fail to declare that this build's own
    # `schema.sql` declares, as `table: from -> parent(to)`, sorted (plan
    # 280 backlog, burl-support2: "a source's declared foreign keys are
    # not checked"). A drain's `PRAGMA foreign_key_check` sees only the
    # keys a table declares, and `unknown_objects_for` reports only what
    # is extra, so a source with a REFERENCES clause dropped passes both
    # while holding rows whose parent exists nowhere.
    #
    # Read after the source has been migrated (`Database.open`), so the
    # set to compare against is today's. Measured 2026-11-20: v0 and v6
    # fixtures migrated to today, and a real v34 notebook that grew
    # through every migration, declare exactly the keys a fresh file does
    # (13 of 41 tables, 0 tables differ), so an honest older copy is not
    # refused. A key `db` declares beyond these is not this check's.
    def self.missing_foreign_keys(db : DB::Database | DB::Connection) : Array(String)
      expected = reference_foreign_keys
      missing = [] of String
      expected.each do |table, keys|
        held = foreign_keys_of(db, table)
        (keys - held).each { |key| missing << "#{table}: #{key}" }
      end
      missing.sort
    end

    # This build's `schema.sql` references, per table, computed once ever
    # on a throwaway connection as `reference` does.
    private def self.reference_foreign_keys : Hash(String, Set(String))
      if cached = @@reference_foreign_keys
        return cached
      end
      result = {} of String => Set(String)
      db = DB.open("sqlite3::memory:")
      begin
        db.using_connection do |conn|
          handle = conn.as(SQLite3::Connection).to_unsafe
          err = Pointer(UInt8).null
          code = LibSQLite3.exec(handle, Database::STORED_SCHEMA_SQL, nil, nil, pointerof(err))
          raise SQLite3::Exception.new(handle) unless code.zero?
          objects_of(conn).each do |(type, name)|
            next unless type == "table"
            keys = foreign_keys_of(conn, name)
            result[name] = keys unless keys.empty?
          end
        end
      ensure
        db.close
      end
      @@reference_foreign_keys = result
    end

    # `table`'s declared references, one string per key: its columns, the
    # parent table and the parent's columns (`a,b -> parent(x,y)`), the
    # columns of a multi-column key in order. An absent table declares
    # none.
    private def self.foreign_keys_of(db : DB::Database | DB::Connection, table : String) : Set(String)
      parts = {} of Int64 => Array({Int64, String, String, String})
      db.query("SELECT id, seq, \"table\", \"from\", coalesce(\"to\", '') FROM pragma_foreign_key_list(:t)", table) do |rs|
        rs.each do
          id, seq, parent, from, to = rs.read(Int64), rs.read(Int64), rs.read(String), rs.read(String), rs.read(String)
          (parts[id] ||= [] of {Int64, String, String, String}) << {seq, parent, from, to}
        end
      end
      parts.values.map do |cols|
        cols = cols.sort_by(&.[0])
        "#{cols.map(&.[2]).join(",")} -> #{cols[0][1]}(#{cols.map(&.[3]).join(",")})"
      end.to_set
    end

    # What `conn` holds that this build's `schema.sql` does not declare, asked
    # of the connection itself, for a file that is not open as a notebook.
    def self.undeclared(conn : DB::Connection) : Array(String)
      unknown_objects(conn)
    end

    # Whether this build's own `schema.sql` declares an object of this
    # type and name, compared exactly as `#unknown_objects` compares.
    # `Import.source_checks!` asks it of a copy's views and triggers
    # before the copy is opened (plan 1967, REVIEW 1990 D3).
    def self.declares?(type : String, name : String) : Bool
      reference[0].includes?({type, name})
    end

    # Whether `sql` is the text this build's `schema.sql` declares for the
    # trigger or table `name`, `--` comments and the run of white space
    # aside: SQLite keeps the text as written, so a file made before the
    # comments were stripped carries them, and a column added by a
    # migration sits on another line.
    def self.declares_as?(type : String, name : String, sql : String) : Bool
      plain(sql) == reference_texts[{type, name}]?
    end

    # Whether `names` holds every trigger `schema.sql` declares.
    def self.all_triggers?(names : Set(String)) : Bool
      reference_texts.each_key.all? { |(type, name)| type != "trigger" || names.includes?(name) }
    end

    # `sql` without its `--` comments, each run of white space one space.
    # What stands in quotes or in a block comment is kept as written: SQLite
    # reads no comment inside a string, so neither may this.
    def self.plain(sql : String) : String
      out = String::Builder.new
      reader = Char::Reader.new(sql)
      closing = nil.as(Char?)
      block = false
      space = false
      while reader.has_next?
        char = reader.current_char
        following = reader.peek_next_char
        reader.next_char
        if end_quote = closing
          out << char
          closing = nil if char == end_quote
        elsif block
          out << char
          if char == '*' && following == '/'
            out << reader.current_char
            reader.next_char
            block = false
          end
        elsif char == '-' && following == '-'
          while reader.has_next? && reader.current_char != '\n'
            reader.next_char
          end
          space = true
        elsif SQL_SPACE.includes?(char)
          space = true
        else
          out << ' ' if space && !out.empty?
          space = false
          out << char
          case char
          when '\'', '"', '`' then closing = char
          when '['            then closing = ']'
          when '/'            then block = following == '*'
          end
          if block
            out << reader.current_char
            reader.next_char
          end
        end
      end
      out.to_s
    end

    # What SQLite takes for white space.
    SQL_SPACE = {' ', '\t', '\n', '\f', '\r'}

    # Each table of `conn` that is not an ordinary one, by name.
    def self.special_tables(conn : DB::Connection) : Set({String, String})
      conn.query_all("SELECT name, type FROM pragma_table_list WHERE schema = 'main' AND type IN ('virtual', 'shadow')",
        as: {String, String}).to_set
    end

    # Whether every virtual and shadow table of `conn` is one `schema.sql`
    # makes so.
    def self.declared_kinds?(conn : DB::Connection) : Bool
      special_tables(conn).subset_of?(reference_special)
    end

    private def self.reference_special : Set({String, String})
      reference_texts
      @@reference_special.not_nil!
    end

    private def self.reference_texts : Hash({String, String}, String)
      if cached = @@reference_texts
        return cached
      end
      result = {} of {String, String} => String
      db = DB.open("sqlite3::memory:")
      begin
        db.using_connection do |conn|
          handle = conn.as(SQLite3::Connection).to_unsafe
          err = Pointer(UInt8).null
          code = LibSQLite3.exec(handle, Database::STORED_SCHEMA_SQL, nil, nil, pointerof(err))
          raise SQLite3::Exception.new(handle) unless code.zero?
          conn.query_all("SELECT type, name, sql FROM sqlite_schema WHERE type IN ('table', 'trigger') AND sql IS NOT NULL",
            as: {String, String, String}).each { |type, name, sql| result[{type, name}] = plain(sql) }
          @@reference_special = special_tables(conn)
        end
      ensure
        db.close
      end
      @@reference_texts = result
    end

    # `(type, name)` for every schema object `conn` holds, excluding
    # SQLite's own `sqlite_`-prefixed bookkeeping (autoindexes and
    # `sqlite_sequence`) -- see this module's header for why those are
    # not independent facts about a schema.
    private def self.objects_of(conn : DB::Connection) : Set({String, String})
      result = Set({String, String}).new
      conn.query("SELECT type, name FROM sqlite_schema " \
                 "WHERE name NOT LIKE 'sqlite\\_%' ESCAPE '\\'") do |rs|
        rs.each { result << {rs.read(String), rs.read(String)} }
      end
      result
    end

    # Column names per table, for every `table` object in `objects`.
    private def self.columns_of(conn : DB::Connection,
                                objects : Set({String, String})) : Hash(String, Set(String))
      result = {} of String => Set(String)
      objects.each do |(type, name)|
        next unless type == "table"
        cols = Set(String).new
        conn.query("SELECT name FROM pragma_table_info(:name)", name) do |rs|
          rs.each { cols << rs.read(String) }
        end
        result[name] = cols
      end
      result
    end

    # The actual comparison: every live object or column this build's
    # `schema.sql` does not declare, described for a person to read.
    # Empty is the answer for a file that is missing things (`Burl::
    # Migrate`'s job, not this module's) as much as for one that matches
    # exactly -- see the header's "asymmetry" section.
    private def self.unknown_objects(conn : DB::Connection) : Array(String)
      ref_objects, ref_columns = reference
      live_objects = objects_of(conn)
      live_columns = columns_of(conn, live_objects)

      found = [] of String
      (live_objects - ref_objects).each do |(type, name)|
        found << "#{type} #{name}"
      end
      live_columns.each do |table, cols|
        next unless ref_objects.includes?({"table", table}) # else already reported above
        known = ref_columns[table]? || Set(String).new
        (cols - known).each { |col| found << "column #{table}.#{col}" }
      end
      found.sort!
    end
  end
end
