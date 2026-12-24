require "./spec_helper"

# Plan 1629, slice LINK-1 (ADR-0059): the notebook id, the served fork's
# holder, and the v37 migration that brings both. Red first: none of it
# exists when this is written.

private HEX_ID = /\A[0-9a-f]{32}\z/

private def raw(path : String, &)
  db = DB.open("sqlite3://#{path}")
  begin
    yield db
  ensure
    db.close
  end
end

private def notebook_id(db : Burl::Database) : String
  db.db.scalar("SELECT id FROM notebook_identity").as(String)
end

private def notebook_id_at(path : String) : String
  raw(path, &.scalar("SELECT id FROM notebook_identity").as(String))
end

# `(type, name)` of every object and `table.column` of every column, the
# two things a build's write guard compares (`SchemaKnowledge`), read off an
# open connection.
private def declared(db : DB::Database) : Set(String)
  found = Set(String).new
  db.query("SELECT type, name FROM sqlite_schema WHERE name NOT LIKE 'sqlite\\_%' ESCAPE '\\'") do |rs|
    rs.each { found << "#{rs.read(String)} #{rs.read(String)}" }
  end
  tables = [] of String
  db.query("SELECT name FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite\\_%' ESCAPE '\\'") do |rs|
    rs.each { tables << rs.read(String) }
  end
  tables.each do |table|
    db.query("SELECT name FROM pragma_table_info(?)", table) do |rs|
      rs.each { found << "column #{table}.#{rs.read(String)}" }
    end
  end
  found
end

# What the v36 schema (frozen in spec/fixtures/schema_v36.sql) declares: the
# reference a build at 36 measures a file against.
private def v36_declared : Set(String)
  with_scratch_path do |path|
    replay_sql_script(File.read(File.join(__DIR__, "fixtures", "schema_v36.sql")), into: path)
    raw(path) { |db| return declared(db) }
  end
  Set(String).new
end

private def with_v36_file(&)
  with_scratch_path do |path|
    Burl::Database.create(path).close
    raw(path) do |db|
      db.exec "DROP TABLE notebook_identity"
      db.exec "ALTER TABLE published_copies DROP COLUMN holder"
      db.exec "PRAGMA user_version = 36"
    end
    yield path
  end
end

