require "./spec_helper"

# The schema as it shipped before this migration existed, read at compile
# time so the spec binary carries it the same way `Database::SCHEMA_SQL`
# carries the current one — a spec that read it off disk at runtime would
# pass or fail depending on where it was run from.
SCHEMA_V0_SQL = {{ read_file("#{__DIR__}/fixtures/schema_v0.sql") }}

# `notes` as it stood before ticket #160, for the examples about a file
# another lineage has already stamped. Read the same way and for the same
# reason as `SCHEMA_V0_SQL` above.
NOTES_PRE_160_SQL = {{ read_file("#{__DIR__}/fixtures/notes_pre_extension.sql") }}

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

# The `notes` DDL as SQLite stored it, normalised the way `schema_of`
# normalises everything else. One object rather than the whole schema,
# because the #160 examples are about this table and a whole-schema diff
# would report the same fact less legibly.
private def notes_ddl(path : String) : String
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    normalize_sql(raw.scalar("SELECT sql FROM sqlite_schema WHERE name = 'notes'").as(String)).not_nil!
  ensure
    raw.close
  end
end

private def user_version(path : String) : Int64
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    raw.scalar("PRAGMA user_version").as(Int64)
  ensure
    raw.close
  end
end

# A current `.burl` wound back to master's `notes` -- four formats, no
# `extension` -- and stamped with a `user_version` some other lineage
# allocated.
#
# This is the file the whole schema analysis behind #160 is about, and
# building it by *downgrading* a migrated database rather than by
# hand-writing a whole second fixture is deliberate: everything except
# `notes` stays exactly what the current migration produces, so an
# example that fails afterwards has failed about `notes` and nothing
# else.
private def with_foreign_lineage_db(version : Int32, &)
  with_v0_db do |path|
    # Forward first, so the file is complete and current in every other
    # respect -- blocks, the Merkle tree, the FTS index, the ZIP tail.
    Burl::Database.open(path).close

    replay_sql_script(NOTES_PRE_160_SQL, into: path)
    raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
    begin
      raw.exec "PRAGMA user_version = #{version}"
    ensure
      raw.close
    end

    yield path
  end
end

# --------------------------------------------------------------------
# The `burl-note-v3` rehash (ticket #169)
# --------------------------------------------------------------------
#
# There is no way to *find* a file carrying a `burl-note-v2` tree except
# by writing one, because the only thing that ever wrote one is a burl
# that no longer exists. So the two writers below are the v2
# serialisation, kept here and nowhere else, and the helper after them
# winds a current file's object store back to it -- the same move
# `with_foreign_lineage_db` makes for `notes`, and for the same reason:
# everything except the tree stays exactly what the current migration
# produces, so an example that fails afterwards has failed about the
# tree.

private def net_v2(io : IO, value : String) : Nil
  io << value.bytesize << ':' << value << ','
end

private def opt_v2(io : IO, value : String?) : Nil
  if value
    io << '+'
    net_v2(io, value)
  else
    io << '-'
  end
end

# `Merkle.serialize_note` exactly as it stood at `burl-note-v2`: the same
# fields in the same order, and no `extension` -- which is the whole
# ticket, stated as the bytes it was.
private def serialize_note_v2(stable_id : String, parent_stable_id : String?,
                              sort_key : String, title : String, format : String,
                              icon : String?, rich_spans : String?,
                              blocks : Array(String), children : Array(String)) : String
  String.build do |io|
    net_v2(io, "burl-note-v2")
    net_v2(io, stable_id)
    opt_v2(io, parent_stable_id)
    net_v2(io, sort_key)
    net_v2(io, title)
    net_v2(io, format)
    opt_v2(io, icon)
    opt_v2(io, rich_spans)
    net_v2(io, blocks.size.to_s)
    blocks.each { |block| net_v2(io, block) }
    net_v2(io, children.size.to_s)
    children.each { |child| net_v2(io, child) }
  end
end

