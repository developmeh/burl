require "./spec_helper"

# The schema as it shipped before this migration existed, read at compile
# time so the spec binary carries it the same way `Database::SCHEMA_SQL`
# carries the current one — a spec that read it off disk at runtime would
# pass or fail depending on where it was run from.
SCHEMA_V0_SQL = {{ read_file("#{__DIR__}/fixtures/schema_v0.sql") }}

# And the schema as it shipped at version 6 — the last release before
# `shaders`, read the same way and for the same reason.
#
# A second fixture rather than more examples over the first one, because
# the two files ask different questions. `schema_v0.sql` proves the whole
# ladder still runs; this one is the file actually on somebody's disk when
# they upgrade, and it is the only fixture that reaches `to_v7` with
# `user_version` genuinely reading 6 rather than 0.
SCHEMA_V6_SQL = {{ read_file("#{__DIR__}/fixtures/schema_v6.sql") }}

# A `.burl` on the old schema with something of every kind in it: notes in
# a tree, both directions of `links`, a small `sqlar` attachment, a large
# chunked one across `files`/`file_chunks`/`note_files`, and a `shortcut`.
#
# Four of those five tables reference `notes(id)` with `ON DELETE CASCADE`,
# which is precisely why the fixture has to contain them: the migration
# drops and recreates `notes`, and the single most likely way to get this
# wrong is to do that with foreign keys enabled and cascade the user's
# entire attachment set into nothing. A fixture with only notes in it
# would pass a broken migration.
private def with_v0_db(&)
  path = File.tempname("burl-spec-v0", ".burl")
  replay_sql_script(SCHEMA_V0_SQL, into: path)

  db = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}?foreign_keys=1")
  begin
    # Sibling order is deliberately *not* id order: `Welcome` (id 1) sorts
    # after `Preface` (id 5) at the root, and `Later` (id 3) after `Sooner`
    # (id 4) under it. A migration that assigned new keys by rowid would
    # look perfectly fine on a fixture whose two orders agreed.
    db.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (1, NULL, 2.0, 'Welcome', 'Start here, see [[Sooner]].')"
    # `Preface`'s link resolves to nothing, and that is its job in this
    # fixture: the v2 pass binds an id into every link it can resolve
    # and must leave this one exactly as typed, because inventing an id
    # for a dangling link would be inventing a target.
    db.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (5, NULL, 1.0, 'Preface', 'Read me first, then [[No such note]].')"
    db.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (3, 1, 2.0, 'Later', 'A note about pelicans.')"
    db.exec "INSERT INTO notes (id, parent_id, sort_key, title, body, format) VALUES (4, 1, 1.0, 'Sooner', 'A note about herons.', 'plain')"
    db.exec "INSERT INTO notes (id, parent_id, sort_key, title, body, format, rich_spans) VALUES (2, 4, 1.0, 'Styled', 'Bold words here.', 'richtext', '[{\"from\":0,\"to\":4,\"bold\":true}]')"

    # The note the v5 step can silently damage, and the reason it is in
    # the shared fixture rather than in one example: `blocks` splits every
    # body in the file, so a body with a trailing newline, a run of blank
    # lines and a line that is only whitespace is what says whether the
    # split is lossless. A fixture of one-line bodies would pass a
    # migration that dropped every empty line in the database.
    db.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES " \
            "(6, NULL, 3.0, 'Awkward', 'First line\n\n\nFourth line\n   \n')"

    db.exec "INSERT INTO links (src_id, dst_id, kind) VALUES (1, 4, 'ref')"
    db.exec "INSERT INTO links (src_id, dst_id, kind) VALUES (3, 1, 'tag')"

    db.exec "INSERT INTO sqlar (name, note_id, filename, mime_type, sz, data) " \
            "VALUES ('notes/3/plan.txt', 3, 'plan.txt', 'text/plain', 5, X'68656c6c6f')"

    db.exec "INSERT INTO files (id, content_hash, name_hint, mime, size_raw, size_stored, codec) " \
            "VALUES (7, 'abc123', 'big.bin', 'application/octet-stream', 6, 6, 'stored')"
    db.exec "INSERT INTO file_chunks (file_id, seq, data) VALUES (7, 0, X'010203')"
    db.exec "INSERT INTO file_chunks (file_id, seq, data) VALUES (7, 1, X'040506')"
    db.exec "INSERT INTO note_files (note_id, file_id) VALUES (4, 7)"

    db.exec "INSERT INTO shortcuts (id, note_id, filename, external_path) " \
            "VALUES (1, 2, 'talk.pdf', '/home/you/Documents/talk.pdf')"
  ensure
    db.close
  end

  begin
    yield path
  ensure
    File.delete(path) if File.exists?(path)
  end