private def with_home(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    active = notes.create(nil, "Active", body: "The subtree the phone holds.")
    notes.create(active.id, "Question", body: "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No\n")
    home.save
    yield home, active.id
  end
end

describe "the notebook id (ADR-0059)" do
  it "is minted when a notebook is created, and is the same on every open" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      id = notebook_id(db)
      id.should match(HEX_ID)
      db.close
      reopened = Burl::Database.open(path)
      begin
        notebook_id(reopened).should eq(id)
        reopened.db.scalar("SELECT count(*) FROM notebook_identity").as(Int64).should eq(1)
      ensure
        reopened.close
      end
    end
  end

  it "is minted afresh for each created notebook: two files never share an id" do
    with_scratch_path do |a|
      with_scratch_path do |b|
        first = Burl::Database.create(a)
        second = Burl::Database.create(b)
        begin
          notebook_id(first).should match(HEX_ID)
          notebook_id(second).should match(HEX_ID)
          notebook_id(first).should_not eq(notebook_id(second))
        ensure
          first.close
          second.close
        end
      end
    end
  end

  it "is minted for an in-memory notebook too, and two notebooks never share one" do
    a = Burl::Database.in_memory("a.burl")
    b = Burl::Database.in_memory("b.burl")
    begin
      notebook_id(a).should match(HEX_ID)
      notebook_id(a).should_not eq(notebook_id(b))
    ensure
      a.close
      b.close
    end
  end

  it "is carried by a snapshot and by a published copy, which are the same notebook for links" do
    with_home do |home, _|
      with_scratch_path do |snapshot|
        with_scratch_path do |copy|
          home.publish_snapshot_to(snapshot)
          home.publish_copy_to(copy)
          notebook_id_at(snapshot).should eq(notebook_id(home))
          notebook_id_at(copy).should eq(notebook_id(home))
        end
      end
    end
  end

  it "is carried into a fork, which would otherwise be a different notebook to links" do
    with_home do |home, active|
      with_scratch_path do |fork|
        Burl::Fork.write!(home, active, fork)
        notebook_id_at(fork).should eq(notebook_id(home))
      end
    end
  end

  it "is not changed by a drain, whatever id the copy being drained holds" do
    with_home do |home, _|
      with_scratch_path do |copy|
        home.publish_copy_to(copy)
        mine = notebook_id(home)
        raw(copy) { |db| db.exec "UPDATE notebook_identity SET id = ?", "f" * 32 }
        notebook_id_at(copy).should eq("f" * 32)
        copy_db = Burl::Database.open(copy)
        begin
          Burl::Notes.new(copy_db.db).create(nil, "Added on the phone", body: "x")
          copy_db.save
        ensure
          copy_db.close
        end
        home.import_from!(copy)
        notebook_id(home).should eq(mine)
      end
    end
  end
end

describe "Burl::Migrate to v37 (ADR-0059)" do
  it "is the current version" do
    Burl::Migrate::CURRENT_VERSION.should be >= 37
  end

  it "gives a v36 file an id and the holder column, leaves every note alone, and is a fresh schema" do
    with_v36_file do |path|
      raw(path) do |db|
        db.query_one("SELECT count(*) FROM sqlite_schema WHERE name = 'notebook_identity'", as: Int64).should eq(0)
      end
      db = Burl::Database.open(path)
      begin
        notebook_id(db).should match(HEX_ID)
        db.db.scalar("SELECT count(*) FROM pragma_table_info('published_copies') WHERE name = 'holder'").as(Int64).should eq(1)
        # The migrated table is the same one page a fresh file has, not a rowid
        # table that happens to carry the same names.
        db.db.scalar("SELECT wr FROM pragma_table_list('notebook_identity')").as(Int64).should eq(1)
        db.db.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION.to_i64)
        # The column is the last one, as `ALTER TABLE ADD COLUMN` puts it, so
        # a migrated file and a fresh one have the same shape.
        columns = [] of String
        db.db.query("SELECT name FROM pragma_table_info('published_copies') ORDER BY cid") { |rs| rs.each { columns << rs.read(String) } }
        columns.last.should eq("holder")
        with_scratch_path do |fresh_path|
          fresh = Burl::Database.create(fresh_path)
          begin
            declared(db.db).should eq(declared(fresh.db))
          ensure
            fresh.close
          end
        end
      ensure
        db.close
      end
    end
  end

  it "mints the id once: a second open, and a second migration, change nothing" do
    with_v36_file do |path|
      first = Burl::Database.open(path)
      id = notebook_id(first)
      first.close
      second = Burl::Database.open(path)
      begin
        notebook_id(second).should eq(id)
      ensure
        second.close
      end
    end
  end

  it "adds exactly two things a v36 build does not declare, which is why it refuses the file (LINK-0)" do
    with_v36_file do |path|
      Burl::Database.open(path).close
      raw(path) do |db|
        # A new table is one object to the guard, not its columns; a new column
        # of a table it knows is one object.
        # v38's `key_revocations`, `recipe_runs`, `stamps`, `stamp_removals`, the sync record (`sync_peers`, `sync_peer_roots`) and `edge_copies`, v39's `notes.deleted` and `note_log` (ADR-0067), and v40's `trust_records`, `guidance_writes` and `line_attributions.arrival`, and v41's `shader_writes`, and v42's `write_log` (ADR-0070), and v43's `imports.source_name`, `applied_notes` and `applied_blocks` (MR-PANE), and v44's `note_files.filename` (#418-b), and v45's `guidance_writes.counter` and `guidance_acceptance.at_counter` (plan 2542), and v46's `signature` on both acceptance tables (plan 2542) are later than the step under test.
        extra = (declared(db) - v36_declared).reject { |name| name.starts_with?("column notebook_identity.") || name.includes?("key_revocations") || name.includes?("recipe_runs") || name.includes?("stamps") || name.includes?("stamp_removals") || name.includes?("sqlar_content_hash_idx") || name.includes?("sync_peer") || name.includes?("edge_copies") || name == "column notes.deleted" || name == "index notes_deleted_idx" || name.includes?("note_log") || name.includes?("trust_records") || name.includes?("guidance_writes") || name.includes?("shader_writes") || name.includes?("write_log") || name == "column line_attributions.arrival" || name.in?("column imports.source_name", "column imports.applied_notes", "column imports.applied_blocks", "column note_files.filename", "column guidance_acceptance.at_counter", "column guidance_acceptance.signature", "column recipe_acceptance.signature") }
        extra.to_a.sort.should eq(["column published_copies.holder", "table notebook_identity"])
      end
    end
  end

  it "keeps every served fork it finds, with no holder, and retires one under today's rule" do
    with_home do |home, active|
      with_scratch_path(".forks") do |dir|
        Dir.mkdir_p(dir)
        path = File.join(dir, "fork.burl")
        copy_id = Burl::Fork.write!(home, active, path, reason: Burl::Fork::SERVED_REASON).copy_id
        home.save
        home.db.scalar("SELECT holder IS NULL FROM published_copies WHERE copy_id = ?", copy_id).as(Int64).should eq(1)
        # Drained, then retired by a caller that names a holder: a fork with
        # no holder is anyone's, as it was before the column existed.
        copy = Burl::Database.open(path)
        begin
          Burl::Notes.new(copy.db).create(nil, "Answer", body: "x")
          copy.save
        ensure
          copy.close
        end
        home.import_from!(path).conflict_count.should eq(0)
        Burl::Fork.retire!(home, copy_id, holder: "SHA256:anybody").should eq(Burl::Fork::Retired::Forgotten)
      end
    end
  end