private record V2Row,
  id : Int64,
  parent_id : Int64?,
  stable_id : String,
  sort_key : String,
  title : String,
  format : String,
  icon : String?,
  rich_spans : String?

# Replaces `db`'s whole object store with the tree the same rows hash to
# under `burl-note-v2`. Block and root objects are untouched by the bump,
# so `Merkle`'s own writers are used for those -- only the note object
# moved, and only the note object is reimplemented.
private def wind_tree_back_to_v2(db : DB::Database) : String
  rows = [] of V2Row
  db.query(<<-SQL) do |rs|
    SELECT id, parent_id, stable_id, sort_key, title, format, icon, rich_spans
      FROM notes ORDER BY sort_key
    SQL
    rs.each do
      rows << V2Row.new(
        id: rs.read(Int64), parent_id: rs.read(Int64?), stable_id: rs.read(String),
        sort_key: rs.read(String), title: rs.read(String), format: rs.read(String),
        icon: rs.read(String?), rich_spans: rs.read(String?))
    end
  end

  blocks = Hash(Int64, Array({String, String, String?})).new { |h, k| h[k] = [] of {String, String, String?} }
  db.query("SELECT note_id, stable_id, text, rich_spans FROM blocks ORDER BY note_id, ordinal") do |rs|
    rs.each { blocks[rs.read(Int64)] << {rs.read(String), rs.read(String), rs.read(String?)} }
  end

  by_parent = Hash(Int64?, Array(V2Row)).new { |h, k| h[k] = [] of V2Row }
  stable_ids = {} of Int64 => String
  rows.each do |row|
    by_parent[row.parent_id] << row
    stable_ids[row.id] = row.stable_id
  end

  # {hash, kind, body, children}, child before parent.
  objects = [] of {String, String, String, Array(String)}
  note_hashes = {} of Int64 => String

  hash_children = uninitialized Proc(Int64?, Array(String))
  hash_children = ->(parent_id : Int64?) do
    (by_parent[parent_id]? || [] of V2Row).map do |row|
      kids = hash_children.call(row.id)
      block_hashes = (blocks[row.id]? || [] of {String, String, String?}).map do |block|
        text = Burl::Merkle.serialize_block(block[0], block[1], block[2])
        hash = Burl::Merkle.digest(text)
        objects << {hash, "block", text, [] of String}
        hash
      end
      text = serialize_note_v2(row.stable_id, row.parent_id.try { |pid| stable_ids[pid]? },
        row.sort_key, row.title, row.format, row.icon, row.rich_spans, block_hashes, kids)
      hash = Burl::Merkle.digest(text)
      objects << {hash, "note", text, block_hashes + kids}
      note_hashes[row.id] = hash
      hash
    end
  end

  top = hash_children.call(nil)
  root_text = Burl::Merkle.serialize_root(top)
  root_hash = Burl::Merkle.digest(root_text)
  objects << {root_hash, "root", root_text, top}

  db.exec "DELETE FROM merkle_roots"
  db.exec "DELETE FROM note_hashes"
  db.exec "DELETE FROM object_edges"
  db.exec "DELETE FROM objects"
  objects.each do |(hash, kind, body, children)|
    db.exec "INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (?, ?, ?, ?)",
      hash, kind, body.bytesize.to_i64, body
    children.each_with_index do |child, seq|
      db.exec "INSERT OR IGNORE INTO object_edges (parent_hash, seq, child_hash) VALUES (?, ?, ?)",
        hash, seq.to_i64, child
    end
  end
  note_hashes.each do |note_id, hash|
    db.exec "INSERT INTO note_hashes (note_id, hash) VALUES (?, ?)", note_id, hash
  end
  db.exec "INSERT INTO merkle_roots (name, hash) VALUES (?, ?)", Burl::Merkle::LIVE_ROOT, root_hash
  root_hash
end