end

# A real version-6 `.burl`: a file created by the previous release and
# then *used*, which is a stronger fixture than a schema with rows poked
# into it.
#
# The rows go in through `Burl::Notes` rather than through `INSERT`
# statements, and that is the whole point of the helper. A v6 file on
# somebody's disk has blocks for every note, a complete Merkle tree and
# an FTS index, all built by the code that shipped — and a `to_v7` that
# disturbed any of them would leave a fixture of bare `INSERT`s looking
# perfectly fine, because there would have been nothing there to disturb.
#
# One note deliberately wears an icon naming a shader that this file has
# no table to hold, which is what the version *before* shaders looks like
# and is the case a foreign key would have made impossible to migrate
# into.
private def with_v6_db(&)
  path = File.tempname("burl-spec-v6", ".burl")
  replay_sql_script(SCHEMA_V6_SQL, into: path)

  db = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}?foreign_keys=1")
  begin
    notes = Burl::Notes.new(db)
    root = notes.create(nil, "Welcome", body: "Start here.\n\nSecond paragraph.")
    notes.create(root.id, "Wears an icon", body: "A note about pelicans.", icon: "diamond")
    notes.create(nil, "Plain", body: "No icon at all.")
  ensure
    db.close
  end

  begin
    yield path
  ensure
    File.delete(path) if File.exists?(path)
  end
end

# Comments and quoting differ between a table SQLite stored from
# schema.sql and one it stored from the migration's own DDL (the rename in
# step 7 leaves the name quoted), and neither difference means anything.
# Everything else does.
private def normalize_sql(sql : String?) : String?
  return nil unless sql
  sql.lines.map { |line| line.sub(/--.*$/, "") }.join(" ").gsub(/\s+/, " ").gsub('"', "").strip
end

private def schema_of(db : DB::Database) : Array({String, String, String?})
  rows = [] of {String, String, String?}
  db.query("SELECT type, name, sql FROM sqlite_schema ORDER BY type, name") do |rs|
    rs.each { rows << {rs.read(String), rs.read(String), normalize_sql(rs.read(String?))} }
  end
  rows
end

private def scalar_i(db : DB::Database, sql : String) : Int64
  db.scalar(sql).as(Int64)
end

# The rowid behind a stable id -- what a note object names is the portable
# half of the identity, and a spec comparing it against a row has to come
# back the other way.
private def top_id(notes : Burl::Notes, stable_id : String) : Int64
  notes.resolve_stable_id(stable_id).not_nil!
end