end

describe "Burl::Fork.retire! and the holder (ADR-0059 section 6)" do
  it "refuses a retire by another holder, allows it for the holder, and says nothing about who" do
    with_home do |home, active|
      with_scratch_path(".forks") do |dir|
        Dir.mkdir_p(dir)
        path = File.join(dir, "fork.burl")
        copy_id = Burl::Fork.write!(home, active, path, reason: Burl::Fork::SERVED_REASON, holder: "SHA256:alice").copy_id
        home.db.scalar("SELECT holder FROM published_copies WHERE copy_id = ?", copy_id).as(String).should eq("SHA256:alice")
        copy = Burl::Database.open(path)
        begin
          Burl::Notes.new(copy.db).create(nil, "Answer", body: "x")
          copy.save
        ensure
          copy.close
        end
        home.import_from!(path).conflict_count.should eq(0)
        # Drained: today's rule would let anyone retire it.
        Burl::Fork.retire!(home, copy_id, holder: "SHA256:bob").should eq(Burl::Fork::Retired::NotYours)
        Burl::Fork.retire!(home, copy_id, holder: "code").should eq(Burl::Fork::Retired::NotYours)
        Burl::Fork.retire!(home, copy_id, holder: nil).should eq(Burl::Fork::Retired::NotYours)
        Burl::Fork::Retired::NotYours.message.should_not contain("alice")
        # The control: the holder retires it.
        Burl::Fork.retire!(home, copy_id, holder: "SHA256:alice").should eq(Burl::Fork::Retired::Forgotten)
      end
    end
  end

  it "keeps a code-admitted fork to the code, and a person-made fork refused whoever asks" do
    with_home do |home, active|
      with_scratch_path(".forks") do |dir|
        Dir.mkdir_p(dir)
        served = File.join(dir, "served.burl")
        made = File.join(dir, "made.burl")
        served_id = Burl::Fork.write!(home, active, served, reason: Burl::Fork::SERVED_REASON, holder: "code").copy_id
        made_id = Burl::Fork.write!(home, active, made).copy_id
        [served, made].each do |p|
          copy = Burl::Database.open(p)
          begin
            Burl::Notes.new(copy.db).create(nil, "Answer", body: "x")
            copy.save
          ensure
            copy.close
          end
          home.import_from!(p)
        end
        Burl::Fork.retire!(home, served_id, holder: "SHA256:alice").should eq(Burl::Fork::Retired::NotYours)
        Burl::Fork.retire!(home, served_id, holder: "code").should eq(Burl::Fork::Retired::Forgotten)
        Burl::Fork.retire!(home, made_id, holder: "code").should eq(Burl::Fork::Retired::NotServed)
      end
    end
  end