# A current `.burl` whose tree is `burl-note-v2` and whose one code note
# already carries an extension the old serialisation could not see.
#
# The extension is set through raw SQL *before* the wind-back, so the v2
# tree is the tree that file genuinely had: an older burl would have
# written exactly these hashes, because `extension` was outside them.
# That is the bug, on disk, ready for the migration to find.
private def with_pre_v3_tree_db(&)
  with_v0_db do |path|
    Burl::Database.open(path).close

    raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
    v2_root = ""
    begin
      raw.exec "UPDATE notes SET format = 'code', extension = 'cr' WHERE id = 4"
      v2_root = wind_tree_back_to_v2(raw)
    ensure
      raw.close
    end

    yield({path, v2_root})
  end
end

# The tag every note object the live root reaches begins with, as a set --
# one element on a coherent file, and the thing the migration's guard
# reads off one object.
private def live_note_tags(db : DB::Database) : Set(String)
  tags = Set(String).new
  db.query(<<-SQL, Burl::Merkle::LIVE_ROOT) do |rs|
    WITH RECURSIVE reachable(hash) AS (
        SELECT hash FROM merkle_roots WHERE name = :name
        UNION
        SELECT e.child_hash FROM object_edges e JOIN reachable r ON e.parent_hash = r.hash
    )
    SELECT o.body FROM reachable r JOIN objects o ON o.hash = r.hash WHERE o.kind = 'note'
    SQL
    rs.each { tags << rs.read(String)[0, 16] }
  end
  tags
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

  # --- ticket #160: the step whose guard is a probe ---------------------
  #
  # These are the examples the schema analysis behind #160 exists for, and
  # the regression they stand against is a user quietly losing a column.
  # `Migrate.run` keys on `PRAGMA user_version`, two unpushed lineages
  # have already allocated numbers off master's line and stamped them into
  # `.burl` files in daily use, and a step guarded on the number alone
  # skips such a file in silence -- nothing errors, the column simply
  # never appears, and the probe that would have caught it usually lives
  # *inside* the step, behind the guard that skipped it.

  it "sets up the foreign-lineage fixture as a file genuinely missing the column" do
    # The negative half, asserted rather than assumed. Without this the
    # examples below could pass against a fixture that already had
    # `extension`, which is exactly how a migration spec rots into
    # proving nothing.
    with_foreign_lineage_db(8) do |path|
      notes_ddl(path).should_not contain("extension")
      notes_ddl(path).should_not contain("code")
      user_version(path).should eq(8)
    end
  end

  it "migrates a file another lineage stamped to 8 (v9)" do
    # 8 is not hypothetical: it is what history-153's `merkle_roots.kind`
    # step writes, into the two playground databases. Such a file is
    # below 9 and so would be caught by the number as well -- this is the
    # realistic case rather than the strict one, and it is here because
    # realistic is what reaches users first.
    with_foreign_lineage_db(8) do |path|
      db = Burl::Database.open(path)
      begin
        with_scratch_path do |fresh_path|
          fresh = Burl::Database.create(fresh_path)
          begin
            schema_of(db.db).should eq(schema_of(fresh.db))
          ensure
            fresh.close
          end
        end
        Burl::Notes.new(db.db).find(1_i64).not_nil!.extension.should be_nil
      ensure
        db.close
      end
      user_version(path).should eq(Burl::Migrate::CURRENT_VERSION)
    end
  end

  it "migrates a file another lineage stamped past 9, which the number alone would skip (v9)" do
    # **The one this ticket's design exists for.** At 12 the header says
    # "already done" and the schema says otherwise, which is precisely the
    # disagreement a parallel lineage produces. Guarded on `version < 9`
    # alone this example fails by leaving the file exactly as it was --
    # no column, no fifth format, and nothing raising anywhere.
    with_foreign_lineage_db(12) do |path|
      before = notes_ddl(path)

      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)

        # Both halves of the step, since both ride the one rebuild.
        notes.find(1_i64).not_nil!.extension.should be_nil
        coded = notes.create(nil, "main.cr", body: "def greet\n  puts 1\nend",
          format: "code", extension: ".cr")
        coded.format.should eq("code")
        coded.extension.should eq(".cr")

        # And the table is the current one, not merely one with a column
        # bolted on: the CHECK, the column order and the triggers all
        # have to match what a fresh database has.
        with_scratch_path do |fresh_path|
          fresh = Burl::Database.create(fresh_path)
          begin
            schema_of(db.db).should eq(schema_of(fresh.db))
          ensure
            fresh.close
          end
        end
      ensure
        db.close
      end

      notes_ddl(path).should_not eq(before)
      # The version is **not** dragged back to 9. `Migrate.run` stamps
      # only when it is moving forward, so a file another lineage carried
      # to 12 keeps 12 -- the step ran because the schema needed it, and
      # the number was never what decided.
      user_version(path).should eq(12)
    end
  end

  it "runs the v9 step once, on a file that then reports nothing to do" do
    with_foreign_lineage_db(12) do |path|
      Burl::Database.open(path).close
      second = Burl::Database.open(path)
      begin
        # The probe answers "already there" on the second pass exactly as
        # the number would have, which is what makes it safe to lead
        # with: a probe-guarded step is idempotent, not merely
        # order-independent.
        Burl::Migrate.run(second.db).should be_false
      ensure
        second.close
      end
    end
  end

  it "keeps every note's updated_at, rows and index across the v9 rebuild" do
    # The rebuild copies rows into a table with no triggers on it yet, so
    # nothing fires `notes_set_updated_at`. Same assertion v1 and v5
    # carry, and for the same reason: a migration that made every note in
    # somebody's file report itself as modified today would be a visible
    # change made by an invisible one.
    with_foreign_lineage_db(12) do |path|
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
        notes = Burl::Notes.new(db.db)
        notes.all.each { |note| note.updated_at.should eq(before[note.id]), "note #{note.id}" }
        # And every row is still there, with its links and attachments --
        # `notes` is the target of five cascades and this step drops it.
        notes.all.size.should eq(6)
        scalar_i(db.db, "SELECT COUNT(*) FROM links").should eq(2)
        scalar_i(db.db, "SELECT COUNT(*) FROM sqlar").should eq(1)
        scalar_i(db.db, "SELECT COUNT(*) FROM note_files").should eq(1)
        scalar_i(db.db, "SELECT COUNT(*) FROM shortcuts").should eq(1)
        # The tree still describes the rows: the rebuild preserved every
        # value `Merkle.serialize_note` reads.
        notes.merkle.consistent?.should be_true
        # And the search index survived being pointed at a table that was
        # dropped and recreated underneath it.
        notes.search("pelicans").map(&.id).should eq([3_i64])
      ensure
        db.close
      end
    end
  end

  it "moves updated_at when an extension is set, the way a format change does" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "main.cr", body: "puts 1", format: "code")
      before = note.updated_at
      # `notes_set_updated_at` gained `extension` in its UPDATE OF list
      # with this step. Giving a note a language is a change to the note,
      # exactly as changing its format is.
      sleep 5.milliseconds
      notes.set_extension(note.id, ".cr")
      after = notes.find(note.id).not_nil!
      after.extension.should eq(".cr")
      after.updated_at.should_not eq(before)
    end
  end

  it "sets up the pre-v3 fixture as a file whose tree is genuinely burl-note-v2" do
    # The negative half, the way the #160 examples have one. Without it
    # the two below could pass against a fixture that was already v3 --
    # and they would pass *loudly*, since a rehash of an already-current
    # tree changes nothing and asserts happily.
    with_pre_v3_tree_db do |(path, v2_root)|
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        live_note_tags(raw).should eq(Set{"12:burl-note-v2,"})
        raw.scalar("SELECT hash FROM merkle_roots WHERE name = 'live'").should eq(v2_root)
        # And the extension really is there and really is outside those
        # hashes -- which is ticket #169 in one line. The v2 bytes for
        # this note are the bytes the same note without an extension
        # would have hashed to.
        raw.scalar("SELECT extension FROM notes WHERE id = 4").should eq("cr")
      ensure
        raw.close
      end
    end
  end

  it "rehashes a burl-note-v2 tree into v3 on open (#169)" do
    with_pre_v3_tree_db do |(path, v2_root)|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)

        # Every note object the live root reaches is v3, and the root
        # moved -- the second half matters on its own, because a step
        # that wrote new objects and left `merkle_roots` pointing at the
        # old ones would satisfy the first.
        live_note_tags(db.db).should eq(Set{"12:burl-note-v3,"})
        notes.merkle.stored_root_hash.should_not eq(v2_root)

        # The rehash is the whole file, not the notes that happen to have
        # an extension: a child's hash is inside its parent's, so one
        # note moving moves every ancestor and the root.
        notes.merkle.consistent?.should be_true
        notes.merkle.stale_notes.should be_empty

        # The old generation is still there, unreachable, waiting for
        # `Merkle#gc!` -- `to_v5` left `burl-note-v1` objects the same way
        # and for the same reason, and `#gc!` walks `object_edges` rather
        # than parsing bodies precisely so it never has to understand
        # what it is freeing.
        scalar_i(db.db, "SELECT COUNT(*) FROM objects WHERE body LIKE '12:burl-note-v2,%'")
          .should be > 0
        notes.merkle.garbage_count.should be > 0
      ensure
        db.close
      end
    end
  end

  it "lands on exactly the hashes a fresh build produces, not merely on v3" do
    # The hash half of "lands on exactly the schema a fresh database
    # has". That example compares `sqlite_schema` against a
    # `Database.create`; a rehash changes no schema at all, so the
    # equivalent claim has to be made about the object store -- and the
    # only honest way to make it is to build the same notes into a second
    # database from scratch and compare the root hash.
    #
    # `#restore` rather than `#create`, because a hash is over portable
    # identity: the stable ids and the *block* stable ids have to be the
    # same ones, or the two trees would legitimately differ and this
    # would be asserting nothing.
    with_pre_v3_tree_db do |(path, _)|
      migrated = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(migrated.db)
        with_scratch_path do |fresh_path|
          fresh = Burl::Database.create(fresh_path)
          begin
            planted = Burl::Notes.new(fresh.db)
            # Parents before children: `#restore` inserts a row that
            # names its parent, and neither `id` nor `sort_key` order
            # guarantees the parent has arrived. Levels, driven off the
            # rows themselves, does.
            remaining = notes.all
            done = Set(Int64).new
            until remaining.empty?
              ready, remaining = remaining.partition { |n| n.parent_id.nil? || done.includes?(n.parent_id) }
              fail "the fixture has a cycle or an orphan" if ready.empty?
              ready.each do |note|
                planted.restore(note, blocks: notes.blocks.of(note.id))
                done << note.id
              end
            end
            planted.merkle.consistent?.should be_true
            planted.merkle.stored_root_hash.should eq(notes.merkle.stored_root_hash)
          ensure
            fresh.close
          end
        end
      ensure
        migrated.close
      end
    end
  end

  it "does not rehash a file that is already v3, on the second open" do
    # The guard is a probe on the note tag, so this is the assertion that
    # it can say "no" -- without it the step would rebuild the whole tree
    # on every open of every file, and `Database.open` would save after
    # each one because a migration is a write.
    with_pre_v3_tree_db do |(path, _)|
      first = Burl::Database.open(path)
      after_rehash = Burl::Notes.new(first.db).merkle.stored_root_hash
      first.close

      second = Burl::Database.open(path)
      begin
        Burl::Migrate.run(second.db).should be_false
        Burl::Notes.new(second.db).merkle.stored_root_hash.should eq(after_rehash)
      ensure
        second.close
      end
    end
  end
end
