require "./spec_helper"
require "compress/zip"

# `Database.in_memory` and the `#save` guard that comes with it — the
# never-written database the UI's empty-state first launch opens against
# (docs/design/mockups.html rev 2 frame 6).
#
# These are here rather than only exercised through the UI because the
# two properties that make that screen possible are properties of
# `Burl::Database`, not of the drawing: the database is *real* (schema
# applied, notes can be created and read back through the ordinary
# `Notes` API) and it is *not on disk* (nothing at `path`, and `#save`
# says so rather than failing on an errno halfway through).
# Attachment bytes that actually occupy the space they claim to.
# `Attachments#add_sqlar` deflates whatever it is given and keeps the
# smaller of the two, so any patterned filler -- a run of zeroes, a
# counter, anything periodic -- lands in the file at a fraction of its
# nominal size and measures nothing. Seeded, so a size assertion here
# cannot fail once in a hundred runs.
private def incompressible_bytes(size : Int32) : Bytes
  Random.new(1337).random_bytes(size)
end

# Where the SQLite half of a `.burl` ends, read out of the file's own
# 32-byte header -- page size at offset 16, page count at 28, both
# big-endian -- rather than by opening it.
#
# The header rather than `PRAGMA page_count`, because opening a database
# to ask it writes to it, and this number is being used to aim a byte
# offset at the file exactly as it stands.
def sqlite_image_bytes(path : String) : Int64
  header = File.open(path) do |file|
    bytes = Bytes.new(32)
    file.read_fully(bytes)
    bytes
  end
  # 1 is SQLite's spelling of 65536, the one page size that does not fit
  # in the two bytes it is written in.
  page_size = IO::ByteFormat::BigEndian.decode(UInt16, header[16, 2]).to_i64
  page_size = 65_536_i64 if page_size == 1
  page_size * IO::ByteFormat::BigEndian.decode(UInt32, header[28, 4]).to_i64
end