end

# Every notebook size the render goldens draw moves with the pages the schema
# takes, so the id's table is one page: WITHOUT ROWID, keyed on the singleton
# column, which also makes SQLite list no autoindex for it. A table with the
# default rowid and two keys took three pages (+12.0 KB in every footer); this
# takes one (+4.0 KB), the cost ruled for LINK-1.
describe "the notebook id's table is one page (ADR-0059)" do
  it "is WITHOUT ROWID and has no autoindex of its own" do
    with_test_db do |db|
      db.db.scalar("SELECT wr FROM pragma_table_list('notebook_identity')").as(Int64).should eq(1)
      db.db.scalar("SELECT count(*) FROM sqlite_schema WHERE tbl_name = 'notebook_identity'").as(Int64).should eq(1)
    end
  end

  it "adds exactly one page to a notebook, measured against the same file without it" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      with_scratch_path do |plain|
        FileUtils.cp(path, plain)
        raw(plain) do |db|
          db.exec "DROP TABLE notebook_identity"
          db.exec "ALTER TABLE published_copies DROP COLUMN holder"
          db.exec "VACUUM"
        end
        raw(path) { |db| db.exec "VACUUM" }
        with_pages = raw(path, &.scalar("PRAGMA page_count").as(Int64))
        without = raw(plain, &.scalar("PRAGMA page_count").as(Int64))
        # The table's own page, apart from `sqlite_schema`'s: whether the
        # table's one line of schema text tips `sqlite_schema` onto another
        # page depends on everything else the schema holds. At v42 it does
        # (plan 2320 WLOG-1: 2 pages, 1 of them `sqlite_schema`'s), and at
        # v41 it did not.
        schema = ->(p : String) { raw(p, &.scalar("SELECT count(*) FROM dbstat WHERE name = 'sqlite_schema'").as(Int64)) }
        (with_pages - without - (schema.call(path) - schema.call(plain))).should eq(1)
        raw(path, &.scalar("SELECT count(*) FROM dbstat WHERE name = 'notebook_identity'").as(Int64)).should eq(1)
      end
    end
  end

  it "holds one row whatever is inserted, and refuses a second id" do
    with_test_db do |db|
      expect_raises(SQLite3::Exception) { db.db.exec "INSERT INTO notebook_identity (id) VALUES (?)", "e" * 32 }
      expect_raises(SQLite3::Exception) { db.db.exec "UPDATE notebook_identity SET id = ?", "short" }
      db.db.scalar("SELECT count(*) FROM notebook_identity").as(Int64).should eq(1)
    end
  end
end

# The syncfreeze path (a fork built by a child process, then recorded at home by
# `Fork.adopt!`) must carry the same two things `Fork.write!` does: home's id in
# the fork, and the holder in home's row.
describe "a fork built apart and adopted (ADR-0059)" do
  it "carries home's notebook id and records its holder, and a retire by another holder is refused" do
    with_home do |home, active|
      with_scratch_path(".forks") do |dir|
        Dir.mkdir_p(dir)
        path = File.join(dir, "built.burl")
        built = Burl::Fork.build_only!(home, active, path)
        notebook_id_at(path).should eq(notebook_id(home))
        Burl::Fork.adopt!(home, built.copy_id, path, reason: Burl::Fork::SERVED_REASON, holder: "SHA256:alice")
        home.db.scalar("SELECT holder FROM published_copies WHERE copy_id = ?", built.copy_id).as(String).should eq("SHA256:alice")
        Burl::Fork.retire!(home, built.copy_id, holder: "SHA256:bob").should eq(Burl::Fork::Retired::NotYours)
      end
    end
  end

  it "records no holder when none is given, as a fork a person built does" do
    with_home do |home, active|
      with_scratch_path(".forks") do |dir|
        Dir.mkdir_p(dir)
        path = File.join(dir, "built.burl")
        built = Burl::Fork.build_only!(home, active, path)
        Burl::Fork.adopt!(home, built.copy_id, path, reason: Burl::Fork::SERVED_REASON)
        home.db.scalar("SELECT holder IS NULL FROM published_copies WHERE copy_id = ?", built.copy_id).as(Int64).should eq(1)
      end
    end
  end
