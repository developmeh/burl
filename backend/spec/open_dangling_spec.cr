require "./spec_helper"
require "../src/burl/cli"

# Plan 281, OPENFAST: `Migrate.run`'s full `foreign_key_check` runs only
# when the migration wrote something, and `burl-backend stats` reports
# dangling references in the rest of the file.
#
# The fixture is a file written outside burl: a `links` row naming two
# notes that do not exist, put there through a plain SQLite handle, where
# foreign keys are off by default, as they are in the sqlite3 shell and
# during a replayed SQL export. burl's own connections could not write it.

private DANGLING_SRC = 900_001_i64
private DANGLING_DST = 900_002_i64

# Writes through a handle burl did not open: foreign keys off.
private def write_outside_burl(path : String, & : DB::Database ->) : Nil
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |raw|
    raw.scalar("PRAGMA foreign_keys").as(Int64).should eq(0)
    yield raw
  end
end

private def plant_dangling_link(raw : DB::Database) : Nil
  raw.exec "INSERT INTO links (src_id, dst_id, kind) VALUES (?, ?, 'ref')", DANGLING_SRC, DANGLING_DST
end

private def stats_json(path : String) : JSON::Any
  database = Burl::Database.open(path)
  begin
    io = IO::Memory.new
    Burl::CLI.render_stats(Burl::Stats.of(database), io)
    JSON.parse(io.to_s)
  ensure
    database.close
  end
end

describe "a file holding a dangling reference written outside burl" do
  it "opens, and stats names the table, the rows and the remedy" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      write_outside_burl(path) do |raw|
        plant_dangling_link(raw)
        # The fixture fired: SQLite itself sees the row as dangling.
        raw.query_all("PRAGMA foreign_key_check", as: {String, Int64?, String, Int64}).size.should eq(2)
      end

      # Before OPENFAST this open raised "migration left dangling
      # references": the check ran on every open, wrote or not.
      Burl::Database.open(path).close

      report = stats_json(path)["dangling_references"]
      # One row, though it breaks two keys (`src_id` and `dst_id`).
      report["count"].as_i64.should eq(1)
      report["references"].as_a.size.should eq(1)
      ref = report["references"][0]
      ref["table"].as_s.should eq("links")
      ref["parent"].as_s.should eq("notes")
      ref["rows"].as_i64.should eq(1)
      remedy = report["remedy"].as_s
      remedy.should contain("PRAGMA foreign_key_check")
      remedy.downcase.should_not contain("migration")
    end
  end

  it "is refused when the open's migration writes, as it always was" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      write_outside_burl(path) do |raw|
        plant_dangling_link(raw)
        # Lose the live root: the ladder rebuilds the tree, which writes,
        # so the check after it runs (`Migrate.invalidate_live_tree`).
        raw.exec "DELETE FROM merkle_roots WHERE name = ?", Burl::Merkle::LIVE_ROOT
      end

      refusal = expect_raises(Burl::Migrate::Error) { Burl::Database.open(path) }
      refusal.message.not_nil!.should contain("links row")
    end
  end
end

describe "a row whose keys point into two missing parents" do
  it "is listed under each parent, and counted once" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      write_outside_burl(path) do |raw|
        raw.exec "INSERT INTO note_files (note_id, file_id, filename) VALUES (?, ?, 'dangling.bin')", DANGLING_SRC, DANGLING_DST
      end
      report = stats_json(path)["dangling_references"]
      report["references"].as_a.map { |r| {r["table"].as_s, r["parent"].as_s, r["rows"].as_i64} }
        .should eq([{"note_files", "files", 1_i64}, {"note_files", "notes", 1_i64}])
      # One row, in two groups (burl-support, on OPENFAST).
      report["count"].as_i64.should eq(1)
    end
  end
end

describe "a file with no dangling reference (the control)" do
  it "reports none, and offers no remedy" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      report = stats_json(path)["dangling_references"]
      report["count"].as_i64.should eq(0)
      report["references"].as_a.should be_empty
      report["remedy"]?.should be_nil
    end
  end
end