describe Burl::Database do
  describe ".in_memory" do
    it "applies the schema and takes real notes, with nothing on disk" do
      path = File.tempname("burl-spec", ".burl")
      db = Burl::Database.in_memory(path)
      begin
        db.path.should eq(path)
        File.exists?(path).should be_false

        notes = Burl::Notes.new(db.db)
        notes.count.should eq(0)
        root = notes.create(nil, "First note")
        root.sort_key.should_not be_empty
        # An in-memory database is created from schema.sql like any
        # other, so it is stamped current and never migrated.
        db.db.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
        notes.count.should eq(1)
        notes.all.map(&.title).should eq(["First note"])
      ensure
        db.close
      end
      # Still nothing written, after a create and a read-back: the whole
      # claim of the footer's `no file - in-memory`.
      File.exists?(path).should be_false
    end

    it "survives the repeated pooled checkouts a running app makes" do
      # `:memory:` is per-connection in SQLite, so a pool that opened a
      # second connection would hand back an empty, schema-less database.
      # `#update` runs a `COUNT(*)` every frame against a long-lived
      # database, so "one operation works" is not the interesting claim.
      db = Burl::Database.in_memory(File.tempname("burl-spec", ".burl"))
      begin
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Kept")
        100.times { notes.count.should eq(1) }
        notes.all.map(&.title).should eq(["Kept"])
      ensure
        db.close
      end
    end

    it "cascades deletes, i.e. foreign_keys really is on" do
      db = Burl::Database.in_memory(File.tempname("burl-spec", ".burl"))
      begin
        notes = Burl::Notes.new(db.db)
        parent = notes.create(nil, "Parent")
        notes.create(parent.id, "Child")
        notes.count.should eq(2)
        notes.delete(parent.id)
        notes.count.should eq(0)
      ensure
        db.close
      end
    end
  end

  # The schema bootstrap now runs inside one transaction (#546), which
  # takes it from 172 fsyncs to 4 on a new file. These are the guards
  # that the speed did not cost anything.
  describe ".create's schema bootstrap (#546)" do
    it "applies every object the untransacted script applied" do
      # **The regression this exists for is a silent one.** The bootstrap
      # is one `sqlite3_exec` of a 44-statement script; wrapping it in
      # BEGIN/COMMIT changes when the work is durable, and a mistake in
      # that wrapping -- a `COMMIT` swallowed by a trailing comment, a
      # statement that quietly fails inside a transaction -- leaves a
      # database that opens fine and is missing tables nobody queries
      # until later. Counting `sqlite_master` is the cheapest thing that
      # cannot be satisfied by a file that merely exists.
      #
      # #546 measured 62 objects for every pragma and journal-mode
      # variant it tried, which is what makes the number a constant of
      # the script rather than of the bootstrap's settings.
      with_scratch_path do |path|
        db = Burl::Database.create(path)
        begin
          objects = db.db.scalar("SELECT count(*) FROM sqlite_master").as(Int64)
          # 65 -> 69 with #525's acceptance storage: `guidance_acceptance`
          # and `guidance_stops`, plus the implicit index SQLite makes for
          # each one's PRIMARY KEY. Two tables and two indexes, stated
          # rather than edited until the example went green.
          #
          # 69 -> 72 with ADR-0024's `bindings` (slice 7 of #250's plan):
          # the table, its `sqlite_autoindex_bindings_1`, and the
          # `bindings_set_updated_at` trigger. Three objects, named
          # before this example was re-run rather than after it went red.
          #
          # **That the file also went from 69 to 72 PAGES is a
          # coincidence and not a second reading of one fact.** An object
          # is a `sqlite_master` row; a page is 4096 bytes of B-tree, and
          # the two are counted by different pragmas over different
          # populations -- the trigger is an object and occupies no page
          # of its own, while the pages this table cost include a
          # `sqlite_schema` page the trigger's DDL text pushed over.
          # `ui/spec/render/expect/collapsed.rules` records the page half
          # and is the place to read it; do not scale either number from
          # the other.
          #
          # 72 -> 79 with ADR-0052's `annotations`: the table, its
          # `sqlite_autoindex_annotations_1` (the UNIQUE on `stable_id`),
          # `annotations_note_idx`, `annotations_line_idx`, and the three
          # triggers on `blocks` (follow, retire, revive). Seven, counted
          # against the DDL rather than read off the red run.
          #
          # 79 -> 81 with ADR-0052's delete guard: `object_delete_allowed`
          # (an INTEGER PRIMARY KEY, so no autoindex) and the
          # `objects_keep_annotated` trigger.
          #
          # 81 -> 83 with ADR-0053's `note_seen`: the table and its
          # `sqlite_autoindex_note_seen_1` (the composite PRIMARY KEY). No
          # trigger and no other index -- two, counted against the DDL.
          #
          # 83 -> 84 with `note_seen_baseline` (Q11): WITHOUT ROWID, so its
          # PRIMARY KEY is the table's own b-tree and there is no autoindex.
          #
          # 84 -> 87 with v31 (ADR-0054, TABLE-RESOLVE): `senders`, its
          # `sqlite_autoindex_senders_1` (the TEXT PRIMARY KEY) and
          # `senders_one_primary` are three; `merge_conflicts_one_per_cell`
          # replaces `sqlite_autoindex_merge_conflicts_1`, the UNIQUE the
          # rebuild removed, so it adds none. Counted against the DDL.
          #
          # 87 -> 99 with v32 (plan 411 ID1-SCHEMA): six identity tables,
          # each with the one `sqlite_autoindex_*` its PRIMARY KEY makes.
          # Measured with sqlite3 on schema.sql: 87 before, 99 after.
          #
          # 99 -> 101 with v34's `recipe_acceptance` (plan 430 slice 3): the
          # table and its `sqlite_autoindex_recipe_acceptance_1`, counted
          # here after a mutant run found this example red on the tree.
          #
          # 101 -> 103 with v36 (plan 1509): `notes_updated_at_idx` and
          # `notes_archived_idx`. The FTS trigger is replaced, not added,
          # so it is not counted again.
          #
          # 103 -> 104 with v37 (plan 1629, ADR-0059): `notebook_identity`, a
          # `WITHOUT ROWID` table whose primary key is the table itself, so no
          # `sqlite_autoindex_*` is listed for it. `published_copies.holder` is
          # a column, not an object.
          #
          # 104 -> 106 with v38 (plan 411, F4b): `key_revocations` and the
          # `sqlite_autoindex_*` its composite primary key lists.
          # 108 -> 114 with v38 (plan 1857, ADR-0062): `stamps` and
          # `stamp_removals`, the `sqlite_autoindex_*` each text primary key
          # lists, and `stamps`' two indexes.
          # 114 -> 115 (plan 1857, a sticker's picture): `sqlar_content_hash_idx`.
          # 115 -> 114 (plan 1857, design F, a spot on the page and not a line):
          # `stamps_block_idx` goes, since no stamp names a block.
          # 114 -> 116 with v38 (plan 247, slice B): `sync_peers` and
          # `sync_peer_roots`, both WITHOUT ROWID, so no autoindex for either.
          # 116 -> 117 with v38 (plan 247, slice C, ADR-0063): `edge_copies`,
          # WITHOUT ROWID.
          # 117 -> 118 with v39 (ADR-0066): `notes_deleted_idx`.
          # 118 -> 120 with v39 (ADR-0067): `note_log`, a rowid table and so
          # no autoindex, and `note_log_note_idx`. Measured with sqlite3 on
          # schema.sql at F1 and here.
          # 120 -> 124 with v40 (plan 411, REVIEW 2187): `trust_records` and
          # `guidance_writes`, each with the autoindex its text primary
          # key makes. `line_attributions` trades its primary key's autoindex
          # for its UNIQUE's, so it adds none. Measured by the desk's
          # burl-backend-spec on lane-trust 892149bea.
          # 124 -> 126 with v41 (plan 411, REVIEW 2247): `shader_writes` and
          # the autoindex its primary key makes.
          # 126 -> 127 with v42 (plan 2320, ADR-0070): `write_log`, a rowid
          # table and so no autoindex. `note_log.via` is a column, not an
          # object.
          objects.should eq(127)
        ensure
          db.close
        end
      end
    end

    it "commits the PRAGMA at the end of the script" do
      # `PRAGMA user_version` is the last statement in `schema.sql` and
      # the one most likely to behave differently inside a transaction --
      # #546 flagged it as needing confirmation rather than assumption,
      # because a pragma that silently did not commit would leave
      # `Migrate` believing a fully-built file was at version 0 and due
      # every migration in the table.
      with_scratch_path do |path|
        db = Burl::Database.create(path)
        begin
          db.db.scalar("PRAGMA user_version").as(Int64).should_not eq(0)
        ensure
          db.close
        end
      end
    end

    it "reports why it could not create, rather than an error from its own cleanup" do
      # The `ensure` unlinks on failure, and `open_v2` carries `CREATE`
      # -- so the failure path can be reached with NO file present. The
      # raising `File.delete` would then throw `File::NotFoundError`
      # **from inside the ensure**, replacing "could not create this
      # database" with a confusing complaint about a missing file. That
      # is why the cleanup uses the non-raising `delete?`, and this is
      # the example that would go red if somebody changed it back.
      directory = File.tempname("readonly546", "")
      Dir.mkdir_p(directory)
      begin
        File.chmod(directory, 0o500)
        # **Assert the fixture fired.** Running as a user who can write
        # to it anyway -- root, or a permissive filesystem -- would make
        # the creation below succeed and this example pass while testing
        # nothing. Proving the directory is genuinely closed first turns
        # that into a failure rather than a false green.
        writable = begin
          File.write(File.join(directory, ".probe"), "x")
          true
        rescue File::Error
          false
        end
        #
        # **This fails rather than skips, and that is a choice with a
        # cost.** On a builder running as root, or a filesystem that
        # ignores the mode, the write succeeds and this example goes
        # RED -- a false red, blocking the build. That is the right
        # direction and it is not free. Sandboxed nix builds run
        # unprivileged so it holds here. **If it ever fails elsewhere,
        # the answer is not to soften it to a skip**: a skip on a
        # permissive filesystem is a silent pass, and a silent pass is
        # exactly what this example exists to rule out.
        writable.should be_false

        expect_raises(SQLite3::Exception) do
          Burl::Database.create(File.join(directory, "new.burl"))
        end
      ensure
        File.chmod(directory, 0o700) rescue nil
        FileUtils.rm_rf(directory)
      end
    end

    # **What is still not asserted, stated rather than skipped:** that a
    # failed bootstrap leaves no file *behind*. The example above covers
    # the other half of the same `ensure` -- that its cleanup does not
    # mask the real error -- because an `open_v2` failure is reachable.
    # The file-absence half needs `sqlite3_exec` to fail **after**
    # `open_v2` has created the file, which takes a full disk or an
    # injected fault and this suite can produce neither.
    #
    # So it stays a reasoned guard: one caller, which has just proved the
    # path absent, therefore the only file the unlink can reach is one
    # this call made. An assertion written for it here could not fail,
    # and one that cannot fail is worth less than the sentence saying
    # why there isn't one.
  end

  # Plan 247 S2: a new file stores `schema.sql` without its comments.
  describe ".create's stored schema (plan 247 S2)" do
    # Everything a reader of `sqlite_schema` can tell apart except the
    # statement text itself: object kind, name, owning table, and each
    # table's columns and indexes as SQLite reports them.
    structure = ->(path : String) do
      rows = [] of String
      DB.open("sqlite3://#{path}?mode=ro") do |db|
        db.query("SELECT type, name, tbl_name FROM sqlite_schema ORDER BY 1, 2") do |rs|
          rs.each { rows << "#{rs.read(String)} #{rs.read(String)} #{rs.read(String)}" }
        end
        tables = db.query_all("SELECT name FROM sqlite_schema WHERE type = 'table' ORDER BY 1", as: String)
        tables.each do |table|
          db.query("SELECT cid, name, type, \"notnull\", dflt_value, pk, hidden FROM pragma_table_xinfo(?)", table) do |rs|
            rs.each { rows << "#{table} col #{rs.read(Int64)} #{rs.read(String)} #{rs.read(String)} #{rs.read(Int64)} #{rs.read(String?)} #{rs.read(Int64)} #{rs.read(Int64)}" }
          end
          db.query("SELECT name, \"unique\", origin, partial FROM pragma_index_list(?) ORDER BY 1", table) do |rs|
            rs.each { rows << "#{table} idx #{rs.read(String)} #{rs.read(Int64)} #{rs.read(String)} #{rs.read(Int64)}" }
          end
        end
      end
      rows
    end

    it "keeps no comment in a new file's sqlite_schema, and the file is 7 pages smaller" do
      with_scratch_path do |commented|
        with_scratch_path do |created|
          replay_sql_script(Burl::Database::SCHEMA_SQL, into: commented)
          Burl::Database.create(created).close

          DB.open("sqlite3://#{created}?mode=ro") do |db|
            db.scalar("SELECT count(*) FROM sqlite_schema WHERE sql LIKE '%--%'").as(Int64).should eq(0)
          end
          # The commented source is 127 pages at v42, with `write_log` and
          # `note_log.via` (plan 2320, ADR-0070; measured with sqlite3 on
          # schema.sql before and after, 125 and 127). It was 125 at v41,
          # with `shader_writes` and its autoindex (plan 411, REVIEW 2247),
          # and 123 at v40, with v40's two trust
          # tables and their autoindexes (plan 411, measured by the desk's
          # burl-backend-spec on lane-trust 892149bea: 503808 bytes).
          # It was 119 at v39 with `note_log` and its
          # index (ADR-0067; 117 and 111 before them, measured with sqlite3
          # and `burl-backend create` at F1 and here). It was 117 with
          # `notes_deleted_idx` (measured by this example's first run), 116, and the
          # stripped one 110, at v38 with the sync record's two tables and
          # `edge_copies`, plan 247 slices B and C; 112 and 106 before them;
          # what `.create` adds beyond the script is the same either way, so
          # the difference is the stripped comments and nothing else. It is 7
          # pages at v42, 6 before: the commented source took 2 more pages
          # and the stripped one 1 (measured by the desk's burl-backend-spec
          # on lane-wlog1, WLOG-1), since the commented schema text crosses a
          # page boundary the stripped text does not.
          sqlite_image_bytes(commented).should eq(127_i64 * 4096)
          (sqlite_image_bytes(commented) - sqlite_image_bytes(created)).should eq(7_i64 * 4096)
        end
      end
    end

    it "is the same schema as the commented source, compared structurally" do
      with_scratch_path do |commented|
        with_scratch_path do |created|
          replay_sql_script(Burl::Database::SCHEMA_SQL, into: commented)
          Burl::Database.create(created).close

          structure.call(created).should eq(structure.call(commented))
          structure.call(created).size.should be > 200
        end
      end
    end

    it "still opens and writes a file whose schema text carries the comments" do
      with_scratch_path do |path|
        replay_sql_script(Burl::Database::SCHEMA_SQL, into: path)
        db = Burl::Database.open(path)
        begin
          notes = Burl::Notes.new(db.db)
          notes.create(nil, "Written into an old-style file")
          notes.count.should eq(1)
        ensure
          db.close
        end
        reopened = Burl::Database.open(path)
        begin
          Burl::Notes.new(reopened.db).count.should eq(1)
          reopened.db.scalar("SELECT count(*) FROM sqlite_schema WHERE sql LIKE '%--%'").as(Int64).should be > 0
        ensure
          reopened.close
        end
      end
    end
  end

  describe "#save" do
    it "refuses a database that has never been written" do
      path = File.tempname("burl-spec", ".burl")
      db = Burl::Database.in_memory(path)
      begin
        expect_raises(Burl::Database::NotFoundError, path) { db.save }
      ensure
        db.close
      end
    end

    it "refuses a `.burl` deleted out from under it" do
      path = File.tempname("burl-spec", ".burl")
      db = Burl::Database.create(path)
      begin
        File.delete(path)
        expect_raises(Burl::PathEmptyRefused, path) { db.save }
      ensure
        db.close
        File.delete(path) if File.exists?(path)
      end
    end
  end

  # #220. The question `App#dirty_needs_save?` was missing: not "did
  # somebody type something" but "is there committed state the `.burl`
  # does not carry on its own". `wal_autocheckpoint=0` is what makes the
  # two different -- nothing here checkpoints implicitly, so a committed
  # write stays in `<path>-wal` until `#save` folds it in.
  #
  # The write below is deliberately *not* a note edit. Bookkeeping is the
  # case that was being missed: the `published_copies` row and the
  # `fork:<copy_id>` pin `#save_copy_to` writes change no tail bytes and
  # so leave every autosaver in the UI perfectly clean.
  describe "#unflushed?" do
    it "sees a committed write that the file does not carry yet" do
      with_test_db do |db|
        db.unflushed?.should be_false

        with_scratch_path do |copy_path|
          db.save_copy_to(copy_path)
          db.unflushed?.should be_true

          db.save
          db.unflushed?.should be_false
        end
      end
    end

    it "is false for a database with no file behind it" do
      path = File.tempname("burl-spec", ".burl")
      db = Burl::Database.in_memory(path)
      begin
        db.unflushed?.should be_false
      ensure
        db.close
      end
    end
  end

  # Ticket #15: an attachment added and removed used to leave its bytes
  # in the file forever, because `#save` truncates to
  # `page_count * page_size` and freed pages are still counted. The
  # assertions below are deliberately about the *file on disk*, since
  # "the row is gone" was already true the whole time this was broken.
  describe "#compact!" do
    it "gives back the space a removed attachment left behind" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        attachments = Burl::Attachments.new(db.db)
        note = notes.create(nil, "Holds a big file")

        db.save
        before = File.size(db.path)

        blob = incompressible_bytes(8 * 1024 * 1024)
        added = attachments.add(note.id, "big.bin", blob)
        db.save
        File.size(db.path).should be > before + 4 * 1024 * 1024

        attachments.remove(added)
        db.save
        # The bug, asserted directly: the delete alone gives nothing
        # back, however many times the file is saved.
        File.size(db.path).should be > before + 4 * 1024 * 1024
        db.reclaimable_bytes.should be > 4 * 1024 * 1024

        db.compact!
        File.size(db.path).should be_close(before, 256 * 1024)
        db.reclaimable_bytes.should be < 256 * 1024
      end
    end

    it "leaves the database open, correct and still a polyglot" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        root = notes.create(nil, "Root", body: "still here")
        notes.create(root.id, "Child")

        db.compact!

        # Same connection, still usable -- `VACUUM` is not `close`.
        notes.all.map(&.title).sort.should eq(["Child", "Root"])
        notes.find(root.id).not_nil!.body.should eq("still here")
        notes.create(nil, "Written after the vacuum").id.should be > 0

        # And the tail is back on the end: `VACUUM` alone would have
        # left a bare SQLite file where a `.burl` polyglot was.
        bytes = File.read(db.path).to_slice
        String.new(bytes[-22, 22][0, 4]).should eq("PK\x05\x06")
      end
    end

    it "keeps full-text search working after the rewrite" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Findable", body: "vacuumed haystack needle")

        db.compact!

        # `notes_fts` is an external-content FTS5 index with shadow
        # tables of its own; a rewrite that lost or desynced them would
        # be silent until someone searched.
        notes.search("needle").map(&.title).should eq(["Findable"])
      end
    end

    # Plan 247 S1. FTS5 writes one segment per commit and merges them
    # lazily, so an index fed by autosaves sits well above its optimal
    # size (2.4x on the real notebook, measured 2026-11-24). `automerge`
    # is switched off here only to fragment the fixture on purpose; the
    # merge under test is `#compact!`'s own, not the lazy one.
    it "merges the full-text index's segments, and searches answer the same" do
      with_test_db do |db|
        db.db.exec "INSERT INTO notes_fts(notes_fts, rank) VALUES('automerge', 0)"
        notes = Burl::Notes.new(db.db)
        60.times do |i|
          notes.create(nil, "Note #{i}", body: "object store alpha#{i} merkle#{i} tree beta#{i % 7}")
        end
        db.save

        # `notes_fts_idx` has one row per segment: the count of what the
        # fixture fragmented, so the spec cannot pass on an index that
        # was never fragmented.
        segments = -> { db.db.scalar("SELECT count(*) FROM notes_fts_idx").as(Int64) }
        pages = -> { db.db.scalar("SELECT count(*) FROM dbstat WHERE name = 'notes_fts_data'").as(Int64) }
        ids = ->(q : String) {
          db.db.query_all("SELECT rowid FROM notes_fts WHERE notes_fts MATCH ? ORDER BY rowid", q, as: Int64)
        }
        segments_before = segments.call
        pages_before = pages.call
        phrase_before = ids.call("\"object store\"")
        prefix_before = ids.call("merkle*")
        segments_before.should be > 1
        phrase_before.size.should eq(60)
        prefix_before.size.should eq(60)

        db.compact!

        segments.call.should eq(1)
        pages.call.should be < pages_before
        ids.call("\"object store\"").should eq(phrase_before)
        ids.call("merkle*").should eq(prefix_before)
      end
    end

    it "refuses a database with no file to rewrite" do
      path = File.tempname("burl-spec", ".burl")
      db = Burl::Database.in_memory(path)
      begin
        expect_raises(Burl::Database::NotFoundError, path) { db.compact! }
      ensure
        db.close
      end
    end

    # ADR-0026's proposed fourth kind (ticket #195): `#compact!` composes
    # `Merkle#prune_checkpoints!` alongside `#prune_history!`, before
    # `gc!` -- asserted here the way the age-bound `#prune_history!`
    # example above is, by backdating a row and confirming `#compact!`
    # is what moved it, rather than by re-testing the cascade itself
    # (`merkle_spec.cr`'s "#prune_checkpoints!" examples own that).
    it "prunes checkpoints alongside history at compact!, past the monthly ceiling" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        # `Database.create` already checkpointed the empty forest --
        # cleared so the count below is about the row this test writes.
        db.db.exec("DELETE FROM merkle_roots WHERE kind = 'checkpoint'")
        notes.create(nil, "Root", body: "ancient checkpoint")
        notes.merkle.roots("checkpoint").size.should eq(1)
        db.db.exec("UPDATE merkle_roots SET created_at = '2000-01-01T00:00:00.000Z' " \
                   "WHERE kind = 'checkpoint'")

        db.compact!

        notes.merkle.roots("checkpoint").should be_empty
      end
    end

    it "takes checkpoint tier overrides the same way history's are taken" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        db.db.exec("DELETE FROM merkle_roots WHERE kind = 'checkpoint'")
        note = notes.create(nil, "Root", body: "one")
        notes.set_body(note.id, "two")
        rows = [] of String
        db.db.query("SELECT name FROM merkle_roots WHERE kind = 'checkpoint' ORDER BY created_at") do |rs|
          rs.each { rows << rs.read(String) }
        end
        rows.size.should eq(2)
        # Same day, so a dense window of 0 hours is what forces the
        # collapse -- proving the override reached `Merkle`, not just
        # that `#compact!` runs the cascade with its own defaults.
        db.db.exec("UPDATE merkle_roots SET created_at = '2024-03-01T00:00:00.000Z' " \
                   "WHERE name = :name", rows[0])
        db.db.exec("UPDATE merkle_roots SET created_at = '2024-03-01T12:00:00.000Z' " \
                   "WHERE name = :name", rows[1])

        db.compact!(checkpoint_dense_hours: 0)

        notes.merkle.roots("checkpoint").size.should eq(1)
      end
    end
  end

  # Plan 247 GATESIZE (Paul, 2026-11-24, REVIEW 1762 G): reclaimable bytes
  # past a size fire the gate whatever their share, so a 400 MB notebook
  # carrying 62 MB of garbage (15%) is compacted. The numbers are a
  # 400 MB file's, passed in: a spec cannot afford to build one.
  describe ".compaction_rule" do
    mb = 1_048_576_i64

    it "fires by size: 60 MB reclaimable at a 15% share" do
      Burl::Database.compaction_rule(60_i64 * mb, 400_i64 * mb).should eq("size")
    end

    it "does not fire: 10 MB reclaimable at a 15% share of a 66 MB file" do
      Burl::Database.compaction_rule(10_i64 * mb, 66_i64 * mb).should be_nil
    end

    it "still fires by share: 30% of a small file" do
      Burl::Database.compaction_rule(3_i64 * mb, 10_i64 * mb).should eq("share")
    end

    it "names the size rule when both would fire, and fires at exactly the size" do
      Burl::Database.compaction_rule(200_i64 * mb, 400_i64 * mb).should eq("size")
      Burl::Database.compaction_rule(Burl::Database::COMPACT_SIZE_BYTES, 400_i64 * mb).should eq("size")
      Burl::Database.compaction_rule(Burl::Database::COMPACT_SIZE_BYTES - 1, 400_i64 * mb).should be_nil
    end

    it "keeps the byte floor and an empty file under both rules" do
      Burl::Database.compaction_rule(Burl::Database::COMPACT_MIN_BYTES - 1, 2_i64 * mb).should be_nil
      Burl::Database.compaction_rule(60_i64 * mb, 0_i64).should be_nil
    end
  end

  describe "#needs_compaction?" do
    it "says no for an ordinary database and no for an in-memory one" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Small")
        db.save
        db.needs_compaction?.should be_false
      end

      path = File.tempname("burl-spec", ".burl")
      db = Burl::Database.in_memory(path)
      begin
        # Never asks SQLite anything: there is no file to rewrite.
        db.needs_compaction?.should be_false
      ensure
        db.close
      end
    end

    it "says yes once a removed attachment has left a real hole" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        attachments = Burl::Attachments.new(db.db)
        note = notes.create(nil, "Holds a big file")

        blob = incompressible_bytes(8 * 1024 * 1024)
        added = attachments.add(note.id, "big.bin", blob)
        db.save
        db.needs_compaction?.should be_false

        attachments.remove(added)
        db.save
        db.needs_compaction?.should be_true

        db.compact!
        db.needs_compaction?.should be_false
      end
    end

    # GATESIZE through the real gate: an 8 MB hole is 55% of this file, so
    # the share rule says yes; with the share rule out of reach it is the
    # size rule, when `min_size` is under the hole, and no rule otherwise.
    it "records which rule said yes" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        attachments = Burl::Attachments.new(db.db)
        note = notes.create(nil, "Holds a big file")
        added = attachments.add(note.id, "big.bin", incompressible_bytes(8 * 1024 * 1024))
        db.save
        db.needs_compaction?.should be_false
        db.last_compaction_rule.should be_nil

        attachments.remove(added)
        db.save
        db.needs_compaction?.should be_true
        db.last_compaction_rule.should eq("share")

        db.needs_compaction?(min_ratio: 0.99).should be_false
        db.last_compaction_rule.should be_nil
        db.needs_compaction?(min_ratio: 0.99, min_size: 4_i64 * 1_048_576).should be_true
        db.last_compaction_rule.should eq("size")
        db.needs_compaction?(min_ratio: 0.99, min_size: 64_i64 * 1_048_576).should be_false
      end
    end

    it "holds both conditions, not either" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        attachments = Burl::Attachments.new(db.db)
        note = notes.create(nil, "Holds a big file")
        blob = incompressible_bytes(8 * 1024 * 1024)
        attachments.remove(attachments.add(note.id, "big.bin", blob))
        db.save

        # Plenty of free bytes and a big share of the file -- the
        # default answer is yes...
        db.needs_compaction?.should be_true
        # ...but a byte floor above what is free says no, and so does a
        # ratio the free space cannot reach, independently.
        db.needs_compaction?(min_bytes: 64_i64 * 1024 * 1024).should be_false
        db.needs_compaction?(min_ratio: 0.99).should be_false
      end
    end
  end

  # Ticket #446: the checkpoint cascade ADR-0026 describes had exactly
  # one caller -- `#compact!` -- behind a gate that could not open until
  # the cascade had already run. `#needs_compaction?` sums the freelist
  # and `#garbage_bytes`, and a retained checkpoint root is precisely
  # what keeps its objects reachable, so the gate was measuring the
  # output of an action only it could start. Measured on this repo's own
  # `burl.burl` at 66.6 MB: `garbage_bytes` 0, share 0.0038 against a
  # 0.25 threshold, and a forced `compact!` freeing 37.1 MB of it.
  #
  # The property none of the examples above stated, and the one this
  # ticket is: **a day older than the dense window ends with one
  # checkpoint root, without anybody calling `#compact!`.**
  describe "checkpoint tiering off an ordinary #save (#446)" do
    it "collapses every closed day to one root, and only then is there garbage to measure" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        6.times { |i| notes.create(nil, "Note #{i}", body: "body #{i}") }

        names = [] of String
        db.db.query("SELECT name FROM merkle_roots WHERE kind = 'checkpoint' " \
                    "ORDER BY created_at, name") do |rs|
          rs.each { names << rs.read(String) }
        end
        names.size.should be >= 3

        # Three closed days, spread over however many checkpoints the
        # writes above actually minted -- the shape the ticket measured
        # (100-190 roots on a day where policy says one), in miniature.
        # Relative to `Time.utc` rather than to fixed dates, so the
        # example does not quietly stop being about a *past* day.
        days = [5, 4, 3].map { |n| (Time.utc - n.days).at_beginning_of_day }
        names.each_with_index do |name, i|
          stamp = days[i * 3 // names.size] + i.minutes
          db.db.exec("UPDATE merkle_roots SET created_at = :ts WHERE name = :name",
            stamp.to_s("%Y-%m-%dT%H:%M:%S.000Z"), name)
        end

        # The premise, asserted rather than assumed: nothing is
        # unreachable, so the byte gate has nothing to see and would
        # never have started the pruning below.
        db.garbage_bytes.should eq(0)
        db.needs_compaction?.should be_false
        db.retirable_checkpoints.should eq(names.size - 3)

        db.save

        surviving = [] of String
        db.db.query("SELECT created_at FROM merkle_roots WHERE kind = 'checkpoint' " \
                    "ORDER BY created_at") do |rs|
          rs.each { surviving << rs.read(String) }
        end
        surviving.size.should eq(3)
        surviving.map { |ts| ts[0, 10] }.uniq.size.should eq(3)
        db.retirable_checkpoints.should eq(0)

        # And the point of doing it: the objects those roots were
        # holding are garbage now, so `#needs_compaction?` is finally
        # being asked a question it can answer for itself. Asked one
        # `GARBAGE_REWALK_WINDOW` on: the garbage was remembered as 0
        # above, and the walk a retired root forces is rate-limited to
        # one per window (#573), so the gate sees it late, never not at all.
        db.garbage_bytes(at: Time.utc + Burl::Merkle::GARBAGE_REWALK_WINDOW).should be > 0
      end
    end

    it "leaves the dense window, the live root, a pin and history alone" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Root", body: "one")
        notes.set_body(note.id, "two")
        db.merkle.pin!("fork:spec", db.merkle.root_hash)
        retained = db.merkle.retain!("spec")
        before = db.merkle.roots("checkpoint").size
        before.should be > 1

        db.save

        # Every checkpoint here was minted moments ago, so all of them
        # are inside `CHECKPOINT_DENSE_HOURS` and none may go.
        db.merkle.roots("checkpoint").size.should eq(before)
        db.merkle.roots("live").size.should eq(1)
        db.merkle.roots("pin").map(&.name).should contain("fork:spec")
        db.merkle.roots("history").map(&.name).should contain(retained)
      end
    end

    # `Merkle#retirable_checkpoints` claims to be exact rather than a
    # heuristic, which is what lets `#prune_checkpoints_if_due!` skip the
    # write when it returns zero. Checked against all three tiers at
    # once, because the middle term is the one whose arithmetic depends
    # on the pass before it having already run.
    it "counts and collapses the daily and monthly tiers too" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        db.db.exec("DELETE FROM merkle_roots WHERE kind = 'checkpoint'")
        hash = db.merkle.root_hash

        # Two days inside one month older than the daily window, and two
        # distinct months past the ten-year ceiling. Anchored on the
        # first of a month so "+5 days" cannot cross into the next one.
        yearly = (Time.utc - 400.days).at_beginning_of_month
        ancient = (Time.utc - 4000.days).at_beginning_of_month
        stamps = [yearly, yearly, yearly + 5.days,
                  ancient, ancient, ancient + 40.days]
        stamps.each_with_index do |stamp, i|
          db.db.exec("INSERT INTO merkle_roots (name, hash, kind, created_at) " \
                     "VALUES (:name, :hash, 'checkpoint', :ts)",
            "checkpoint:spec#{i}", hash_bin(hash),
            (stamp + i.minutes).to_s("%Y-%m-%dT%H:%M:%S.000Z"))
        end

        # 6 rows over 4 days -> the dense pass drops 2; 4 days over 3
        # months -> the daily pass drops 1; 2 months past the ceiling ->
        # the last pass drops 2. One survivor, and it is the newest row
        # of the month that is only a year old.
        db.retirable_checkpoints.should eq(5)

        db.save

        left = db.merkle.roots("checkpoint")
        left.size.should eq(1)
        left.first.created_at[0, 7].should eq(yearly.to_s("%Y-%m"))
        db.retirable_checkpoints.should eq(0)
      end
    end
  end

  # #392's second half, and the half `import_spec.cr` cannot state:
  # `Import.apply!`'s advance reaches every source that comes back, and
  # a source that never comes back is exactly the one it cannot reach.
  # Its record would otherwise stand forever holding a whole tree, so it
  # ages out on `CONSUMED_KEEP_DAYS` -- the same number as
  # `CHECKPOINT_DAILY_KEEP_DAYS`, because past that window the
  # checkpoints such a drain would fall back to are themselves down to
  # one a month.
  #
  # Driven through `#save` rather than `#compact!`, because the whole
  # point of #446 is that `#compact!` is not what runs on an ordinary
  # notebook.
  describe "consumed records age out on #save (#392)" do
    it "drops one nothing superseded, keeps a fresh one, and reclaims the tree" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Root", body: "one")
        stale_tree = db.merkle.root_hash
        notes.create(nil, "Second", body: "two")
        live_tree = db.merkle.root_hash
        stale_tree.should_not eq(live_tree)

        # Two records over two different trees: one a drain would have
        # left a year ago, one from this morning. Written through
        # `#pin!` rather than raw SQL so they are the rows the drain
        # writes, restamped clock included.
        db.merkle.pin!("import:stale:consumed", stale_tree)
        db.merkle.pin!("import:fresh:consumed", live_tree)
        db.db.exec("UPDATE merkle_roots SET created_at = :ts WHERE name = :name",
          (Time.utc - (Burl::Database::CONSUMED_KEEP_DAYS + 1).days)
            .to_s("%Y-%m-%dT%H:%M:%S.000Z"),
          "import:stale:consumed")

        db.retirable_consumed_records.should eq(1)

        # #544: the checkpoints these writes left can share a millisecond,
        # and the survivor decides whether `stale_tree` is still held.
        # Stated here rather than inherited from commit speed.
        spread_checkpoint_times(db)

        db.save

        db.merkle.root_hash_named("import:stale:consumed").should be_nil
        # The presence half. A bound that dropped both would pass an
        # assertion about the stale one and be a different bug.
        db.merkle.root_hash_named("import:fresh:consumed").should eq(live_tree)
        db.retirable_consumed_records.should eq(0)

        # And the point of dropping it: the tree it was holding is
        # collectable now, where the one still recorded is not.
        #
        # `checkpoint_dense_hours: 0` because every write above also
        # left a checkpoint, and `stale_tree` is one of the trees they
        # name -- so without collapsing today's bucket this would be
        # asserting that the *checkpoint* had been retired and reading
        # the answer as the consumed record's. Measured: the example
        # failed here first, with the record correctly gone. The tiers
        # are `merkle_spec.cr`'s and `#compact!`'s to prove; all this
        # needs is for nothing else to be holding the tree.
        db.compact!(history_keep: 0, history_max_age_days: 0,
          checkpoint_dense_hours: 0)
        db.db.scalar("SELECT COUNT(*) FROM objects WHERE hash = :h", hash_bin(stale_tree)).should eq(0)
        db.db.scalar("SELECT COUNT(*) FROM objects WHERE hash = :h", hash_bin(live_tree)).should eq(1)
      end
    end
  end

  # The `.burl` file's own lifecycle: the copy the "Save a copy..." menu
  # entry writes, and the markdown directory "Export Markdown..." writes.
  # `#save` itself is covered indirectly by every other spec here (every
  # `with_test_db` goes through `Database.create`, which saves), and
  # directly by `backend/db/polyglot_proof.py` for the part that matters
  # most -- that the result is still a readable ZIP.
  describe "#save_copy_to" do
    it "writes a copy that opens as a database of its own" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        root = notes.create(nil, "Root", body: "copied body")
        notes.create(root.id, "Child")

        with_scratch_path do |copy_path|
          db.save_copy_to(copy_path)

          copy = Burl::Database.open(copy_path)
          begin
            copied = Burl::Notes.new(copy.db)
            copied.all.map(&.title).sort.should eq(["Child", "Root"])
            copied.find(root.id).not_nil!.body.should eq("copied body")
          ensure
            copy.close
          end
        end
      end
    end

    it "copies committed rows without a checkpoint of its own" do
      with_test_db do |db|
        # No `#save` between the write and the copy, so everything here is
        # sitting in the WAL rather than in the main database file. This
        # is the assertion that makes `VACUUM INTO` the right primitive:
        # it reads the database's *logical* state, not the bytes of the
        # file on disk.
        Burl::Notes.new(db.db).create(nil, "Only in the WAL")

        with_scratch_path do |copy_path|
          db.save_copy_to(copy_path)
          copy = Burl::Database.open(copy_path)
          begin
            Burl::Notes.new(copy.db).all.map(&.title).should eq(["Only in the WAL"])
          ensure
            copy.close
          end
        end
      end
    end

    it "leaves the original open, connected and still writable" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Before the copy")

        with_scratch_path do |copy_path|
          db.save_copy_to(copy_path)

          # The whole point of "save a copy" rather than "save as": the
          # session continues against the same file.
          after = notes.create(nil, "After the copy")
          notes.all.map(&.title).sort.should eq(["After the copy", "Before the copy"])
          db.save
          Burl::Database.open(db.path).tap { |d| Burl::Notes.new(d.db).find(after.id).should_not be_nil }.close

          # ...and the copy is a snapshot, not a live mirror of it.
          copy = Burl::Database.open(copy_path)
          begin
            Burl::Notes.new(copy.db).all.map(&.title).should eq(["Before the copy"])
          ensure
            copy.close
          end
        end
      end
    end

    it "appends a lean tail, so the copy is a polyglot too" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Tailed")

        with_scratch_path do |copy_path|
          db.save_copy_to(copy_path)
          bytes = File.read(copy_path).to_slice
          # The End Of Central Directory signature, which is what a ZIP
          # reader scans backward for -- present means the tail is really
          # there, past the SQLite image (ADR-0011).
          String.new(bytes).should contain("PK")
          String.new(bytes).should contain("README.txt")
          String.new(bytes).should contain("# Tailed")
        end
      end
    end

    it "refuses to overwrite an existing file" do
      with_test_db do |db|
        with_scratch_path do |copy_path|
          File.write(copy_path, "not a database")
          expect_raises(Burl::Database::AlreadyExistsError) { db.save_copy_to(copy_path) }
          File.read(copy_path).should eq("not a database")
        end
      end
    end

    # #223. The refusal above is the reason this one matters: a failed
    # copy that leaves its wreckage at the destination turns the *next*
    # attempt at the same path into an `AlreadyExistsError`, and the file
    # standing in the way is one burl wrote itself. Reproduced here, and
    # then asserted away.
    #
    # The limit lands halfway into the ZIP tail, so the `VACUUM INTO`
    # completes and the lean-tail append does not. That is deliberate
    # rather than convenient: it is the only window in which the file at
    # `path` is a whole SQLite database -- one that `Database.open` will
    # happily open, and that `unzip` rejects with "cannot find zipfile
    # directory" -- so nothing downstream would have told the user it was
    # broken. Below the image the vacuum itself fails, and SQLite deletes
    # its own partial output; that half needs no help from us.
    #
    # The body is one large incompressible note so the tail is tens of
    # kilobytes: the database image quantises to 4096-byte pages, and a
    # tail smaller than a page or two would make "halfway into the tail"
    # a coin toss between the two failure sites.
    it "leaves nothing behind when the copy cannot be finished" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Big",
          body: incompressible_bytes(30_000).hexstring)
        db.save

        with_scratch_path do |probe|
          # A complete copy first, purely to measure where the tail
          # starts and how long it is.
          db.save_copy_to(probe)
          image = sqlite_image_bytes(probe)
          tail = File.size(probe) - image
          tail.should be > 8192

          with_scratch_path do |copy_path|
            stamps = db.published_copies.size

            expect_raises(IO::Error) do
              with_file_size_limit(image + tail // 2) { db.save_copy_to(copy_path) }
            end

            File.exists?(copy_path).should be_false
            {"-wal", "-shm", "-journal"}.each do |sidecar|
              File.exists?(copy_path + sidecar).should be_false
            end
            # `#stamp_fork!`'s half of the same rollback, which already
            # worked -- asserted here so the two halves are one fact.
            db.published_copies.size.should eq(stamps)

            # The point of all of it: the retry the user makes at the
            # path they actually chose.
            db.save_copy_to(copy_path).should_not be_nil
            copy = Burl::Database.open(copy_path)
            begin
              Burl::Notes.new(copy.db).all.map(&.title).should eq(["Big"])
            ensure
              copy.close
            end
            # ...and a whole one, tail included -- the half the truncated
            # attempt was missing, and the half no SQLite reader checks.
            File.read(copy_path).should contain("README.txt")
          end
        end
      end
    end

    # Ticket #409. `#rebuild_lean_tail` checkpoints, truncates the file
    # to the SQLite image size, and only then writes the tail -- and
    # `#save`'s own comment says plainly that between those two the file
    # on disk is not a valid polyglot. ADR-0017 measured that window with
    # a `cp` racing a save loop. What nothing measured is the **writer**
    # failing inside it.
    #
    # ## No kill is needed, and that is what makes this testable
    #
    # `RLIMIT_FSIZE` set part-way into the tail lets the truncate succeed
    # -- it *shrinks* the file -- and makes the tail write, the only
    # operation that pushes back past the image, the one that fails. The
    # failure is forced into the window by construction rather than raced
    # into it, so there is no "did the kill land inside the window"
    # question to answer, and none of the flakiness a real SIGKILL would
    # bring. `#sqlite_image_bytes` aims it off the file's own header
    # rather than by opening the database, which is what that helper is
    # for.
    #
    # The genuine kill-and-reopen legs #409 also asks for are **not**
    # here: they need burl running in another process, and nobody has
    # established that this derivation can spawn one. That is recorded on
    # the ticket rather than guessed at.
    #
    # ## What this establishes, and what it does not
    #
    # **It is a reachability and behaviour pin, not a regression test for
    # any guard, and that distinction was measured rather than guessed.**
    # Two controls were run against it and neither makes it discriminate;
    # both are recorded here so the next person does not repeat them.
    #
    # **Breaking `#lean_tail_current?`** -- `return true` unconditionally
    # -- does fail this example, but at `tail.should be > 22` in the
    # *setup*: with the guard gone the first save writes no tail either,
    # so the fixture cannot be built and the example dies before reaching
    # anything it claims to test. Red that looks like a working control.
    #
    # No better break exists, and the reason is structural: **writing the
    # tail the first time and repairing a torn one are the same operation
    # under the same condition.** There is no build where the first save
    # writes a tail and a later save fails to repair one. The guard is
    # also over-determined -- delete the exact-size test and the byte
    # comparison below it calls `read_fully` on a short file, which
    # *raises* rather than returning false. A mechanism that cannot fail
    # silently and cannot independently regress is not a candidate for a
    # regression test.
    #
    # **Breaking the truncate** -- `true_size - page_size`, the hazard
    # `#save`'s own comment names as a header claiming pages the file no
    # longer holds -- does **not** fail this example. It passes. SQLite
    # tolerates the short file at this size because the lost page is not
    # one these two notes need. That is a sub-finding worth not
    # overclaiming: it shows the hazard survivable in one small case, not
    # that it is safe. Its blast radius depends on whether the lost page
    # is live, which a two-note fixture cannot reach.
    #
    # So what is left is worth having and is only this: the window is
    # reachable on demand, and the file that comes out of it opens, keeps
    # its rows, and is repaired by an ordinary save. "Documented window,
    # no spec" otherwise reads like a defect waiting, and it is not one.
    describe "a save that fails between the truncate and the tail (#409)" do
      it "leaves every row readable, and the next save puts the tail back" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          notes.create(nil, "Kept", body: "one\ntwo")
          db.save

          image = sqlite_image_bytes(db.path)
          tail = File.size(db.path) - image
          tail.should be > 22

          # Something to save, so the tail this rebuild would write
          # differs and `#lean_tail_current?` cannot short-circuit the
          # whole sequence before the truncate is even reached.
          notes.create(nil, "Second", body: "three")

          expect_raises(IO::Error) do
            with_file_size_limit(image + tail // 2) { db.save }
          end

          # **The fixture fired.** Asserted rather than assumed, because
          # everything below is only interesting about a file that is
          # really in the state the window describes -- a failure that
          # landed anywhere else would leave the tail intact and every
          # claim after this would pass for the wrong reason.
          File.size(db.path).should be < image + tail
          torn = File.read(db.path).to_slice
          String.new(torn[-22, 22][0, 4]).should_not eq("PK\x05\x06")

          # SQLite is untouched by any of it: the truncate cuts at the
          # image boundary, so every committed page is still there and
          # the file still opens. This is the half `Database.open` never
          # inspects -- it does not look at the tail at all.
          reopened = Burl::Database.open(db.path)
          begin
            Burl::Notes.new(reopened.db).all.map(&.title).sort
              .should eq(["Kept", "Second"])
          ensure
            reopened.close
          end

          # And the repair: an ordinary save notices the tail is not the
          # one it would write and runs the full sequence. Read the
          # describe block's controls before trusting this line as a
          # guard test -- it pins the behaviour, and no break of
          # `#lean_tail_current?` makes it fail *here* rather than in the
          # setup above.
          db.save
          healed = File.read(db.path).to_slice
          String.new(healed[-22, 22][0, 4]).should eq("PK\x05\x06")
          String.new(healed).should contain("README.txt")
        end
      end
    end

    # Ticket #409, the other half. `#publish_copy_to` is the **only**
    # verb that writes over a destination that already holds a file --
    # `#save_copy_to` raises `AlreadyExistsError` first -- so it is the
    # only place the claim "a failed publication leaves the existing
    # destination intact" can be tested. That claim rested entirely on
    # `rename(2)` being last in `#publish_atomically` and nobody having
    # checked; `atomic_save_spec` covers this destination on the success
    # path only.
    #
    # The temp-file assertion belongs here and is **not** blocked by #83,
    # which is what the ticket says. #83 is about a *hard kill*, where no
    # rescue runs. An `RLIMIT_FSIZE` failure is an exception, so
    # `#publish_atomically`'s rescue deletes the temp -- and since #223
    # `#write_polyglot_copy` removes its own partial output too, making
    # that rescue a backstop rather than the only cleanup. Both paths are
    # live here.
    it "leaves an existing destination untouched when the publish fails (#409)" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Published", body: "the version that is out there")
        db.save

        with_scratch_path do |dest|
          db.publish_copy_to(dest)
          File.exists?(dest).should be_true
          before = File.read(dest)

          # Home moves on, so the publish that fails would have written
          # different bytes -- otherwise "unchanged" could be true by
          # coincidence rather than because the rename never happened.
          notes.create(nil, "Written after publishing", body: "newer")
          db.save

          with_scratch_path do |probe|
            db.save_copy_to(probe)
            image = sqlite_image_bytes(probe)
            tail = File.size(probe) - image
            tail.should be > 22

            stamps = db.published_copies.size
            expect_raises(IO::Error) do
              with_file_size_limit(image + tail // 2) { db.publish_copy_to(dest) }
            end

            # The destination is byte-for-byte what it was. `rename(2)`
            # is last, so a publication that dies before it consumes
            # nothing.
            File.read(dest).should eq(before)

            # And nothing is left lying beside it. The temp is
            # `.<name>.publish-<device>-<pid>-<hex>`, so this matches on that
            # prefix rather than on `.publish-` alone: `#with_scratch_path`
            # hands out names in the shared temp directory, and a bare
            # infix match would be reading somebody else's leftovers.
            leaked = Dir.children(File.dirname(dest)).select do |name|
              name.starts_with?(".#{File.basename(dest)}.publish-")
            end
            leaked.should be_empty
            {"-wal", "-shm", "-journal"}.each do |sidecar|
              File.exists?(dest + sidecar).should be_false
            end

            # `#stamp_fork!`'s rollback, asserted here so the file half
            # and the row half stay one fact.
            db.published_copies.size.should eq(stamps)
          end

          # Home is untouched and still whole -- the failure was all on
          # the copy's side of the operation.
          String.new(File.read(db.path).to_slice[-22, 22][0, 4]).should eq("PK\x05\x06")
          Burl::Notes.new(db.db).all.map(&.title).sort
            .should eq(["Published", "Written after publishing"])
        end
      end
    end

    # #195. The copy is a drain source, and these three rows are the
    # whole of what makes it one: home records the fork point, home pins
    # the tree that fork point names, and the copy carries the id back.
    it "stamps a fork point, and pins the tree it names" do
      with_test_db do |db|
        with_scratch_path do |copy_path|
          fork_root = db.merkle.root_hash
          copy_id = db.save_copy_to(copy_path).not_nil!

          db.published_copies.map(&.copy_id).should contain(copy_id)
          db.published_copies.find { |c| c.copy_id == copy_id }
            .not_nil!.fork_root.should eq(fork_root)
          db.merkle.root_hash_named("fork:#{copy_id}").should eq(fork_root)

          copy = Burl::Database.open(copy_path)
          begin
            copy.db.query_one?(
              "SELECT copy_id FROM published_copies WHERE is_copy = 1", as: String)
              .should eq(copy_id)
          ensure
            copy.close
          end
        end
      end
    end

    # The pin is what stops the base being collected, so it has to
    # survive the collector. Without this the fork point is a promise
    # `#compact!` is free to break -- which is the state every real
    # `.burl` measured for #195 was already in: one root, the live one.
    it "keeps the fork point across a compaction" do
      with_test_db do |db|
        with_scratch_path do |copy_path|
          copy_id = db.save_copy_to(copy_path).not_nil!
          fork_root = db.merkle.root_hash_named("fork:#{copy_id}").not_nil!

          notes = Burl::Notes.new(db.db)
          3.times { |i| notes.create(nil, "churn #{i}", body: "text #{i}") }
          db.save
          db.compact!(history_keep: 0, history_max_age_days: 0)

          db.merkle.root_hash_named("fork:#{copy_id}").should eq(fork_root)
          db.db.query_one?("SELECT 1 FROM objects WHERE hash = :h", hash_bin(fork_root), as: Int64)
            .should_not be_nil
        end
      end
    end

    # #220. A lineage has two halves that have to outlive each other, and
    # an in-memory session cannot keep its half: *Save as…* is what calls
    # this, and it closes the session moments later. Stamping anyway left
    # the file the user then works in marked as somebody's published copy
    # for a lineage with no home -- see `#save_copy_to` for what that
    # costs the *next* Save as…
    #
    # Asserted on the file rather than on the returned id, because the
    # `is_copy = 1` row inside the copy is the half that survives to do
    # the damage: `VACUUM INTO` carries it into every file ever saved
    # from this one.
    it "writes no fork stamp from a session that has no home to keep it" do
      path = File.tempname("burl-spec", ".burl")
      db = Burl::Database.in_memory(path)
      begin
        Burl::Notes.new(db.db).create(nil, "Typed before there was a file")

        with_scratch_path do |copy_path|
          db.save_copy_to(copy_path).should be_nil

          saved = Burl::Database.open(copy_path)
          begin
            saved.db.scalar("SELECT COUNT(*) FROM published_copies").should eq(0)
            saved.merkle.roots.map(&.name).select(&.starts_with?("fork:")).should be_empty
            # …and it is still a complete `.burl`, which is the whole
            # point of the verb: the session became this file.
            Burl::Notes.new(saved.db).all.map(&.title)
              .should eq(["Typed before there was a file"])
          ensure
            saved.close
          end
        end
      ensure
        db.close
        File.delete(path) if File.exists?(path)
      end
    end
  end

  describe "#export_markdown" do
    # BUG EXPORTRAW (plan 285; Paul, REVIEW 1519): each note as its own
    # file, its text exactly, the tree as folders.
    it "writes each note as its own file, its text exactly, the tree as folders" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        first = notes.create(nil, "First note", body: "the body")
        notes.create(first.id, "Second note", body: "another body")

        with_scratch_path("") do |dir|
          db.export_markdown(dir)

          File.read(File.join(dir, "First note", "First note.md")).should eq("the body")
          File.read(File.join(dir, "First note", "Second note.md")).should eq("another body")
          Dir.children(dir).should eq(["First note"])
        end
      end
    end

    it "exports what is in the database now, not what the last save wrote" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Edited", body: "old text")
        db.save
        notes.set_body(note.id, "new text")

        with_scratch_path("") do |dir|
          db.export_markdown(dir)
          File.read(File.join(dir, "Edited.md")).should eq("new text")
        end
      end
    end

    it "keeps a title with slashes inside the export directory" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "../escaped/title")

        with_scratch_path("") do |dir|
          db.export_markdown(dir)
          Dir.children(dir).should eq(["..-escaped-title.md"])
        end
      end
    end

    # Plan note 188 (Paul, 2026-09-26 night): an embed INSIDE a sentence is
    # a citation, and the Markdown export writes it as a GFM footnote --
    # `[^n]` where it sat and a definition carrying the cited line -- with
    # the numbering and dedupe the HTML export uses (`Burl::Citations`). An
    # embed alone on its line, an escaped one, and one in a note that is not
    # markdown are written as they were.
    describe "citations" do
      it "writes two citations as numbered footnotes carrying their lines" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          one = notes.create(nil, "Source one", body: "A **bold** claim")
          two = notes.create(nil, "Source two", body: "first\nThe other line")
          a = line_id(notes, one.id, "A **bold** claim")
          b = line_id(notes, two.id, "The other line")
          host = notes.create(nil, "Host", body: "The count moved,![[Source one::#{a}|x]] and ![[Source two::#{b}|y]] too.")

          with_scratch_path("") do |dir|
            db.export_markdown(dir)
            File.read(File.join(dir, "Host.md")).should eq(
              "The count moved,[^cite-1] and [^cite-2] too.\n\n" \
              "[^cite-1]: A **bold** claim -- [Source one](<Source one.md>)\n" \
              "[^cite-2]: The other line -- [Source two](<Source two.md>)")
          end
        end
      end

      it "gives the same line cited twice one number and one definition" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          one = notes.create(nil, "Source", body: "the claim")
          a = line_id(notes, one.id, "the claim")
          host = notes.create(nil, "Host", body: "First,![[Source::#{a}|one]] then![[Source::#{a}|two]] again.")

          with_scratch_path("") do |dir|
            db.export_markdown(dir)
            File.read(File.join(dir, "Host.md")).should eq(
              "First,[^cite-1] then[^cite-1] again.\n\n[^cite-1]: the claim -- [Source](<Source.md>)")
          end
        end
      end

      # Paul, 2026-10-05 (plan note 188): a citation's label is its own,
      # `[^cite-n]`, so it never redefines a footnote the note wrote.
      it "keeps a note's own [^1] apart from a citation's footnote" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          one = notes.create(nil, "Source", body: "the claim")
          a = line_id(notes, one.id, "the claim")
          host = notes.create(nil, "Host", body: "Mine.[^1] See,![[Source::#{a}|x]] here.\n\n[^1]: my own footnote")

          with_scratch_path("") do |dir|
            db.export_markdown(dir)
            File.read(File.join(dir, "Host.md")).should eq(
              "Mine.[^1] See,[^cite-1] here.\n\n[^1]: my own footnote\n\n[^cite-1]: the claim -- [Source](<Source.md>)")
          end
        end
      end

      # Plan note 188's backlog: a citation quoted in code is code, so the
      # export leaves it as written and numbers only the prose one.
      it "leaves a citation quoted in code as written and numbers the prose one 1" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          one = notes.create(nil, "Source", body: "the claim\nthe code line")
          a = line_id(notes, one.id, "the claim")
          b = line_id(notes, one.id, "the code line")
          host = notes.create(nil, "Host", body: "Quoted `x ![[Source::#{b}|c]] y` first, then,![[Source::#{a}|x]] here.")

          with_scratch_path("") do |dir|
            db.export_markdown(dir)
            File.read(File.join(dir, "Host.md")).should eq(
              "Quoted `x ![[Source::#{b}|c]] y` first, then,[^cite-1] here.\n\n[^cite-1]: the claim -- [Source](<Source.md>)")
          end
        end
      end

      it "leaves a line quoted in code as written when the same line is cited in prose too" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          one = notes.create(nil, "Source", body: "the claim")
          a = line_id(notes, one.id, "the claim")
          host = notes.create(nil, "Host", body: "Cited,![[Source::#{a}|x]] and quoted `![[Source::#{a}|x]]` here.")

          with_scratch_path("") do |dir|
            db.export_markdown(dir)
            File.read(File.join(dir, "Host.md")).should eq(
              "Cited,[^cite-1] and quoted `![[Source::#{a}|x]]` here.\n\n[^cite-1]: the claim -- [Source](<Source.md>)")
          end
        end
      end

      # The source stays plain text here: with the line gone there is no
      # cited line to link from, only the embed's own words for it.
      it "writes a missing line's definition as its label, saying so" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          gone = "0000000000000000000000000000dead"
          host = notes.create(nil, "Host", body: "See,![[Source::#{gone}|the claim]] here.")

          with_scratch_path("") do |dir|
            db.export_markdown(dir)
            File.read(File.join(dir, "Host.md")).should eq(
              "See,[^cite-1] here.\n\n[^cite-1]: the claim (line missing) -- Source")
          end
        end
      end

      it "leaves an escaped reference as written and writes an embed alone on its line as its line and source (Paul, 1521)" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          one = notes.create(nil, "Source", body: "the claim")
          a = line_id(notes, one.id, "the claim")
          body = "Escaped \\![[Source::#{a}|e]] here.\n![[Source::#{a}|card]]"
          host = notes.create(nil, "Host", body: body)

          with_scratch_path("") do |dir|
            db.export_markdown(dir)
            File.read(File.join(dir, "Host.md")).should eq(
              "Escaped \\![[Source::#{a}|e]] here.\nthe claim ([card](<Source.md>))")
          end
        end
      end

      it "writes a non-markdown note's reference as its label alone (Paul, 1521)" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          one = notes.create(nil, "Source", body: "the claim")
          a = line_id(notes, one.id, "the claim")
          host = notes.create(nil, "Host", body: "x ![[Source::#{a}|y]] z", format: "plain")

          with_scratch_path("") do |dir|
            db.export_markdown(dir)
            File.read(File.join(dir, "Host.txt")).should eq("x y z")
          end
        end
      end

      it "writes the same footnotes into the saved file's ZIP tail" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          one = notes.create(nil, "Source", body: "the claim")
          a = line_id(notes, one.id, "the claim")
          host = notes.create(nil, "Host", body: "See,![[Source::#{a}|x]] here.")
          db.save

          tail_note(db, "notes/#{host.id}-Host.md").should eq("# Host\n\nSee,[^cite-1] here.\n\n[^cite-1]: the claim -- Source\n")
        end
      end
    end

    # BUG EXPORTRAW: File > Export no longer shares notes_as_markdown, which
    # stays the .burl's own ZIP tail, byte for byte (burl-coordinator).
    it "leaves the saved file's ZIP tail as it was" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Kept", body: "body")
        db.save

        tail_note(db, "notes/#{note.id}-Kept.md").should eq("# Kept\n\nbody\n")
      end
    end

    it "refuses to write into an existing directory" do
      with_test_db do |db|
        with_scratch_path("") do |dir|
          Dir.mkdir_p(dir)
          expect_raises(Burl::Database::AlreadyExistsError) { db.export_markdown(dir) }
        end
      end
    end

    # #229, the directory half. `#write_export_tree` writes into a hidden
    # sibling and only renames it onto `dir` once every page has landed,
    # specifically because `Dir.mkdir_p` -- unlike `VACUUM INTO` -- never
    # refuses a path that already exists, so there is no cheap proof of
    # authorship to write in place and delete on failure the way
    # `#export_sql` does. One small note first so its file can succeed,
    # then a large one whose own write blows the same `RLIMIT_FSIZE`
    # #223 introduced -- not because the failure needs to land on a
    # *particular* file (it does not; the rescue removes the whole
    # sibling regardless of how far the loop got), but so the state being
    # unmade is a directory with something already in it, not an empty
    # one.
    it "leaves nothing behind when the export cannot be finished" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Small", body: "short")
        notes.create(nil, "Huge", body: "x" * 40_000)

        with_scratch_path("") do |dir|
          expect_raises(IO::Error) do
            with_file_size_limit(2_048) { db.export_markdown(dir) }
          end

          File.exists?(dir).should be_false
          # The hidden sibling `#write_export_tree` wrote into is gone
          # too, not just renamed away from -- the name is unguessable
          # from outside, but the pattern is this call's own.
          Dir.glob(File.join(File.dirname(dir), ".#{File.basename(dir)}.markdown-*")).should be_empty

          # The retry at the path the user actually chose, unlimited,
          # succeeds and is the whole export.
          db.export_markdown(dir)
          Dir.children(dir).sort.should eq(["Huge.md", "Small.md"])
          File.read(File.join(dir, "Huge.md")).should eq("x" * 40_000)
        end
      end
    end
  end
end

# #520: the gate `burl://open/<path>` asks before opening a path that
# arrived from outside. The point of it is what it does NOT do -- see
# the last example, which is the whole reason it is a read.
describe "Burl::Database.database_file?" do
  it "says yes to a real burl database" do
    with_test_db do |db|
      db.save
      Burl::Database.database_file?(db.path).should be_true
    end
  end

  it "says no to a file that is not one" do
    path = File.tempname("not-a", ".burl")
    File.write(path, "this is a text file someone renamed\n")
    begin
      Burl::Database.database_file?(path).should be_false
    ensure
      File.delete(path) if File.exists?(path)
    end
  end

  it "says no to a file too short to hold the header" do
    # The read has to cope with a file shorter than sixteen bytes
    # rather than raising -- a truncated download is exactly the kind
    # of path this gate meets.
    path = File.tempname("short", ".burl")
    File.write(path, "SQLite")
    begin
      Burl::Database.database_file?(path).should be_false
    ensure
      File.delete(path) if File.exists?(path)
    end
  end

  it "says no to a path that does not exist, and to a directory" do
    Burl::Database.database_file?(File.tempname("absent", ".burl")).should be_false
    Burl::Database.database_file?(Dir.tempdir).should be_false
  end

  it "does not create, modify or touch the file it refuses" do
    # **This is the constraint the gate exists for.** `.open` decides by
    # opening -- it connects, migrates and saves -- so using it to ask
    # the question would leave burl's fingerprints on a path a web page
    # chose. Asserted on the bytes and the mtime rather than on the
    # absence of an exception, because "it did not raise" is not the
    # claim.
    path = File.tempname("untouched", ".burl")
    File.write(path, "definitely not a database")
    begin
      before_bytes = File.read(path)
      before_mtime = File.info(path).modification_time

      Burl::Database.database_file?(path).should be_false

      File.read(path).should eq(before_bytes)
      File.info(path).modification_time.should eq(before_mtime)
      # And nothing beside it: no journal, no WAL, no lock file.
      Dir.glob("#{path}*").should eq([path])
    ensure
      Dir.glob("#{path}*").each { |f| File.delete(f) if File.exists?(f) }
    end
  end
end

# The stable id of the line of `note_id` reading exactly `text` -- a line
# id is a fresh UUIDv7 per database, so a citation has to be written with
# the one this database minted.
private def line_id(notes : Burl::Notes, note_id : Int64, text : String) : String
  notes.blocks.of(note_id).find { |b| b.text == text }.not_nil!.stable_id
end

# One note's markdown out of the saved file's ZIP tail, sliced at the
# offset the SQLite header declares (atomic_save_spec.cr's `tail_bytes`).
private def tail_note(db : Burl::Database, name : String) : String
  bytes = File.read(db.path).to_slice[sqlite_image_bytes(db.path)..]
  Compress::Zip::File.open(IO::Memory.new(bytes)) do |zip|
    zip[name].open(&.gets_to_end)
  end
end

# Whether a path names the notebook already open, which is how burl-ui's
# `#open_database!` tells "show me the one you have" from "open another"
# (plan 285 backlog). The App is in no spec's require graph, so the
# question lives here, where a spec can ask it.
describe "Burl::Database#this_file?" do
  it "says yes to the path, to another spelling of it, and to every other name for the same file" do
    with_test_db do |db|
      with_scratch_path("") do |dir|
        Dir.mkdir(dir)
        File.symlink(db.path, File.join(dir, "file-link.burl"))
        File.symlink(File.dirname(db.path), File.join(dir, "dir-link"))
        File.link(db.path, File.join(dir, "hard-link.burl"))

        db.this_file?(db.path).should be_true
        db.this_file?(File.join(File.dirname(db.path), ".", File.basename(db.path))).should be_true
        db.this_file?(File.join(dir, "file-link.burl")).should be_true
        db.this_file?(File.join(dir, "dir-link", File.basename(db.path))).should be_true
        db.this_file?(File.join(dir, "hard-link.burl")).should be_true
      end
    end
  end

  it "says no to a copy of the file, to another notebook, and to a path with nothing at it" do
    with_test_db do |db|
      with_test_db do |other|
        with_scratch_path do |copy|
          db.save
          File.copy(db.path, copy)

          db.this_file?(copy).should be_false
          db.this_file?(other.path).should be_false
          db.this_file?(File.tempname("absent", ".burl")).should be_false
        end
      end
    end
  end

  # An in-memory session's path names where it *would* be saved, and a
  # file sitting there is a stranger's that opening must reach.
  it "says no for an in-memory database, even about a file at its path" do
    with_test_db do |db|
      memory = Burl::Database.in_memory(db.path)
      begin
        memory.this_file?(db.path).should be_false
      ensure
        memory.close
      end
    end
  end
end

# Whether this connection holds the file `path` names now, which is what
# burl-ui's `#open_database!` asks before showing the open notebook
# instead of opening the path (plan 285 backlog). `#this_file?` is the
# wrong question there: after a sync tool or a `mv` puts another file at
# the path, the spelling still matches, and only reopening loads the new
# file (burl-ff, 2026-10-16).
describe "Burl::Database#holds?" do
  it "says yes to the path and to every other name for the inode it holds" do
    with_test_db do |db|
      with_scratch_path("") do |dir|
        Dir.mkdir(dir)
        File.symlink(db.path, File.join(dir, "file-link.burl"))
        File.symlink(File.dirname(db.path), File.join(dir, "dir-link"))
        File.link(db.path, File.join(dir, "hard-link.burl"))

        db.holds?(db.path).should be_true
        db.holds?(File.join(dir, "file-link.burl")).should be_true
        db.holds?(File.join(dir, "dir-link", File.basename(db.path))).should be_true
        db.holds?(File.join(dir, "hard-link.burl")).should be_true
      end
    end
  end

  it "says no once another file has been moved onto its path" do
    with_test_db do |db|
      with_scratch_path do |other|
        Burl::Database.create(other).close
        File.rename(other, db.path)

        db.this_file?(db.path).should be_true
        db.holds?(db.path).should be_false
      end
    end
  end

  it "says no for an in-memory database, and for a closed one" do
    with_test_db do |db|
      memory = Burl::Database.in_memory(db.path)
      begin
        memory.holds?(db.path).should be_false
      ensure
        memory.close
      end
      closed = Burl::Database.open(db.path)
      closed.close
      closed.holds?(db.path).should be_false
    end
  end
end
