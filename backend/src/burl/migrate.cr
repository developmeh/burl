require "db"
require "./sort_key"
require "./device_id"
require "./wiki_links"
require "./rich_spans"
require "./blocks"
require "./merkle"
require "./notes"

module Burl
  # Forward-only schema migration, keyed on `PRAGMA user_version` and run
  # from `Database.open`.
  #
  # burl is going to a new major version and backwards compatibility with
  # 0.x *behaviour* is explicitly not required — but a `.burl` on somebody's
  # disk holds their notes, and the file is the whole product (ADR-0010:
  # one portable file you can mail to somebody). So the schema changes and
  # the data comes with it.
  #
  # ## Where the version lives
  #
  # In the database header, written by the last line of schema.sql. A
  # database created from that file is stamped current and never migrated;
  # a `.burl` written before the version existed reads 0, which is
  # SQLite's default and therefore also what every pre-existing file
  # already says without anybody having planned for it.
  #
  # The version is read **inside** the write transaction, not before it.
  # burl and `burl-mcp` can open the same file at the same moment
  # (ADR-0015), and two processes that both read "0" outside a transaction
  # would both try to rebuild the same table — the second one dropping the
  # table the first had just finished writing. `BEGIN IMMEDIATE` takes the
  # write lock first, so the loser of that race reads 1 and does nothing.
  module Migrate
    class Error < Exception
    end

    # The version schema.sql stamps. Bump both together, and add a step
    # below in the same commit.
    #
    # **It jumps 6 -> 9, and the gap is deliberate** (ticket #160). 7 and
    # 8 are already stamped into `.burl` files somebody is using -- 7 by
    # the shader lineage's step, 8 by history-153's `merkle_roots.kind`
    # step -- and neither branch being pushed makes any difference,
    # because the numbers are in the files rather than in a branch.
    # Taking either here would mean two different schemas that
    # `PRAGMA user_version` cannot tell apart, and a file already reading
    # 7 or 8 would skip a `version < 7` step in silence.
    #
    # Which is why step 9 below is guarded on a *probe* and not on this
    # number at all. See its comment -- and #162, which is about the
    # steps that still are.
    CURRENT_VERSION = 9

    V1_INSERT = <<-SQL
      INSERT INTO notes_new
          (id, parent_id, sort_key, title, body, icon, created_at, updated_at,
           format, rich_spans, stable_id)
      VALUES (:id, :parent_id, :sort_key, :title, :body, :icon, :created_at,
              :updated_at, :format, :rich_spans, :stable_id)
      SQL

    # Brings `db` up to `CURRENT_VERSION`, returning true if anything was
    # actually rewritten — `Database.open` uses that to decide whether the
    # ZIP lean tail needs rebuilding, since a migration is a write and
    # ADR-0011's iron rule is that any write that grows the database
    # clobbers the tail.
    def self.run(db : DB::Database, device : String = DeviceId.current) : Bool
      migrated = false
      db.using_connection do |conn|
        # `PRAGMA foreign_keys` is a no-op inside a transaction, so this
        # has to happen before `BEGIN` — and it has to happen at all,
        # because step 6 below drops `notes`, which is the target of
        # `ON DELETE CASCADE` from `links`, `sqlar`, `note_files` and
        # `shortcuts`. With foreign keys on, that one statement would take
        # every link and every attachment in the file with it. That is not
        # a hypothetical: flipping this one word to ON fails five of
        # `migrate_spec.cr`'s eight examples, which is how it was checked
        # rather than assumed.
        conn.exec "PRAGMA foreign_keys = OFF"
        begin
          conn.exec "BEGIN IMMEDIATE"
          begin
            version = conn.scalar("PRAGMA user_version").as(Int64)
            if version < 1 && !stable_id_column?(conn)
              to_v1(conn, device)
              migrated = true
            end
            # After v1, not instead of it: v2 writes `stable_id`s into
            # body text, so it needs the column v1 adds. A 0.x file gets
            # every step in one pass, in this order.
            migrated = true if version < 2 && to_v2(conn)
            # v3 before v4, and this order is load-bearing rather than
            # incidental: v2 rewrites body text and v3 hashes body text.
            # Building the tree first would record hashes for bodies that
            # are about to change, leaving every note's hash wrong on a
            # file that has never synced -- and wrong *silently*, since
            # nothing compares a hash until a second device exists.
            if version < 3 && !table?(conn, "objects")
              to_v3(conn)
              migrated = true
            end
            # v4 is a bare `CREATE INDEX`, so unlike the three above it
            # has nothing to report: it rewrites no row and cannot change
            # a byte anybody could read back. `migrated` is only used to
            # decide whether ADR-0011's lean ZIP tail has to be rebuilt,
            # and an index does grow the file -- so it is deliberately
            # *not* left out of that flag.
            if version < 4 && to_v4(conn)
              migrated = true
            end
            # v5 after v2, for the same reason v3 is: it hashes
            # body text, and v2 rewrites it. It also *re-*hashes what v3
            # hashed, because the serialisation moved to `burl-note-v2` --
            # so on a 0.x file v3 builds a v1 tree that v5 immediately
            # replaces. Left that way rather than made conditional: each
            # step has to keep producing its own version, and a v3 that
            # skipped its rebuild "because v5 is coming" would be wrong
            # for the file that is already at 3.
            if version < 5 && to_v5(conn, device)
              migrated = true
            end
            # v6 is a bare `CREATE INDEX`, so v4's note above applies to it
            # unchanged -- including the part that matters: an index still
            # sets `migrated`, because it grows the file and ADR-0011's
            # lean tail has to be rebuilt even though no row moved.
            if version < 6 && to_v6(conn)
              migrated = true
            end
            # v9 (ticket #160), and **the probe is the whole guard here
            # -- there is deliberately no `version < 9` beside it.**
            #
            # That is a difference from the two steps above and from what
            # #160 was specified as, and it is worth being explicit about
            # because the difference is the entire point of the step.
            # The shape those two use --
            #
            #     if version < 3 && !table?(conn, "objects")
            #     if version < 8 && !column?(conn, "merkle_roots", "kind")
            #
            # -- reads as "probe-guarded", but the `&&` means the *number*
            # still decides. The probe only narrows: it stops a step
            # running on a file whose schema already has the thing under
            # a version that says otherwise, which is what a
            # `Burl::SqlExport` restore produces (current schema, no
            # `user_version`, because a `sqlite_schema` dump carries no
            # header pragma). It does nothing at all for the opposite
            # disagreement.
            #
            # And the opposite disagreement is this ticket's whole
            # subject. Two unpushed lineages have allocated numbers off
            # master's line and stamped them into `.burl` files in daily
            # use -- 7 by the shader branch, 8 by history-153. Taking 9
            # happens to clear both, since 7 and 8 are still below it. It
            # does not clear the *next* one: a branch cut from here reads
            # `CURRENT_VERSION = 9` and takes 10, and a file it stamps
            # would arrive at this line with `version < 9` false and no
            # `extension` column, and be skipped in silence. Nothing
            # errors; the column simply never appears, on somebody's
            # notes.
            #
            # Asking the schema and only the schema costs one
            # `pragma_table_info` per open and removes the ordering
            # question entirely: the step runs when `notes` lacks
            # `extension`, whatever number the file carries, and does
            # nothing when it does not. `migrate_spec.cr` asserts both
            # directions, at 8 and at 12.
            #
            # Generalising this to *every* step is ticket #162 and is
            # deliberately not done here -- widening one guard is a change
            # that can be reasoned about; doing it to six steps at once,
            # on a migration that rewrites somebody's notes, is not.
            if !column?(conn, "notes", "extension")
              to_v9(conn)
              migrated = true
            end
            conn.exec "PRAGMA user_version = #{CURRENT_VERSION}" if version < CURRENT_VERSION
            # Step 10 of SQLite's procedure, and it earns its place here
            # rather than being ceremony: foreign keys were off for the
            # whole rebuild, so nothing checked them, and this is the only
            # thing standing between a botched copy and a file whose links
            # point at rows that are not there.
            check_foreign_keys(conn)
            conn.exec "COMMIT"
          rescue ex
            begin
              conn.exec "ROLLBACK"
            rescue
              # A failure that already aborted the transaction leaves
              # nothing to roll back; the original exception is the
              # interesting one and must not be replaced by this.
            end
            raise ex
          end
        ensure
          conn.exec "PRAGMA foreign_keys = ON"
        end
      end
      migrated
    end

    # A database restored from `Burl::SqlExport`'s output has the current
    # *schema* but no `user_version`: the export dumps `sqlite_schema`,
    # which does not carry a header pragma. Without this check the
    # migration below would happily try to add a `stable_id` column to a
    # table that already has one, and the failure would land on a file
    # somebody had just recovered.
    private def self.stable_id_column?(conn : DB::Connection) : Bool
      conn.scalar("SELECT COUNT(*) FROM pragma_table_info('notes') WHERE name = 'stable_id'")
        .as(Int64) > 0
    end

    # Same guard as `stable_id_column?` above, for a step that adds whole
    # tables rather than a column: a database recovered from
    # `Burl::SqlExport` carries the current schema with no `user_version`
    # behind it, and `CREATE TABLE objects` against a file that already
    # has one would fail on somebody's freshly recovered notes.
    private def self.table?(conn : DB::Connection, name : String) : Bool
      conn.scalar("SELECT COUNT(*) FROM sqlite_schema WHERE type = 'table' AND name = :name", name)
        .as(Int64) > 0
    end

    # `#stable_id_column?` generalised to any table and column, for step
    # 9's guard (ticket #160).
    #
    # A second function rather than a rewrite of `#stable_id_column?`
    # into a call to this one: that method is *v1's* guard, it has to
    # keep answering the question v1 asks even after this file moves on,
    # and routing a historical artifact through a helper written for a
    # later step is the coupling every other step in here avoids by
    # spelling its own DDL out.
    private def self.column?(conn : DB::Connection, table : String, name : String) : Bool
      conn.scalar(
        "SELECT COUNT(*) FROM pragma_table_info(:table) WHERE name = :name", table, name)
        .as(Int64) > 0
    end

    private def self.check_foreign_keys(conn : DB::Connection) : Nil
      violations = [] of String
      conn.query("PRAGMA foreign_key_check") do |rs|
        rs.each { violations << "#{rs.read} row #{rs.read} -> #{rs.read} (fk #{rs.read})" }
      end
      return if violations.empty?
      raise Error.new("migration left dangling references: #{violations.join("; ")}")
    end

    # 0 -> 1: `sort_key` REAL becomes a `Burl::SortKey` fractional index,
    # and every note gains a `stable_id` (tickets #44 and #48).
    #
    # Both are one table rebuild rather than two, because `sort_key`
    # changing type inside a `STRICT` table cannot be an `ALTER`. This is
    # SQLite's documented 12-step ALTER TABLE procedure
    # (sqlite.org/lang_altertable.html), and the two hazards specific to
    # *this* schema are called out where they bite:
    #
    #   - `notes` is the target of four `ON DELETE CASCADE` foreign keys,
    #     so step 6's `DROP TABLE` has to happen with `foreign_keys` off
    #     (handled by the caller, which is where a pragma outside a
    #     transaction has to live).
    #   - `notes_fts` is external-content FTS5 with three sync triggers,
    #     all of them `ON notes`. That means they are dropped along with
    #     the table in step 6 and recreated in step 8, and — usefully —
    #     that they do **not** fire during step 5, so `created_at` and
    #     `updated_at` are copied across untouched rather than being
    #     rewritten by `notes_set_updated_at`.
    private def self.to_v1(conn : DB::Connection, device : String) : Nil
      rows = read_v0_notes(conn)
      keys = fractional_keys(rows, device)

      # Step 4: the new table. Written out literally rather than sliced
      # out of `Database::SCHEMA_SQL`, because a migration is a historical
      # artifact: it has to keep producing *version 1* even after
      # schema.sql has moved on to version 2. `migrate_spec.cr` compares a
      # migrated database's `sqlite_schema` against a freshly created
      # one's, so the two agreeing is checked rather than trusted.
      #
      # The `CHECK (format IN (...))` below is a SNAPSHOT, NOT A
      # DUPLICATE (ticket #170), and this is the one place in the tree
      # where that distinction has teeth. `Burl::Note::FORMATS` is the
      # current set and every live site derives from it; this line
      # deliberately does not, and its four values are correct precisely
      # because they are *stale*. Widening it to include `'code'` — the
      # tidy-looking edit — would change what a v0 file migrates into:
      # step 5 below copies rows into this table, so v1 would silently
      # start meaning "v1 with #160's format", the v9 step would find
      # nothing left to do, and `migrate_spec.cr`'s schema comparison
      # would start passing for a version that never shipped. A missing
      # value here is history; a value added here is a lie about it.
      conn.exec <<-SQL
        CREATE TABLE notes_new (
            id            INTEGER PRIMARY KEY,
            parent_id     INTEGER REFERENCES notes(id) ON DELETE CASCADE,
            sort_key      TEXT NOT NULL,
            title         TEXT NOT NULL,
            body          TEXT NOT NULL DEFAULT '',
            icon          TEXT,
            created_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            updated_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            format        TEXT NOT NULL DEFAULT 'markdown'
                          CHECK (format IN ('plain', 'markdown', 'todotxt', 'richtext')),
            rich_spans    TEXT,
            stable_id     TEXT NOT NULL UNIQUE
        ) STRICT
        SQL

      # Step 5: the content, with the two new values computed per row.
      # Ids are preserved exactly — `sqlar.name` is `notes/<id>/<filename>`
      # under a CHECK constraint, so a renumber here would invalidate
      # every attachment in the file.
      rows.each do |row|
        conn.exec(V1_INSERT,
          row.id, row.parent_id, keys[row.id], row.title, row.body, row.icon,
          row.created_at, row.updated_at, row.format, row.rich_spans,
          Notes.new_stable_id)
      end

      # Steps 6 and 7. `legacy_alter_table` is what the documented
      # procedure asks for around the rename, and the reason is that
      # modern SQLite's `ALTER TABLE ... RENAME` re-parses the whole
      # schema so it can rewrite references to the renamed table — at this
      # instant that schema is full of references to a `notes` which no
      # longer exists (four `REFERENCES notes(id)` clauses and
      # `notes_fts`'s `content='notes'`). Legacy mode makes the rename
      # what it says it is, a change of name and nothing else.
      #
      # Measured rather than assumed, and the honest answer is narrower
      # than the rule: SQLite 3.53 completes this rename with legacy mode
      # *off* too, and `migrate_spec.cr` passes either way. It stays on
      # because the tolerance is not promised, and because the first
      # trigger or view that names `notes` from outside the table — which
      # ADR-0016 part 3's `blocks` table would add — is where a re-parsing
      # rename stops being harmless.
      conn.exec "DROP TABLE notes"
      conn.exec "PRAGMA legacy_alter_table = ON"
      begin
        conn.exec "ALTER TABLE notes_new RENAME TO notes"
      ensure
        conn.exec "PRAGMA legacy_alter_table = OFF"
      end

      # Step 8: the index and the four triggers that went with the table.
      conn.exec "CREATE INDEX notes_parent_id_idx ON notes (parent_id)"
      conn.exec <<-SQL
        CREATE TRIGGER notes_set_updated_at
            AFTER UPDATE OF parent_id, sort_key, title, body, icon, format, rich_spans ON notes
            FOR EACH ROW
            BEGIN
                UPDATE notes SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
                WHERE id = NEW.id;
            END
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER notes_fts_ai AFTER INSERT ON notes BEGIN
            INSERT INTO notes_fts(rowid, title, body) VALUES (new.id, new.title, new.body);
        END
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER notes_fts_ad AFTER DELETE ON notes BEGIN
            INSERT INTO notes_fts(notes_fts, rowid, title, body)
            VALUES ('delete', old.id, old.title, old.body);
        END
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER notes_fts_au AFTER UPDATE ON notes BEGIN
            INSERT INTO notes_fts(notes_fts, rowid, title, body)
            VALUES ('delete', old.id, old.title, old.body);
            INSERT INTO notes_fts(rowid, title, body) VALUES (new.id, new.title, new.body);
        END
        SQL

      # The index is rebuilt explicitly rather than left alone. Rowids and
      # text both survived the copy, so in principle the existing index
      # still describes the new table exactly — but "in principle" is a
      # bad basis for a search index nobody will look at until it is
      # wrong, and `notes_fts` spent this whole procedure pointed at a
      # table that was dropped and recreated underneath it. One rebuild
      # costs a scan of a few hundred rows.
      conn.exec "INSERT INTO notes_fts(notes_fts) VALUES('rebuild')"
    end

    # 1 -> 2: every `[[Title]]` that resolves gains its target's stable
    # id, becoming `[[Title::<32 hex>]]` (ticket #43).
    #
    # This is the last time title resolution is the *binding* mechanism.
    # From here on a link carries the answer, and `Notes#resolve_title`'s
    # "lowest rowid wins among duplicate titles" is a choice made once
    # and written down rather than re-guessed on every save -- so this
    # pass is where that choice gets made for everything already on
    # disk. Links that resolve to nothing are left exactly as they are:
    # a dangling link is still a dangling link, and inventing an id for
    # one would be inventing a target.
    #
    # No table rebuild, no schema change: bodies and `rich_spans` only.
    # Three things follow from that and are handled where they bite.
    #
    #   - `notes_set_updated_at` is live here (it was not during v1's
    #     rebuild, which dropped it with the table), so every rewritten
    #     row would come back reporting itself as modified today. It is
    #     put back explicitly, by an UPDATE of a column the trigger does
    #     not watch -- the same thing `Notes#bind_link_ids!` does, and
    #     for the same reason.
    #   - `links` needs no re-sync. A bound id resolves to the note its
    #     title resolved to a moment ago, by construction, so every edge
    #     in the table is still exactly right.
    #   - `notes_fts` reindexes itself through `notes_fts_au` on each
    #     UPDATE, which is how the embedded ids become searchable
    #     tokens. Cosmetic and accepted (ADR-0016 part 2): the index is
    #     external-content over the raw `body`, and the alternative is
    #     teaching FTS about a grammar it has never heard of.
    private def self.to_v2(conn : DB::Connection) : Bool
      rows = [] of {Int64, String, String?, String}
      # Buffered before anything is written, for the reason
      # `read_v0_notes` gives: one connection, one transaction, and a
      # cursor left open across writes is the sort of thing that works
      # until it does not.
      conn.query("SELECT id, body, rich_spans, updated_at FROM notes ORDER BY id") do |rs|
        rs.each { rows << {rs.read(Int64), rs.read(String), rs.read(String?), rs.read(String)} }
      end

      # Resolution memoised per distinct target text, and done in SQL
      # rather than by folding titles in Crystal: `Notes#resolve_title`
      # is `= :title COLLATE NOCASE ORDER BY id LIMIT 1`, and SQLite's
      # NOCASE folds ASCII only. A Crystal `#downcase` would agree with
      # it on every title anybody has, and disagree on the ones with
      # accents -- which is the wrong place to be approximately right,
      # because the answer is about to be written into prose.
      resolved = {} of String => String?
      updates = [] of {Int64, String, String?, String}
      rows.each do |(id, body, spans, updated_at)|
        bound, insertions = WikiLinks.bind(body) do |ref|
          resolved.fetch(ref.target) do
            resolved[ref.target] = conn.query_one?(<<-SQL, ref.target, as: String)
              SELECT stable_id FROM notes WHERE title = :title COLLATE NOCASE ORDER BY id LIMIT 1
              SQL
          end
        end
        next if insertions.empty?
        updates << {id, bound, RichSpans.shift(spans, insertions), updated_at}
      end
      return false if updates.empty?

      updates.each do |(id, body, spans, updated_at)|
        conn.exec "UPDATE notes SET body = :body, rich_spans = :spans WHERE id = :id",
          body, spans, id
        conn.exec "UPDATE notes SET updated_at = :updated_at WHERE id = :id", updated_at, id
      end
      true
    end

    # 2 -> 3: the content-addressed object store and the Merkle tree over
    # the note tree (ticket #45).
    #
    # Numbered 3 rather than 2 because #43's link binding landed in the
    # same batch and took 2. The order is load-bearing and `#run` says
    # why: binding rewrites body text, and this hashes body text.
    #
    # Four new tables and nothing else — `notes` is untouched, so this is
    # not the 12-step procedure `to_v1` is and needs none of its hazards.
    # The DDL is written out literally rather than sliced out of
    # `Database::SCHEMA_SQL` for the reason step 4 above gives: a
    # migration is a historical artifact and has to keep producing
    # *this* version after schema.sql has moved on. `migrate_spec.cr`
    # compares a migrated database's `sqlite_schema` against a freshly
    # created one's, so the two agreeing is checked rather than trusted.
    #
    # The tree is then built from the rows that are already there, which
    # is what makes an existing `.burl` a first-class peer immediately
    # rather than one whose first sync looks like a wholesale rewrite.
    # Every hash is derived from content, so this produces the same
    # answer on every device that migrates the same notes — no part of it
    # depends on when it ran or which machine ran it.
    private def self.to_v3(conn : DB::Connection) : Nil
      conn.exec <<-SQL
        CREATE TABLE objects (
            hash TEXT PRIMARY KEY,
            kind TEXT NOT NULL CHECK (kind IN ('note', 'root')),
            size INTEGER NOT NULL,
            body TEXT NOT NULL
        ) STRICT
        SQL
      conn.exec "CREATE INDEX objects_size_idx ON objects (size)"
      conn.exec <<-SQL
        CREATE TABLE object_edges (
            parent_hash TEXT NOT NULL REFERENCES objects(hash) ON DELETE CASCADE,
            seq         INTEGER NOT NULL,
            child_hash  TEXT NOT NULL,
            PRIMARY KEY (parent_hash, seq)
        ) STRICT
        SQL
      conn.exec <<-SQL
        CREATE TABLE note_hashes (
            note_id INTEGER PRIMARY KEY REFERENCES notes(id) ON DELETE CASCADE,
            hash    TEXT NOT NULL REFERENCES objects(hash)
        ) STRICT
        SQL
      conn.exec <<-SQL
        CREATE TABLE merkle_roots (
            name       TEXT PRIMARY KEY,
            hash       TEXT NOT NULL REFERENCES objects(hash),
            created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
        ) STRICT
        SQL

      # The tree itself is **not** built here, and that moved with ticket
      # #40 rather than being an omission.
      #
      # A migration step is a historical artifact and has to keep
      # producing *its own* version -- but `Merkle` is not, and there is
      # only ever one of it in the binary. This step used to build a
      # `burl-note-v1` tree by calling whatever `Merkle` happened to be,
      # which was true exactly as long as `Merkle` stayed at v1. It is at
      # v2 now, and a v2 tree needs the `blocks` table v5 creates and the
      # widened `objects.kind` CHECK v5 installs, neither of which exists
      # at this point in the sequence.
      #
      # So the rule is: **the tree is built once, by the last step that
      # changes the serialisation** -- `to_v5` below. The end state is
      # identical (a 0.x file arrives with a complete tree in the current
      # format, which is what `migrate_spec.cr` asserts); what changed is
      # that it is no longer built twice, the first time in a format the
      # code can no longer produce.
    end

    # 3 -> 4: an index on `title COLLATE NOCASE` (ticket #41).
    #
    # `Notes#resolve_title` is `WHERE title = :title COLLATE NOCASE ORDER
    # BY id LIMIT 1`, and until this step schema.sql declared exactly one
    # index on `notes` (`parent_id`) -- so every title lookup was a scan
    # of the whole table. That was affordable while the only caller was
    # `#bind_link_ids!` on save; ticket #41's `[[` dropdown asks the same
    # question once per query, while somebody is typing.
    #
    # **The collation has to be on the index, not only on the query.**
    # SQLite will only use an index whose collating sequence matches the
    # comparison's, so an index on plain `title` is invisible to a
    # `= ... COLLATE NOCASE` lookup and the planner keeps scanning.
    # Confirmed with EXPLAIN QUERY PLAN, which reports `SCAN notes`
    # before this and `SEARCH notes USING INDEX notes_title_nocase_idx
    # (title=?)` after it.
    #
    # Guarded by a lookup rather than by `IF NOT EXISTS`, for a reason
    # that is not style: `sqlite_schema.sql` stores the statement's
    # *original text*, so an `IF NOT EXISTS` here would leave a migrated
    # file's schema textually different from a fresh one's -- and
    # `migrate_spec.cr` compares exactly that, which is what makes
    # "migrated forward" and "created current" the same database rather
    # than two that merely behave alike. The guard is needed at all for
    # the case `#stable_id_column?` exists for one step up: a database
    # restored from `Burl::SqlExport` has the current schema but no
    # `user_version`, because the export dumps `sqlite_schema` and that
    # carries no header pragma.
    private def self.to_v4(conn : DB::Connection) : Bool
      return false if index?(conn, "notes_title_nocase_idx")
      conn.exec "CREATE INDEX notes_title_nocase_idx ON notes (title COLLATE NOCASE)"
      true
    end

    # 4 -> 5: a note's content becomes rows in `blocks`, `notes.body`
    # becomes a trigger-maintained concatenation of them, and the Merkle
    # serialisation moves to `burl-note-v2` (ADR-0016 part 3, ticket #40).
    #
    # Four things in an order that is entirely load-bearing:
    #
    #   1. **The tables, then the rows, then the triggers.** Seeding
    #      before the triggers exist is not a micro-optimisation. It means
    #      the migration writes no `notes.body` at all -- the blocks are
    #      derived *from* the bodies, so materialising would rewrite each
    #      one to the bytes it already holds -- and therefore that
    #      `notes_set_updated_at` never fires, so nobody's file comes back
    #      claiming every note was modified the day they upgraded. It is
    #      also what keeps this affordable: materialising per row while
    #      inserting a thousand of them costs 716 ms for one note.
    #   2. **`objects.kind` gains `'block'`** before anything hashes,
    #      because a v2 note object names block objects and the v3 CHECK
    #      would reject them. A column type is not changing, but a CHECK
    #      constraint cannot be altered either, so this is the same table
    #      rebuild `to_v1` is -- in miniature, since `objects` is the
    #      target of no cascade and holds no rowid anybody references.
    #   3. **The tree is rebuilt**, in the new serialisation. Every
    #      `burl-note-v1` object stays in the store, now unreachable, and
    #      `Merkle#gc!` frees it on the next compaction without ever
    #      having been able to parse one -- which is precisely the
    #      property `object_edges` was introduced to have, arriving at
    #      the first serialisation bump exactly as its comment predicted.
    #
    # A file whose notes are large pays for this once. On the shape of
    # database this is aimed at -- a few hundred notes of a few dozen
    # lines -- it is a few thousand inserts inside the migration's own
    # transaction.
    # Each of the three is separately guarded by a structural check rather
    # than the whole step being guarded by one, and that is not
    # belt-and-braces. The three arrive independently: a file restored
    # from `Burl::SqlExport` has all of them and no `user_version`, and a
    # file whose object store was dropped and rebuilt (which is exactly
    # what `merkle_spec.cr`'s migration example does, and what a repair
    # would do) has the `blocks` table but a version-3 `objects`. One
    # guard over all three would read the first answer and skip the other
    # two, leaving a database with no tree at all and nothing saying so.
    private def self.to_v5(conn : DB::Connection, device : String) : Bool
      unless table?(conn, "blocks")
        create_blocks(conn, device)
      end
      widen_object_kinds(conn) unless objects_allow_block?(conn)
      # Unguarded, and last. It is idempotent -- hashing is a pure
      # function of the rows -- so the cost of running it on a file that
      # did not need it is one rehash, against a file left with a v1 tree
      # and nothing to notice it if this were skipped.
      #
      # On `conn`, not on a `DB::Database`: this is inside the migration's
      # own `BEGIN IMMEDIATE`, and a pooled checkout would be a second
      # connection outside that transaction.
      Merkle.new(conn).rebuild!
      true
    end

    # 5 -> 6: a covering index for `Attachments#list`'s tier-1 arm
    # (ticket #65).
    #
    # Bare DDL like `to_v4`, and additive: no row is read, no row is
    # rewritten, and a file that already has the index is left alone. What
    # it buys is not a faster lookup -- `sqlar_note_id_idx` already answers
    # `WHERE note_id = ?` -- but a row that never has to be fetched.
    #
    # `sqlar.created_at` is declared after `data BLOB`, and SQLite reaches
    # a column behind an oversized value by walking the blob's whole
    # overflow-page chain. Listing one 60 MB attachment cost 44 ms, 264% of
    # a 60 fps frame, against 5.87 us for a note with none; `schema.sql`
    # beside the index carries the full reading. Covering the arm removes
    # the fetch, and with it the walk.
    #
    # Every existing `.burl` pays one whole-file save for this, because
    # `Database.open` runs `database.save if Migrate.run(...)` under
    # ADR-0011's lean tail. That is the real price of an "additive" index
    # and it is worth stating rather than discovering: one save at first
    # open, against 44 ms on every frame that shows such a note.
    private def self.to_v6(conn : DB::Connection) : Bool
      return false if index?(conn, "sqlar_list_idx")
      conn.exec "CREATE INDEX sqlar_list_idx ON sqlar " \
                "(note_id, filename, mime_type, sz, created_at)"
      true
    end

    # 6 -> 9: `notes.format` admits `'code'`, and `notes` gains
    # `extension` (ticket #160).
    #
    # One step carrying both, because widening a CHECK constraint in
    # SQLite is a table rebuild and a rebuild is where a new column is
    # free. Splitting them would be two rebuilds of the same table for
    # one feature.
    #
    # ## Why there is no `to_v7` or `to_v8` above this
    #
    # Because those numbers are taken, by branches that are not in this
    # tree and are in somebody's files -- see `CURRENT_VERSION` and the
    # guard at the call site. This step is written to be correct on a
    # file arriving at 6, at 7 or at 8, which is what the probe buys and
    # is the only reason skipping two numbers is safe rather than merely
    # tidy.
    #
    # ## The rebuild
    #
    # SQLite's 12-step ALTER TABLE procedure again, and `#to_v1`'s two
    # hazards apply here unchanged -- `notes` is the target of five
    # `ON DELETE CASCADE` foreign keys so the drop needs `foreign_keys`
    # off (the caller's job), and the four triggers `ON notes` go with
    # the table and come back in step 8.
    #
    # What is different, and what `#to_v1`'s comment predicted in so many
    # words, is `PRAGMA legacy_alter_table`. It wrote that the tolerance
    # for leaving it off "is not promised, and the first trigger or view
    # that names `notes` from *outside* the table -- which ADR-0016 part
    # 3's `blocks` table would add -- is where a re-parsing rename stops
    # being harmless". That is now: `blocks_materialise_ai`/`_au`/`_ad`
    # are triggers on `blocks` whose bodies `UPDATE notes`, and
    # `notes_fts` is a virtual table declared `content = 'notes'`. At the
    # instant of the rename none of those can resolve. Legacy mode makes
    # the rename a change of name and nothing else, which is what it has
    # to be.
    #
    # ## What it deliberately does not touch
    #
    #   - **`updated_at`.** The copy is a plain `INSERT ... SELECT` into
    #     a table that has no triggers on it yet, so every timestamp
    #     crosses verbatim. A migration that made every note in
    #     somebody's file report itself as modified today would be a
    #     visible change made by an invisible one -- `migrate_spec.cr`
    #     asserts this for v1 and v5 and now for this step too.
    #   - **`Merkle`.** `extension` is not in `Merkle.serialize_note`,
    #     so no hash moves and no rehash is needed. That is a real gap
    #     rather than an oversight, and it is **ticket #169**: two peers
    #     holding the same note with different extensions currently hash
    #     identically. Fixing it is a serialisation bump
    #     (`burl-note-v2` -> v3) plus a whole-file rehash, which is more
    #     than this ticket was, and #149 is where the question of what
    #     "the same note" means across peers gets settled anyway.
    #   - **Every existing row's `extension`,** which stays NULL. There
    #     is nothing to infer it from: no note has ever been `'code'`.
    private def self.to_v9(conn : DB::Connection) : Nil
      # Step 4. Written out literally rather than sliced out of
      # `Database::SCHEMA_SQL`, for the reason `#to_v1` gives: a
      # migration is a historical artifact and has to keep producing
      # *version 9* after schema.sql moves on. `migrate_spec.cr` compares
      # a migrated database's `sqlite_schema` against a fresh one's, so
      # the two agreeing is checked rather than trusted.
      #
      # The `CHECK (format IN (...))` below is a SNAPSHOT, NOT A
      # DUPLICATE (ticket #170), the same as `#to_v1`'s — it happens to
      # agree with `Burl::Note::FORMATS` today only because v9 is the
      # current schema version, and the moment a tenth adds a format it
      # must stop agreeing and stay as it is. Do not rewrite it to read
      # from that constant "for consistency": this step's job is to
      # produce v9, and a step that produced whatever the constant says
      # today would produce a different database every time the set
      # changed, with the migration chain after it recorded as already
      # done.
      conn.exec <<-SQL
        CREATE TABLE notes_new (
            id            INTEGER PRIMARY KEY,
            parent_id     INTEGER REFERENCES notes(id) ON DELETE CASCADE,
            sort_key      TEXT NOT NULL,
            title         TEXT NOT NULL,
            body          TEXT NOT NULL DEFAULT '',
            icon          TEXT,
            created_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            updated_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            format        TEXT NOT NULL DEFAULT 'markdown'
                          CHECK (format IN ('plain', 'markdown', 'todotxt', 'richtext', 'code')),
            rich_spans    TEXT,
            stable_id     TEXT NOT NULL UNIQUE,
            extension     TEXT
        ) STRICT
        SQL

      # Step 5, in SQL rather than through Crystal the way `#to_v1` does
      # it: nothing here is computed per row, so there is no reason to
      # pull a whole file's notes through the process. `extension` is
      # left to its default, which is the NULL the column means.
      conn.exec <<-SQL
        INSERT INTO notes_new
            (id, parent_id, sort_key, title, body, icon, created_at, updated_at,
             format, rich_spans, stable_id)
        SELECT id, parent_id, sort_key, title, body, icon, created_at, updated_at,
               format, rich_spans, stable_id
          FROM notes
        SQL

      # Steps 6 and 7. See the note above on why legacy mode is load
      # -bearing here and merely cautious in `#to_v1`.
      conn.exec "DROP TABLE notes"
      conn.exec "PRAGMA legacy_alter_table = ON"
      begin
        conn.exec "ALTER TABLE notes_new RENAME TO notes"
      ensure
        conn.exec "PRAGMA legacy_alter_table = OFF"
      end

      # Step 8: the two indexes and the four triggers that went with the
      # table. `notes_title_nocase_idx` is v4's and is recreated here
      # rather than left to v4, which has already run (or has already
      # declined to, on a file that arrived above 4) by the time this
      # step drops the table out from under it.
      conn.exec "CREATE INDEX notes_parent_id_idx ON notes (parent_id)"
      conn.exec "CREATE INDEX notes_title_nocase_idx ON notes (title COLLATE NOCASE)"
      # `extension` joins the `UPDATE OF` list, which is the one
      # behavioural change in this DDL rather than a re-creation: giving
      # a note an extension is a change to the note, exactly as changing
      # its `format` is, and both should move `updated_at`.
      conn.exec <<-SQL
        CREATE TRIGGER notes_set_updated_at
            AFTER UPDATE OF parent_id, sort_key, title, body, icon, format, rich_spans, extension ON notes
            FOR EACH ROW
            BEGIN
                UPDATE notes SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
                WHERE id = NEW.id;
            END
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER notes_fts_ai AFTER INSERT ON notes BEGIN
            INSERT INTO notes_fts(rowid, title, body) VALUES (new.id, new.title, new.body);
        END
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER notes_fts_ad AFTER DELETE ON notes BEGIN
            INSERT INTO notes_fts(notes_fts, rowid, title, body)
            VALUES ('delete', old.id, old.title, old.body);
        END
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER notes_fts_au AFTER UPDATE ON notes BEGIN
            INSERT INTO notes_fts(notes_fts, rowid, title, body)
            VALUES ('delete', old.id, old.title, old.body);
            INSERT INTO notes_fts(rowid, title, body) VALUES (new.id, new.title, new.body);
        END
        SQL

      # Rebuilt for `#to_v1`'s reason, which has not weakened: rowids and
      # text both survived the copy, so in principle the index still
      # describes the table -- and "in principle" is a bad basis for a
      # search index nobody looks at until it is wrong, on an
      # external-content table that spent this procedure pointed at a
      # table that was dropped and recreated underneath it.
      conn.exec "INSERT INTO notes_fts(notes_fts) VALUES('rebuild')"
    end

    # Does `objects.kind` already admit `'block'`? Read off the stored
    # DDL, which is the same place `#table?` and `#index?` look and the
    # only place the answer is written down -- SQLite exposes no
    # `pragma_check_constraints`.
    private def self.objects_allow_block?(conn : DB::Connection) : Bool
      sql = conn.query_one?(
        "SELECT sql FROM sqlite_schema WHERE type = 'table' AND name = 'objects'", as: String?)
      !!sql.try(&.includes?("'block'"))
    end

    private def self.create_blocks(conn : DB::Connection, device : String) : Nil
      conn.exec <<-SQL
        CREATE TABLE blocks (
            id         INTEGER PRIMARY KEY,
            note_id    INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
            ordinal    TEXT NOT NULL,
            text       TEXT NOT NULL DEFAULT '',
            rich_spans TEXT,
            stable_id  TEXT NOT NULL UNIQUE,
            UNIQUE (note_id, ordinal)
        ) STRICT
        SQL
      conn.exec <<-SQL
        CREATE TABLE blocks_deferred (
            note_id INTEGER PRIMARY KEY
        ) STRICT
        SQL

      seed_blocks(conn, device)

      conn.exec <<-SQL
        CREATE TRIGGER blocks_materialise_ai AFTER INSERT ON blocks
            WHEN NOT EXISTS (SELECT 1 FROM blocks_deferred WHERE note_id = NEW.note_id)
            BEGIN
                UPDATE notes
                SET body = (SELECT COALESCE(group_concat(b.text, char(10)), '')
                            FROM (SELECT text FROM blocks
                                  WHERE note_id = NEW.note_id ORDER BY ordinal) b)
                WHERE id = NEW.note_id;
            END
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER blocks_materialise_au AFTER UPDATE OF text, ordinal, note_id ON blocks
            BEGIN
                UPDATE notes
                SET body = (SELECT COALESCE(group_concat(b.text, char(10)), '')
                            FROM (SELECT text FROM blocks
                                  WHERE note_id = OLD.note_id ORDER BY ordinal) b)
                WHERE id = OLD.note_id
                  AND NOT EXISTS (SELECT 1 FROM blocks_deferred WHERE note_id = OLD.note_id);
                UPDATE notes
                SET body = (SELECT COALESCE(group_concat(b.text, char(10)), '')
                            FROM (SELECT text FROM blocks
                                  WHERE note_id = NEW.note_id ORDER BY ordinal) b)
                WHERE id = NEW.note_id
                  AND NEW.note_id <> OLD.note_id
                  AND NOT EXISTS (SELECT 1 FROM blocks_deferred WHERE note_id = NEW.note_id);
            END
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER blocks_materialise_ad AFTER DELETE ON blocks
            WHEN NOT EXISTS (SELECT 1 FROM blocks_deferred WHERE note_id = OLD.note_id)
            BEGIN
                UPDATE notes
                SET body = (SELECT COALESCE(group_concat(b.text, char(10)), '')
                            FROM (SELECT text FROM blocks
                                  WHERE note_id = OLD.note_id ORDER BY ordinal) b)
                WHERE id = OLD.note_id;
            END
        SQL
    end

    # One block per line of every note, in the ordinal order the body
    # already reads in.
    #
    # `Burl::Blocks.split` rather than any spelling of "lines", and that
    # is the whole correctness of the step: a trailing newline and a run
    # of blank lines both have to survive as blocks with empty text, or
    # the migration silently reshapes prose somebody wrote. An empty body
    # becomes exactly one empty block, which is what `.split("")` says and
    # what makes the join its inverse.
    #
    # Keys come from `SortKey.after` walked up from nothing, the same way
    # `#fractional_keys` assigns sibling keys in `to_v1` -- the short,
    # evenly-spread sequence a note would have if its lines had been typed
    # in order, rather than a transcription of anything.
    private def self.seed_blocks(conn : DB::Connection, device : String) : Nil
      # Buffered before a single row is written, for the reason
      # `read_v0_notes` gives: one connection, one transaction, and a
      # cursor left open across writes is the sort of thing that works
      # until it does not.
      bodies = [] of {Int64, String}
      conn.query("SELECT id, body FROM notes ORDER BY id") do |rs|
        rs.each { bodies << {rs.read(Int64), rs.read(String)} }
      end

      bodies.each do |(note_id, body)|
        previous : String? = nil
        Blocks.split(body).each do |text|
          ordinal = SortKey.key_between(previous, nil, device)
          previous = ordinal
          conn.exec(<<-SQL, note_id, ordinal, text, Blocks.new_stable_id)
            INSERT INTO blocks (note_id, ordinal, text, stable_id)
            VALUES (:note_id, :ordinal, :text, :stable_id)
            SQL
        end
      end
    end

    # `objects.kind` gains `'block'`. A CHECK constraint cannot be
    # `ALTER`ed, so this is SQLite's table-rebuild procedure again --
    # short, this time, because `objects` is the target of no
    # `ON DELETE CASCADE` and carries no triggers of its own. What it does
    # carry is three inbound foreign keys (`object_edges.parent_hash`,
    # `note_hashes.hash`, `merkle_roots.hash`), which is why the rename
    # still needs `legacy_alter_table`: without it SQLite re-parses the
    # whole schema mid-rename, and at that instant those three clauses
    # name an `objects` that does not exist. `to_v1`'s comment predicted
    # the first trigger or view naming `notes` from outside would be where
    # a re-parsing rename stopped being harmless; this is the same shape,
    # arriving from the other direction.
    private def self.widen_object_kinds(conn : DB::Connection) : Nil
      conn.exec <<-SQL
        CREATE TABLE objects_new (
            hash TEXT PRIMARY KEY,
            kind TEXT NOT NULL CHECK (kind IN ('note', 'root', 'block')),
            size INTEGER NOT NULL,
            body TEXT NOT NULL
        ) STRICT
        SQL
      conn.exec "INSERT INTO objects_new (hash, kind, size, body) SELECT hash, kind, size, body FROM objects"
      conn.exec "DROP TABLE objects"
      conn.exec "PRAGMA legacy_alter_table = ON"
      begin
        conn.exec "ALTER TABLE objects_new RENAME TO objects"
      ensure
        conn.exec "PRAGMA legacy_alter_table = OFF"
      end
      # Dropped with the table it was on, so it comes back explicitly --
      # and it is not decoration: `Database#needs_compaction?` asks
      # `SUM(size)` on every autosave tick and this index is what keeps
      # that from reading every body (3.9 ms against 87 ms, measured in
      # `merkle_perf_bench.cr`).
      conn.exec "CREATE INDEX objects_size_idx ON objects (size)"
    end

    private def self.index?(conn : DB::Connection, name : String) : Bool
      conn.scalar("SELECT COUNT(*) FROM sqlite_schema WHERE type = 'index' AND name = :name", name)
        .as(Int64) > 0
    end

    # One row of the pre-migration `notes` table.
    record V0Note,
      id : Int64,
      parent_id : Int64?,
      sort_key : Float64,
      title : String,
      body : String,
      icon : String?,
      created_at : String,
      updated_at : String,
      format : String,
      rich_spans : String?

    # Every note, buffered before a single row is written. The whole
    # rebuild runs on one connection inside one transaction, and reading a
    # cursor while writing through the same connection is exactly the sort
    # of thing that works until it does not.
    #
    # `CAST(sort_key AS REAL)` for the reason the old
    # `Notes::RETURNING_NOTE` carried the same cast: crystal-sqlite3 reads
    # the driver's reported column type, and a whole-number value in a
    # REAL column can come back reported as an integer.
    private def self.read_v0_notes(conn : DB::Connection) : Array(V0Note)
      rows = [] of V0Note
      conn.query(<<-SQL) do |rs|
        SELECT id, parent_id, CAST(sort_key AS REAL), title, body, icon,
               created_at, updated_at, format, rich_spans
        FROM notes
        ORDER BY id
        SQL
        rs.each do
          rows << V0Note.new(
            id: rs.read(Int64),
            parent_id: rs.read(Int64?),
            sort_key: rs.read(Float64),
            title: rs.read(String),
            body: rs.read(String),
            icon: rs.read(String?),
            created_at: rs.read(String),
            updated_at: rs.read(String),
            format: rs.read(String),
            rich_spans: rs.read(String?),
          )
        end
      end
      rows
    end

    # New fractional keys for every note, by rowid.
    #
    # Sibling groups are rebuilt one at a time in their *existing* order —
    # the old REAL key, ties broken by id, which is what
    # `Notes#children`'s `ORDER BY sort_key` produced before this ran (its
    # tie-break was undefined; id is the one that matches
    # `#resolve_title`'s "oldest wins" convention elsewhere). Keys are then
    # assigned by walking `SortKey.after` up from nothing, so the result is
    # the same short, evenly-spread sequence a fresh database would have
    # if the notes had been created in that order — not a transcription of
    # the numbers, which would have carried the old spacing's exhaustion
    # into the new encoding for no benefit.
    private def self.fractional_keys(rows : Array(V0Note), device : String) : Hash(Int64, String)
      keys = {} of Int64 => String
      groups = rows.group_by(&.parent_id)
      groups.each_value do |siblings|
        previous : String? = nil
        siblings.sort_by! { |row| {row.sort_key, row.id} }
        siblings.each do |row|
          key = SortKey.key_between(previous, nil, device)
          keys[row.id] = key
          previous = key
        end
      end
      keys
    end
  end
end