end

# LINK-1b: a real phone pulls its first fork with the CODE (holder `code`) and
# then syncs SIGNED, so its later retire of that first fork arrives with its own
# key as holder. It proves it holds exactly that copy by sending the copy's root,
# which must be the base home recorded; a key that is not the holder, or a root
# that is not that base, still gets NotYours.
describe "a signed retire of a fork a code pull made (LINK-1b)" do
  it "is accepted when the root is the fork's recorded base, as the real first sync does" do
    with_home do |home, active|
      with_scratch_path(".forks") do |dir|
        Dir.mkdir_p(dir)
        path = File.join(dir, "first.burl")
        # The phone's first pull: by the code.
        made = Burl::Fork.write!(home, active, path, reason: Burl::Fork::SERVED_REASON, holder: "code")
        base = recorded_base(home, made.copy_id)
        # Its next sync is signed, with nothing to send; it retires that fork by its root.
        Burl::Fork.retire!(home, made.copy_id, base, holder: "SHA256:phone").should eq(Burl::Fork::Retired::Forgotten)
      end
    end
  end

  it "stays NotYours for another key, and for a signed caller whose root is not the base" do
    with_home do |home, active|
      with_scratch_path(".forks") do |dir|
        Dir.mkdir_p(dir)
        code_fork = Burl::Fork.write!(home, active, File.join(dir, "code.burl"), reason: Burl::Fork::SERVED_REASON, holder: "code").copy_id
        key_fork = Burl::Fork.write!(home, active, File.join(dir, "key.burl"), reason: Burl::Fork::SERVED_REASON, holder: "SHA256:alice").copy_id
        # Another key, with the right root, of a fork held by a key: refused (the control).
        Burl::Fork.retire!(home, key_fork, recorded_base(home, key_fork), holder: "SHA256:bob").should eq(Burl::Fork::Retired::NotYours)
        # A signed caller of the code fork without the root, or with the wrong one: refused.
        Burl::Fork.retire!(home, code_fork, nil, holder: "SHA256:phone").should eq(Burl::Fork::Retired::NotYours)
        Burl::Fork.retire!(home, code_fork, "0" * 64, holder: "SHA256:phone").should eq(Burl::Fork::Retired::NotYours)
        # And the fork is still there for the right caller.
        Burl::Fork.retire!(home, code_fork, recorded_base(home, code_fork), holder: "SHA256:phone").should eq(Burl::Fork::Retired::Forgotten)
        Burl::Fork.retire!(home, key_fork, recorded_base(home, key_fork), holder: "SHA256:alice").should eq(Burl::Fork::Retired::Forgotten)
      end
    end
  end

  it "does not let a code caller retire a fork a key holds, root or no root" do
    with_home do |home, active|
      with_scratch_path(".forks") do |dir|
        Dir.mkdir_p(dir)
        key_fork = Burl::Fork.write!(home, active, File.join(dir, "key.burl"), reason: Burl::Fork::SERVED_REASON, holder: "SHA256:alice").copy_id
        Burl::Fork.retire!(home, key_fork, recorded_base(home, key_fork), holder: "code").should eq(Burl::Fork::Retired::NotYours)
      end
    end
  end
end

# The root home recorded for a fork, as `Fork.retire!` reads it: what a phone that
# holds exactly that copy sends.
private def recorded_base(home : Burl::Database, copy_id : String) : String
  Burl::Merkle.hex(home.db.query_one("SELECT fork_root FROM published_copies WHERE copy_id = ?", copy_id, as: Bytes))
end
