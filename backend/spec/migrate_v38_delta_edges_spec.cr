require "./spec_helper"

# v38's `edge_copies` (plan 247, slice C, ADR-0063): new and empty, beside
# `object_edges`. Paul ruled delta edges ride v38 (2026-11-28), after master
# builds had already stamped files 38, so a file can read 38 and lack the
# table. Helpers are prefixed `v38d_`, since every backend spec shares one
# binary.

private def v38d_raw(path : String, & : DB::Database -> T) : T forall T
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

private def v38d_sql(db : DB::Database) : String?
  db.query_one?("SELECT sql FROM sqlite_schema WHERE name = 'edge_copies'", as: String)
end

# Every row of every table, as text, so "keeps every row" is one comparison.
private def v38d_rows(db : DB::Database) : Hash(String, Array(String))
  names = db.query_all("SELECT name FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite_%' " \
                       "AND name NOT LIKE 'notes_fts%' AND name <> 'edge_copies' ORDER BY name", as: String)
  names.to_h do |table|
    columns = db.query_all("SELECT name FROM pragma_table_info(?)", table, as: String)
    cells = columns.map { |c| "quote(\"#{c}\")" }.join(" || ',' || ")
    {table, db.query_all("SELECT #{cells} FROM \"#{table}\" ORDER BY 1", as: String)}
  end
end

# A file stamped 38 by a master build from before this slice: notes and a
# tree, and no `edge_copies`.
private def v38d_without_table(path : String) : Nil
  db = Burl::Database.create(path)
  notes = Burl::Notes.new(db.db)
  parent = notes.create(nil, "Kept", body: "one\ntwo")
  notes.create(parent.id, "Child", body: "three")
  db.save
  db.close
  v38d_raw(path) { |raw| raw.exec "DROP TABLE edge_copies" }
end

describe "Burl::Migrate v38 edge_copies (plan 247, slice C)" do
  # Predicted: a fresh file holds the table, empty, with the DDL
  # `EDGE_COPIES_DDL` spells, which is the text a migrated file must match.
  it "gives a fresh file the table, empty, with EDGE_COPIES_DDL's text" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        v38d_sql(db.db).should eq(Burl::Migrate::EDGE_COPIES_DDL)
        db.db.scalar("SELECT count(*) FROM edge_copies").as(Int64).should eq(0)
      ensure
        db.close
      end
    end
  end

  # Predicted: a v38 file without the table opens, gains it with a fresh
  # file's text, stays 38, keeps every row, and reads its notes as before.
  it "gives a v38 file that lacks the table one, and keeps every row" do
    with_scratch_path do |path|
      v38d_without_table(path)
      before = {} of String => Array(String)
      v38d_raw(path) do |raw|
        raw.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
        v38d_sql(raw).should be_nil
        before = v38d_rows(raw)
      end
      # The fixture fired: notes and a tree with edges are there to keep.
      before["notes"].size.should eq(2)
      before["object_edges"].size.should be > 0
      db = Burl::Database.open(path)
      begin
        v38d_sql(db.db).should eq(Burl::Migrate::EDGE_COPIES_DDL)
        db.db.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
        db.merkle.consistent?.should be_true
      ensure
        db.close
      end
      v38d_raw(path) { |raw| v38d_rows(raw).should eq(before) }
    end
  end

  # Predicted: once the table exists, migration finds nothing to do.
  it "changes nothing on a second open" do
    with_scratch_path do |path|
      v38d_without_table(path)
      Burl::Database.open(path).close
      second = Burl::Database.open(path)
      begin
        Burl::Migrate.run(second.db).should be_false
      ensure
        second.close
      end
    end
  end

  # Predicted: a delta's base row (`seq = -1`) with no `edge_copies` means
  # the table was lost. The open refuses, names the table, and leaves the
  # file as it was: no `edge_copies` created, every row unchanged.
  it "refuses a file whose delta rows lost their edge_copies, and changes nothing" do
    with_scratch_path do |path|
      v38d_without_table(path)
      before = {} of String => Array(String)
      v38d_raw(path) do |raw|
        parent = raw.query_one("SELECT parent_hash FROM object_edges LIMIT 1", as: Bytes)
        child = raw.query_one("SELECT child_hash FROM object_edges LIMIT 1", as: Bytes)
        raw.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, -1, ?)", parent, child
        before = v38d_rows(raw)
      end
      # The fixture fired: the file holds a base row and no table.
      before["object_edges"].any?(&.includes?(",-1,")).should be_true
      refusal = expect_raises(Burl::Migrate::Error) { Burl::Database.open(path) }
      refusal.message.not_nil!.should contain("edge_copies")
      v38d_raw(path) do |raw|
        v38d_sql(raw).should be_nil
        v38d_rows(raw).should eq(before)
      end
    end
  end
end
