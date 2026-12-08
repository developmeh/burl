require "./spec_helper"

# burl-ui opens every notebook through `Database.open_or_hold`: at launch
# (`ui.cr`) with the default wait, and from Open and Open recent
# (`app.cr`) with `wait_when_behind: false`. Its hold reads the file
# before any migration, so a pre-merkle (v0) notebook, which has no
# object store yet, has to be readable there as "no tree", or the launch
# dies on an exception `ui.cr` does not rescue (plan 285, V0OPEN).
#
# Read at compile time, as `migrate_spec.cr` reads the same file.
V0_OPEN_SQL = {{ read_file("#{__DIR__}/fixtures/schema_v0.sql") }}

private def with_v0_notebook(&)
  dir = File.tempname("burl-spec-v0-open")
  Dir.mkdir_p(dir)
  begin
    path = File.join(dir, "v0.burl")
    replay_sql_script(V0_OPEN_SQL, into: path)
    DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |db|
      db.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (1, NULL, 1.0, 'Welcome', 'Written before the merkle tables.')"
    end
    yield path
  ensure
    FileUtils.rm_rf(dir)
  end
end

describe "a pre-merkle notebook opened the way burl-ui opens one" do
  it "is migrated and writable at launch when nothing else holds it" do
    with_v0_notebook do |path|
      db = Burl::Database.open_or_hold(path)
      begin
        db.held?.should be_false
        db.migrated_at_open?.should be_true
        db.db.scalar("PRAGMA user_version").should eq(Burl::Migrate::CURRENT_VERSION)
        notes = Burl::Notes.new(db.db)
        welcome = notes.find(1).should_not be_nil
        welcome.title.should eq("Welcome")
        notes.set_body(1, "edited after the migration")
        notes.find(1).not_nil!.body.should eq("edited after the migration")
      ensure
        db.close
      end
    end
  end

  # Open and Open recent from a running window: another program holds the
  # lock, so the file cannot be migrated, and `HeldBehind` is what the
  # window reports.
  it "is refused as held behind from Open while another program writes it" do
    with_v0_notebook do |path|
      holding_the_write_lock(path) do
        expect_raises(Burl::Database::HeldBehind) do
          Burl::Database.open_or_hold(path, wait_when_behind: false)
        end
      end
    end
  end

  # The launch waits instead, for the busy timeout, and then raises
  # `OpenBusy`, which `ui.cr` answers with its "is busy" lines and exit
  # 75.
  #
  # Tagged `busy_wait` (BUSYWAIT, #382): the wait is `Database.enter_wal_mode`
  # retrying the WAL switch to its `BUSY_TIMEOUT_MS` deadline, which
  # `with_short_busy_timeout` cannot shorten, and it is what this tests.
  it "waits and then reports busy at launch while another program writes it", tags: "busy_wait" do
    with_v0_notebook do |path|
      holding_the_write_lock(path) do
        expect_raises(Burl::Database::OpenBusy) do
          Burl::Database.open_or_hold(path)
        end
      end
    end
  end
end

# A file with some of the three merkle tables and not all: `to_v3`
# creates them together, so this shape is damaged or from a schema this
# build does not know. Made by dropping `note_hashes` from a current
# file, the one way to build it, since no migration leaves it.
private def with_note_hashes_dropped(&)
  dir = File.tempname("burl-spec-partial-merkle")
  Dir.mkdir_p(dir)
  begin
    path = File.join(dir, "partial.burl")
    created = Burl::Database.create(path)
    Burl::Notes.new(created.db).create(nil, "Kept", "written before the drop", format: "markdown")
    created.save
    created.close
    DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") { |db| db.exec "DROP TABLE note_hashes" }
    yield path
  ensure
    FileUtils.rm_rf(dir)
  end
end

describe "a notebook with only some of the merkle tables, opened the way burl-ui opens one" do
  # Held, nothing may write it, so an unknown shape counts as written by
  # a newer burl and its writes are refused (burl-support P1).
  it "is held as from a newer burl while another program writes it" do
    with_note_hashes_dropped do |path|
      holding_the_write_lock(path) do
        db = Burl::Database.open_or_hold(path, wait_when_behind: false)
        begin
          db.held?.should be_true
          Burl::SchemaKnowledge.from_the_future?(db.db).should be_true
        ensure
          db.close
        end
      end
    end
  end

  # Free, the upgrade's migration recreates the missing table and the
  # rebuild repairs the tree, so the window is writable.
  it "is repaired and writable at launch when nothing else holds it" do
    with_note_hashes_dropped do |path|
      db = Burl::Database.open_or_hold(path)
      begin
        db.held?.should be_false
        Burl::SchemaKnowledge.from_the_future?(db.db).should be_false
        notes = Burl::Notes.new(db.db)
        id = notes.all.find! { |note| note.title == "Kept" }.id
        notes.set_body(id, "edited after the repair")
        notes.find(id).not_nil!.body.should eq("edited after the repair")
      ensure
        db.close
      end
    end
  end
end
