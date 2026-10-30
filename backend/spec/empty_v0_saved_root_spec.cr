require "./spec_helper"

# A notebook with merkle tables and no live root, made through the
# migrations alone: a pre-merkle (v0) file with no notes in it. It opens
# with a live root, remembered as `#saved_root`. burl-ui's away keep
# (`app_replaced.cr`) diffs the saved root against the live root, and with
# no saved root a move before the first save keeps none of the window's
# edits (plan 285, the stranded-frames keep with no live root; burl-ff,
# KEEPEDITS pass).
#
# Read at compile time, as `migrate_spec.cr` reads the same file.
EMPTY_V0_SQL = {{ read_file("#{__DIR__}/fixtures/schema_v0.sql") }}

private def with_empty_v0(&)
  dir = File.tempname("burl-spec-empty-v0")
  Dir.mkdir_p(dir)
  begin
    path = File.join(dir, "v0.burl")
    replay_sql_script(EMPTY_V0_SQL, into: path)
    yield path
  ensure
    FileUtils.rm_rf(dir)
  end
end

# The changes since the saved root, as the away keep reads them.
private def unsaved_changes(db : Burl::Database) : Array(Burl::Merkle::Diff::Change)
  base = db.saved_root.should_not be_nil
  live = db.merkle.stored_root_hash.should_not be_nil
  Burl::Merkle::Diff.between_roots(db.merkle, base, db.merkle, live)
end

describe "an empty pre-merkle notebook" do
  it "opens with a live root, remembered as its saved root" do
    with_empty_v0 do |path|
      db = Burl::Database.open(path)
      begin
        db.db.scalar("SELECT count(*) FROM notes").should eq(0)
        root = db.merkle.stored_root_hash.should_not be_nil
        db.saved_root.should eq(root)
      ensure
        db.close
      end
    end
  end

  # The AC: edited, then moved, the edit is still readable through the
  # window's connection as an unsaved change, which is what the away keep
  # writes into the recovered folder.
  it "names a note made before any save as unsaved after a move" do
    with_empty_v0 do |path|
      db = Burl::Database.open(path)
      begin
        Burl::Notes.new(db.db).create(nil, "First", "typed before any save", format: "markdown")
        File.rename(path, "#{path}.away")
        changes = unsaved_changes(db)
        changes.map { |change| {change.kind, change.other.try(&.title)} }
          .should eq([{Burl::Merkle::Diff::Kind::Added, "First"}])
        db.merkle.body_of(changes.first.other.not_nil!).should eq("typed before any save")
      ensure
        db.close
      end
    end
  end

  # burl-ui opens through the held path: `.open_or_hold`, which upgrades
  # at once when the lock is free. Its hold asks `merkle_roots` before any
  # migration, so a v0 file reaches it already migrated by an ordinary
  # open: the CLI or burl-mcp, say. That open is closed with no note
  # made, so this is the file burl-ui is handed.
  it "has its saved root when burl-ui opens it after another program migrated it" do
    with_empty_v0 do |path|
      Burl::Database.open(path).close
      db = Burl::Database.open_or_hold(path)
      begin
        db.held?.should be_false
        Burl::Notes.new(db.db).create(nil, "First", "typed before any save", format: "markdown")
        unsaved_changes(db).map(&.other.try(&.title)).should eq(["First"])
      ensure
        db.close
      end
    end
  end

  # Only the first open writes: once the root is in the file, a reopen
  # finds nothing to migrate, as a file `.create` made does.
  it "is not migrated again on the next open" do
    with_empty_v0 do |path|
      Burl::Database.open(path).tap(&.migrated_at_open?.should(be_true)).close
      db = Burl::Database.open(path)
      begin
        db.migrated_at_open?.should be_false
      ensure
        db.close
      end
    end
  end
end