describe Burl::Migrate do
  it "carries a 0.x database forward with every row intact" do
    with_v0_db do |path|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)

        # --- the notes themselves, ids and timestamps untouched
        all = notes.all.sort_by(&.id)
        all.map(&.id).should eq([1_i64, 2, 3, 4, 5, 6])
        all.map(&.title).should eq(["Welcome", "Styled", "Later", "Sooner", "Preface", "Awkward"])
        notes.find(3_i64).not_nil!.body.should eq("A note about pelicans.")
        notes.find(4_i64).not_nil!.format.should eq("plain")
        notes.find(2_i64).not_nil!.rich_spans.should eq("[{\"from\":0,\"to\":4,\"bold\":true}]")

        # --- sibling order, in its original sequence rather than by id
        notes.children(nil).map(&.title).should eq(["Preface", "Welcome", "Awkward"])
        notes.children(1_i64).map(&.title).should eq(["Sooner", "Later"])

        # --- links, both directions and both kinds
        scalar_i(db.db, "SELECT COUNT(*) FROM links").should eq(2)
        notes.backlinks(4_i64).map(&.id).should eq([1_i64])
        notes.tagged_with(1_i64).map(&.id).should eq([3_i64])

        # --- the small attachment, whose primary key encodes a note id
        scalar_i(db.db, "SELECT COUNT(*) FROM sqlar WHERE name = 'notes/3/plan.txt'").should eq(1)
        db.db.scalar("SELECT data FROM sqlar WHERE note_id = 3").as(Bytes).should eq("hello".to_slice)

        # --- the chunked one, all three tables of it
        scalar_i(db.db, "SELECT COUNT(*) FROM files").should eq(1)
        scalar_i(db.db, "SELECT COUNT(*) FROM file_chunks").should eq(2)
        scalar_i(db.db, "SELECT COUNT(*) FROM note_files").should eq(1)

        # --- and the one with no blob at all
        scalar_i(db.db, "SELECT COUNT(*) FROM shortcuts").should eq(1)
      ensure
        db.close
      end
    end
  end

  it "gives every note a distinct 32-hex stable id" do
    with_v0_db do |path|
      db = Burl::Database.open(path)
      begin
        ids = Burl::Notes.new(db.db).all.map(&.stable_id)
        ids.size.should eq(6)
        ids.uniq.size.should eq(6)
        ids.each do |id|
          id.size.should eq(32)
          id.should match(/\A[0-9a-f]{32}\z/)
        end
      ensure
        db.close
      end
    end
  end

  it "gives a 0.x database a complete Merkle tree, not an empty store" do
    # A file that arrived on version 2 with no tree would work perfectly
    # until its first sync, where every note would look new. `#consistent?`
    # rehashes the whole thing from the rows and compares, so "the
    # migration built the tree" and "the tree describes these notes" are
    # one assertion rather than a count somebody has to keep updating.
    with_v0_db do |path|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        notes.merkle.stored_root_hash.should_not be_nil
        notes.merkle.consistent?.should be_true
        scalar_i(db.db, "SELECT COUNT(*) FROM note_hashes").should eq(6)
        # Nothing is garbage yet: the migration writes exactly the tree it
        # then names, and one pass over it collects nothing.
        notes.merkle.garbage_count.should eq(0)
      ensure
        db.close
      end
    end
  end

  it "leaves the full-text index answering queries" do
    with_v0_db do |path|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        # The index is explicitly rebuilt at the end of the migration.
        # Both halves of what it indexes are checked: a word only in a
        # body, and a word only in a title.
        notes.search("pelicans").map(&.id).should eq([3_i64])
        notes.search("Preface").map(&.id).should eq([5_i64])
        # And it is still *live* — a rebuild that left the triggers off
        # would satisfy the two lines above and silently stop indexing.
        notes.set_body(5_i64, "Now mentioning cormorants.")
        notes.search("cormorants").map(&.id).should eq([5_i64])
        notes.search("Read").should be_empty
      ensure
        db.close
      end
    end
  end

  it "leaves the migrated keys usable by the ordinary insert path" do
    with_v0_db do |path|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        siblings = notes.children(1_i64)
        between = notes.sort_key_between(siblings[0].sort_key, siblings[1].sort_key)
        notes.create(1_i64, "Wedged in", sort_key: between)
        notes.children(1_i64).map(&.title).should eq(["Sooner", "Wedged in", "Later"])
      ensure
        db.close
      end
    end
  end

  it "leaves ON DELETE CASCADE working, which the rebuild had to turn off" do
    with_v0_db do |path|
      db = Burl::Database.open(path)
      begin
        # Note 4 owns a chunked attachment and has a child (2) which owns
        # a shortcut. Deleting it should take all of that with it — the
        # foreign keys were re-declared by the migration's own DDL and
        # re-enabled on the connection, and neither is visible until
        # something actually deletes.
        Burl::Notes.new(db.db).delete(4_i64)
        scalar_i(db.db, "SELECT COUNT(*) FROM notes").should eq(4)
        # `blocks` is the fifth table hanging off `notes` by
        # `ON DELETE CASCADE`, and the newest, so it is the one most
        # likely to be missed if the rebuild's foreign-key discipline
        # ever slips: notes 4 and 2 are gone, and so is every line of
        # them.
        scalar_i(db.db, "SELECT COUNT(*) FROM blocks WHERE note_id IN (2, 4)").should eq(0)
        scalar_i(db.db, "SELECT COUNT(*) FROM blocks WHERE note_id = 6").should be > 0
        scalar_i(db.db, "SELECT COUNT(*) FROM note_files").should eq(0)
        scalar_i(db.db, "SELECT COUNT(*) FROM shortcuts").should eq(0)
        # `note_files_gc_delete` fires on the cascade too, which is what
        # takes the blob itself.
        scalar_i(db.db, "SELECT COUNT(*) FROM files").should eq(0)
      ensure
        db.close
      end
    end
  end

  it "lands on exactly the schema a fresh database has" do
    with_v0_db do |path|
      migrated = Burl::Database.open(path)
      begin
        with_scratch_path do |fresh_path|
          fresh = Burl::Database.create(fresh_path)
          begin
            # This is the drift guard. `Burl::Migrate` writes each step's
            # DDL out literally, because a migration has to keep producing
            # *its own* version even after schema.sql moves on — and a
            # literal copy is exactly the kind of thing that rots. If the
            # two ever disagree, this fails instead of a user's file.
            #
            # Against `CURRENT_VERSION` rather than a number, because the
            # claim is "these two agree", not "they are both 1". Pinning
            # the literal here would fail on every bump for no reason and
            # teach whoever bumps it to edit the assertion, which is the
            # habit that would eventually hide a real drift.
            schema_of(migrated.db).should eq(schema_of(fresh.db))
            scalar_i(migrated.db, "PRAGMA user_version").should eq(Burl::Migrate::CURRENT_VERSION)
            scalar_i(fresh.db, "PRAGMA user_version").should eq(Burl::Migrate::CURRENT_VERSION)
          ensure
            fresh.close
          end
        end
      ensure
        migrated.close
      end
    end
  end

  it "is a no-op the second time, and on a database created current" do
    with_v0_db do |path|
      first = Burl::Database.open(path)
      before = Burl::Notes.new(first.db).all.map { |n| {n.id, n.stable_id, n.sort_key, n.body, n.updated_at} }.sort_by(&.[0])
      first.close

      second = Burl::Database.open(path)
      begin
        after = Burl::Notes.new(second.db).all.map { |n| {n.id, n.stable_id, n.sort_key, n.body, n.updated_at} }.sort_by(&.[0])
        # Stable ids are generated, so a second migration pass would be
        # visible here as new ones — which is the failure that matters,
        # since every `[[Text::id]]` link written between the two opens
        # would have been silently orphaned.
        #
        # Bodies are compared for the v2 half of the same question: a
        # second pass that appended a second id would show up here as a
        # link with two of them, which is text nothing can parse back.
        after.should eq(before)
        Burl::Migrate.run(second.db).should be_false
      ensure
        second.close
      end
    end

    with_test_db do |db|
      Burl::Migrate.run(db.db).should be_false
    end
  end

  it "binds a stable id into every wikilink that resolves (v2)" do
    with_v0_db do |path|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        sooner = notes.find(4_i64).not_nil!

        # `Welcome`'s body said `[[Sooner]]` and now carries the id as
        # well. This is the last time a title is what binds a link.
        notes.find(1_i64).not_nil!.body
          .should eq("Start here, see [[Sooner::#{sooner.stable_id}]].")

        # And the link still means the same thing: a bound id resolves
        # to the note its title resolved to, by construction, so the
        # migration deliberately does not re-sync `links` and the row
        # that was already there is still right.
        notes.links_out(1_i64).map(&.id).should eq([4_i64])

        # A rename now leaves that link alone, which is the whole point
        # of having run the pass.
        notes.rename(4_i64, "Much later")
        notes.links_out(1_i64).map(&.id).should eq([4_i64])
      ensure
        db.close
      end
    end
  end

  it "leaves an unresolvable link, and a body with none, exactly as they were" do
    with_v0_db do |path|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        notes.find(5_i64).not_nil!.body
          .should eq("Read me first, then [[No such note]].")
        # And a body with no links in it at all is not rewritten either.
        notes.find(3_i64).not_nil!.body.should eq("A note about pelicans.")
      ensure
        db.close
      end
    end
  end

  it "does not restamp updated_at on the notes it rewrites" do
    with_v0_db do |path|
      before = nil.as(String?)
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        before = raw.scalar("SELECT updated_at FROM notes WHERE id = 1").as(String)
      ensure
        raw.close
      end

      db = Burl::Database.open(path)
      begin
        # The v1 rebuild copied timestamps across because its triggers
        # were dropped with the table; v2 rewrites bodies with
        # `notes_set_updated_at` live, so it has to put them back
        # itself. A migration that made every note in somebody's file
        # report itself as modified today would be a visible change
        # made by an invisible one.
        Burl::Notes.new(db.db).find(1_i64).not_nil!.updated_at.should eq(before)
      ensure
        db.close
      end
    end
  end

  it "gives every note blocks that spell exactly the body it had (v5)" do
    # **The one that damages a file rather than a feature.** The v5 step
    # splits every body in the database, and a split that is not lossless
    # rewrites somebody's prose with nothing raising anywhere -- the note
    # simply comes back with its blank lines gone. So the assertion is
    # byte equality on the awkward note, not a shape check.
    with_v0_db do |path|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        awkward = "First line\n\n\nFourth line\n   \n"
        notes.find(6_i64).not_nil!.body.should eq(awkward)
        notes.blocks.text_of(6_i64).should eq(awkward)
        # Six lines: the trailing newline is a sixth, empty block rather
        # than an absence, and the whitespace-only line is its own block
        # rather than being trimmed away.
        notes.blocks.of(6_i64).map(&.text)
          .should eq(["First line", "", "", "Fourth line", "   ", ""])

        # Every note, not only the interesting one.
        notes.blocks.desynchronised.should be_empty
        notes.all.each do |note|
          notes.blocks.count(note.id).should be > 0
        end
      ensure
        db.close
      end
    end
  end

  it "does not restamp updated_at while seeding blocks (v5)" do
    # The seeding runs *before* the materialising triggers are created,
    # precisely so the migration writes no `notes.body` and therefore
    # never fires `notes_set_updated_at`. Get that order wrong and every
    # note in somebody's file comes back claiming it was modified the day
    # they upgraded.
    with_v0_db do |path|
      before = {} of Int64 => String
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        raw.query("SELECT id, updated_at FROM notes") do |rs|
          rs.each { before[rs.read(Int64)] = rs.read(String) }
        end
      ensure
        raw.close
      end

      db = Burl::Database.open(path)
      begin
        Burl::Notes.new(db.db).all.each do |note|
          note.updated_at.should eq(before[note.id]), "note #{note.id}"
        end
      ensure
        db.close
      end
    end
  end

  it "rehashes into burl-note-v2, leaving the v1 objects for the collector (v5)" do
    # The serialisation bump. What makes it a supported change rather than
    # a breaking one is that nothing has to *read* the old objects: they
    # become unreachable the moment the tree is rehashed, and `#gc!` walks
    # `object_edges` rather than parsing bodies -- which is exactly the
    # property that table was introduced to have, arriving at the first
    # version bump as its comment predicted.
    with_v0_db do |path|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        notes.merkle.consistent?.should be_true

        root = notes.merkle.stored_root_hash.not_nil!
        top = notes.merkle.note_object(notes.merkle.root_children(root).first)
        # A v2 object: blocks in place of a body, and the text still
        # reachable through them.
        top.blocks.should_not be_empty
        notes.merkle.body_of(top).should eq(notes.find(top_id(notes, top.stable_id)).not_nil!.body)

        # Objects of all three kinds, and no v1 note object left alive.
        kinds = [] of String
        db.db.query("SELECT DISTINCT kind FROM objects ORDER BY kind") do |rs|
          rs.each { kinds << rs.read(String) }
        end
        kinds.should eq(["block", "note", "root"])
        scalar_i(db.db, "SELECT COUNT(*) FROM objects WHERE body LIKE '%burl-note-v1%'").should eq(0)
      ensure
        db.close
      end
    end
  end

  it "leaves the file a valid polyglot, not a bare SQLite database" do
    with_v0_db do |path|
      # A migration is a write, and ADR-0011's iron rule is that any write
      # which grows the database clobbers the ZIP lean tail. `Database.open`
      # saves after migrating for exactly this reason; without it the file
      # would open fine forever and `unzip` would hand back nothing.
      db = Burl::Database.open(path)
      db.close
      bytes = File.read(path).to_slice
      String.new(bytes[0, 15]).should eq("SQLite format 3")
      # The lean tail's end-of-central-directory record.
      bytes.size.should be > 22
      String.new(bytes[bytes.size - 22, 4]).should eq("PK\x05\x06")
    end
  end

  # v6, and asserted through the planner rather than through
  # `sqlite_schema`. "The index exists" is the weaker claim: an index that
  # is present but not chosen leaves ticket #65's 44 ms exactly where it
  # was, and the schema drift guard above already covers mere existence by
  # comparing against a fresh database.
  it "leaves a migrated file's attachment list answered by a covering index (v6)" do
    with_v0_db do |path|
      migrated = Burl::Database.open(path)
      begin
        details = [] of String
        migrated.db.query("EXPLAIN QUERY PLAN #{Burl::Attachments::LIST_SQL}", 1) do |rs|
          rs.each do
            rs.read(Int64)
            rs.read(Int64)
            rs.read(Int64)
            details << rs.read(String)
          end
        end

        sqlar_step = details.find(&.includes?("sqlar"))
        sqlar_step.should_not be_nil
        sqlar_step.not_nil!.should contain("USING COVERING INDEX sqlar_list_idx")
      ensure
        migrated.close
      end
    end
  end

  # ------------------------------------------------------------- v7
  #
  # ADR-0023 §1, ticket #121. These run against `schema_v6.sql` rather
  # than against the v0 fixture, because "a 1.6.0 file opens in 1.7.0" is
  # the claim, and a file that came in at 0 exercises six other steps
  # before it ever reaches this one.

  it "gives a v6 file the shaders table and leaves its rows alone (v7)" do
    with_v6_db do |path|
      db = Burl::Database.open(path)
      begin
        # `CURRENT_VERSION` rather than the literal 7, for the reason the
        # drift guard above spells out: pinning the number here would
        # fail on the next bump for no reason and teach whoever bumps it
        # to edit assertions. What makes this example v7-specific is the
        # `shaders` table below, not the integer.
        scalar_i(db.db, "PRAGMA user_version").should eq(Burl::Migrate::CURRENT_VERSION)

        notes = Burl::Notes.new(db.db)
        notes.all.map(&.title).sort.should eq(["Plain", "Wears an icon", "Welcome"])
        # The table arrives empty. A migration that *seeded* a default
        # shader would be ADR-0023's "the default is not one" undone in
        # the one place nobody would look for it.
        Burl::Shaders.new(db.db).count.should eq(0)

        # Nothing derived was disturbed. `to_v7` writes no row, so a tree
        # that stopped being consistent, or blocks that stopped spelling
        # their bodies, would mean the step touched something it has no
        # business touching.
        notes.merkle.consistent?.should be_true
        notes.blocks.desynchronised.should be_empty
        notes.search("pelicans").map(&.title).should eq(["Wears an icon"])
      ensure
        db.close
      end
    end
  end

  it "keeps an icon that names a shader the file has never held (v7)" do
    # The no-foreign-key decision, checked from the direction that would
    # actually break a user's file: every icon in a v6 `.burl` names a
    # shader that does not exist, because v6 had nowhere to put one. A
    # `notes.icon REFERENCES shaders(name)` would make this file
    # unmigratable rather than merely unadorned.
    with_v6_db do |path|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        wearer = notes.all.find { |n| n.title == "Wears an icon" }.not_nil!
        wearer.icon.should eq("diamond")
        # And it resolves to nothing, which is the caller's cue to draw
        # the text marker — the same fallback §2 lands a compile failure
        # on.
        Burl::Shaders.new(db.db).find("diamond").should be_nil
      ensure
        db.close
      end
    end
  end

  it "lands a v6 file on exactly the schema a fresh database has (v7)" do
    # The drift guard again, and this is the example that earns the v6
    # fixture. `to_v7` writes its DDL out literally rather than slicing it
    # out of `Database::SCHEMA_SQL`, so the two copies of `CREATE TABLE
    # shaders` — and of `shaders_set_updated_at` — can silently disagree.
    # The v0 fixture reaches the same end state, but only by running every
    # step; a file at 6 runs *this* step and nothing else, so a failure
    # here names v7 rather than leaving somebody bisecting seven of them.
    with_v6_db do |path|
      migrated = Burl::Database.open(path)
      begin
        with_scratch_path do |fresh_path|
          fresh = Burl::Database.create(fresh_path)
          begin
            schema_of(migrated.db).should eq(schema_of(fresh.db))
            scalar_i(migrated.db, "PRAGMA user_version").should eq(Burl::Migrate::CURRENT_VERSION)
          ensure
            fresh.close
          end
        end
      ensure
        migrated.close
      end
    end
  end

  it "rebuilds the lean tail for a v6 file, since additive DDL still grows it (v7)" do
    # ADR-0011's iron rule, and ADR-0023's consequences paragraph made
    # into an assertion: a `CREATE TABLE` writes no row but does grow the
    # database, so `to_v7` has to report `true` and `Database.open` has to
    # save. The fixture is written by `replay_sql_script` and therefore
    # has no ZIP tail at all until that save happens, which is what makes
    # this a proof rather than a restatement.
    with_v6_db do |path|
      before = File.read(path).to_slice
      String.new(before[before.size - 22, 4]).should_not eq("PK\x05\x06")

      db = Burl::Database.open(path)
      db.close

      bytes = File.read(path).to_slice
      String.new(bytes[0, 15]).should eq("SQLite format 3")
      String.new(bytes[bytes.size - 22, 4]).should eq("PK\x05\x06")
    end
  end

  it "is a no-op the second time a v6 file is opened (v7)" do
    with_v6_db do |path|
      first = Burl::Database.open(path)
      first.close

      second = Burl::Database.open(path)
      begin
        # Already at 7, so nothing runs. The guard inside `to_v7` is the
        # belt to this braces — it is what covers a file that has the
        # table but not the version (a `Burl::SqlExport` recovery), which
        # `shaders_spec.cr` exercises directly.
        Burl::Migrate.run(second.db).should be_false
      ensure
        second.close
      end
    end
  end
end
