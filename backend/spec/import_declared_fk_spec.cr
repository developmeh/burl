require "./spec_helper"

# Plan 280 backlog (burl-support2, 2026-11-19): a source's declared
# foreign keys were not checked. A drain trusts the source's
# `PRAGMA foreign_key_check`, which checks only the keys a table declares,
# and the schema check reports only what is extra. So a source with a
# REFERENCES clause dropped passed both while holding rows whose parent
# exists nowhere. lane-drainscope closed it for `object_edges` alone; this
# closes it for every reference `schema.sql` declares.

# A copy of home with an edit of its own, closed, beside an open home.
private def with_fork_that_wrote(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo")
      home.save
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        Burl::Notes.new(copy.db).create(nil, "Planted", body: "after the fork")
      ensure
        copy.save
        copy.close
      end
      yield home, copy_path
    end
  end
end

private def with_raw(path : String, &)
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

# The copy put back to schema 32, the format Paul's Mac is at: v33's three
# changes undone, as `guidance_repair_spec.cr` and `schema_v33_spec.cr` do.
private def to_v32!(path : String) : Nil
  with_raw(path) do |raw|
    raw.exec "DROP TABLE merge_conflicts"
    raw.exec Burl::Migrate::MERGE_CONFLICTS_V31
    raw.exec Burl::Migrate::MERGE_CONFLICTS_ONE_PER_CELL
    raw.exec "ALTER TABLE shortcuts DROP COLUMN origin"
    raw.exec "ALTER TABLE imports DROP COLUMN skipped_attachments"
    raw.exec "ALTER TABLE imports DROP COLUMN carried_attachments"
    raw.exec "PRAGMA user_version = 32"
    raw.exec "PRAGMA wal_checkpoint(TRUNCATE)"
  end
end

private def titles(db : Burl::Database) : Array(String)
  Burl::Notes.new(db.db).all.map(&.title).sort
end

describe "a drain checks every reference a source's schema declares (plan 280 backlog)" do
  it "drains an intact copy" do
    with_fork_that_wrote do |home, copy_path|
      home.import_from!(copy_path)
      titles(home).should contain("Planted")
    end
  end

  # The older-format arm (burl-coordinator): a source is migrated before
  # it is checked, and an honest older file migrated declares exactly
  # today's references (measured 2026-11-20 on v0, v6 and a real v34
  # notebook), so it is not refused.
  it "drains an intact copy at an older format, as Paul's Mac sends one" do
    with_fork_that_wrote do |home, copy_path|
      to_v32!(copy_path)
      with_raw(copy_path) { |raw| raw.scalar("PRAGMA user_version").should eq(32) }
      home.import_from!(copy_path)
      titles(home).should contain("Planted")
    end
  end

  it "refuses a copy whose shortcuts table no longer declares its note, naming the reference, and drains nothing" do
    with_fork_that_wrote do |home, copy_path|
      with_raw(copy_path) do |raw|
        raw.exec "PRAGMA foreign_keys = OFF"
        ddl = raw.query_one("SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'shortcuts'", as: String)
        bare = ddl.sub(/\bshortcuts\b/, "shortcuts_bare").gsub(/\s+REFERENCES\s+notes\s*\([^)]*\)(\s+ON\s+DELETE\s+\w+(\s+\w+)?)?/i, "")
        raw.exec bare
        raw.exec "INSERT INTO shortcuts_bare SELECT * FROM shortcuts"
        raw.exec "DROP TABLE shortcuts"
        raw.exec "ALTER TABLE shortcuts_bare RENAME TO shortcuts"
        raw.exec "INSERT INTO shortcuts (note_id, filename, external_path) VALUES (999999, 'orphan.bin', '/nowhere/orphan.bin')"
        # The fixture fired: the key is gone, the orphan is in, and the
        # check a drain relies on sees nothing wrong.
        raw.query_all("SELECT \"table\" FROM pragma_foreign_key_list('shortcuts')", as: String).should be_empty
        raw.query_one("SELECT count(*) FROM pragma_foreign_key_check", as: Int64).should eq(0)
      end
      before = titles(home)
      expect_raises(Burl::Import::Refused, /does not declare 1 reference this build's does \(shortcuts: note_id -> notes\(id\)\)/) do
        home.import_from!(copy_path)
      end
      titles(home).should eq(before)
    end
  end

  # Fix B (Paul's "keep refusing", plan 280): the edge refusal stays as it
  # was, words and all, ahead of this check.
  it "still refuses an object_edges without its parent key in that check's own words" do
    with_fork_that_wrote do |home, copy_path|
      with_raw(copy_path) do |raw|
        raw.exec "PRAGMA foreign_keys = OFF"
        raw.exec <<-SQL
          CREATE TABLE object_edges_bare (
              parent_hash BLOB NOT NULL,
              seq         INTEGER NOT NULL,
              child_hash  BLOB NOT NULL,
              PRIMARY KEY (parent_hash, seq)
          ) STRICT, WITHOUT ROWID
          SQL
        raw.exec "INSERT INTO object_edges_bare SELECT parent_hash, seq, child_hash FROM object_edges"
        raw.exec "DROP TABLE object_edges"
        raw.exec "ALTER TABLE object_edges_bare RENAME TO object_edges"
      end
      expect_raises(Burl::Import::Refused, /object_edges table does not declare its parent_hash/) do
        home.import_from!(copy_path)
      end
    end
  end
end
