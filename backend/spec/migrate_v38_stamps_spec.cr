require "./spec_helper"

# v38's third table pair (plan 1857, ADR-0062, design F): `stamps` and
# `stamp_removals`, new, empty, outside the hash, and carried by a drain as
# identity tables keyed on a stamp's own id and on a lineage. Nothing writes
# them yet. Helpers are prefixed `v38s_`, since every backend spec shares one
# binary.

private def v38s_raw(path : String, & : DB::Database -> T) : T forall T
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

# A v37 file: a fresh one with all four of v38's tables taken back out.
private def v38s_downgrade!(path : String) : Nil
  v38s_raw(path) do |raw|
    raw.exec "DROP TABLE stamp_removals"
    raw.exec "DROP TABLE stamps"
    raw.exec "DROP TABLE recipe_runs"
    raw.exec "DROP TABLE key_revocations"
    raw.exec "PRAGMA user_version = 37"
  end
end

private def v38s_sql(db : DB::Database, name : String) : String
  db.scalar("SELECT sql FROM sqlite_schema WHERE name = ?", name).as(String)
end

private def v38s_stamp(db : DB::Database, id : String, lineage : String, at : String, x : Int32 = 0) : Nil
  db.exec "INSERT INTO stamps (stable_id, lineage, note_stable_id, shader, animation, x, y, at) " \
          "VALUES (?, ?, 'n', 'drift', 'once', ?, 0, ?)", id, lineage, x, at
end

describe "Burl::Migrate v38 stamps (plan 1857, ADR-0062)" do
  # Predicted: opening a v37 file creates both tables and the stamps index,
  # empty, and stamps 38; each stored text is a fresh file's and
  # IDENTITY_DDL's (the indexes are STAMPS_INDEXES'), which is what a drain
  # compares; the ordinary migration spec holds the rest.
  it "creates stamps and stamp_removals on a v37 file with the text a fresh file has" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      v38s_downgrade!(path)
      db = Burl::Database.open(path)
      begin
        db.db.scalar("SELECT count(*) FROM stamps").as(Int64).should eq(0)
        db.db.scalar("SELECT count(*) FROM stamp_removals").as(Int64).should eq(0)
        db.db.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
        with_scratch_path do |fresh_path|
          fresh = Burl::Database.create(fresh_path)
          begin
            {"stamps", "stamp_removals", "stamps_note_idx"}.each do |name|
              v38s_sql(db.db, name).should eq(v38s_sql(fresh.db, name))
            end
            v38s_sql(fresh.db, "stamps").should eq(Burl::Migrate::IDENTITY_DDL["stamps"])
            v38s_sql(fresh.db, "stamp_removals").should eq(Burl::Migrate::IDENTITY_DDL["stamp_removals"])
            Burl::Migrate::STAMPS_INDEXES.each_value do |sql|
              fresh.db.scalar("SELECT count(*) FROM sqlite_schema WHERE sql = ?", sql).as(Int64).should eq(1)
            end
          ensure
            fresh.close
          end
        end
      ensure
        db.close
      end
    end
  end

  # Predicted: a stamp's animation is once or perpetual; a placement offset
  # or size out of range is refused; one row per stable id.
  it "keeps one row per stamp, a known animation and sane placement" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        v38s_stamp(db.db, "s1", "L1", "2026-11-26T10:00")
        expect_raises(Exception, /UNIQUE|PRIMARY/) { v38s_stamp(db.db, "s1", "L1", "x") }
        expect_raises(Exception, /CHECK/) do
          db.db.exec "INSERT INTO stamps (stable_id, lineage, note_stable_id, shader, animation, x, y, at) " \
                     "VALUES ('s2', 'L2', 'n', 'drift', 'twice', 0, 0, 'x')"
        end
        expect_raises(Exception, /CHECK/) do
          db.db.exec "INSERT INTO stamps (stable_id, lineage, note_stable_id, shader, animation, x, y, at) " \
                     "VALUES ('s5', 'L5', 'n', 'drift', 'once', -1, 0, 'x')"
        end
        expect_raises(Exception, /CHECK/) do
          db.db.exec "INSERT INTO stamps (stable_id, lineage, note_stable_id, shader, animation, x, y, at) " \
                     "VALUES ('s3', 'L3', 'n', 'drift', 'once', 0, -1, 'x')"
        end
        expect_raises(Exception, /CHECK/) do
          db.db.exec "INSERT INTO stamps (stable_id, lineage, note_stable_id, shader, animation, x, y, size_cells, at) " \
                     "VALUES ('s4', 'L4', 'n', 'drift', 'once', 0, 0, 0, 'x')"
        end
        db.db.exec "INSERT INTO stamp_removals (lineage, at) VALUES ('L1', 'x')"
        expect_raises(Exception, /UNIQUE|PRIMARY/) { db.db.exec "INSERT INTO stamp_removals (lineage, at) VALUES ('L1', 'y')" }
        db.db.scalar("SELECT count(*) FROM stamps").as(Int64).should eq(1)
      ensure
        db.close
      end
    end
  end

  # Predicted: a sticker's picture is a 64-character hash or nothing, and its
  # caption is 1 to 60 characters or nothing.
  it "checks a sticker's image hash and caption" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        insert = "INSERT INTO stamps (stable_id, lineage, note_stable_id, shader, animation, x, y, image_hash, caption, at) " \
                 "VALUES (?, ?, 'n', 'drift', 'once', 0, 0, ?, ?, 'x')"
        db.db.exec insert, "s1", "L1", "ab" * 32, "ship it"
        db.db.exec insert, "s2", "L2", nil, nil
        expect_raises(Exception, /CHECK/) { db.db.exec insert, "s3", "L3", "abc", nil }
        expect_raises(Exception, /CHECK/) { db.db.exec insert, "s4", "L4", nil, "" }
        expect_raises(Exception, /CHECK/) { db.db.exec insert, "s5", "L5", nil, "x" * 61 }
        db.db.scalar("SELECT count(*) FROM stamps").as(Int64).should eq(2)
      ensure
        db.close
      end
    end
  end

  # Predicted: a copy whose only difference is a stamp row drains it into
  # home, whatever its tree says; the same stamp id with another `at` is the
  # row home already holds; a second row of the same lineage at another
  # spot is a second row; a removal row drains and stays one row per
  # lineage.
  it "carries stamps and removals across a drain by their keys" do
    with_test_db do |home|
      Burl::Notes.new(home.db).create(nil, "N", body: "one")
      home.save
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        v38s_stamp(copy.db, "s1", "L1", "2026-11-26T10:00")
        copy.save
        copy.close
        home.import_from!(copy_path)
        home.db.scalar("SELECT count(*) FROM stamps").as(Int64).should eq(1)
        # The same stamp again with another clock: the row home holds.
        copy = Burl::Database.open(copy_path)
        copy.db.exec "UPDATE stamps SET at = '2026-11-26T11:00'"
        # A move: the same lineage at another spot, its own id.
        v38s_stamp(copy.db, "s2", "L1", "2026-11-26T11:00", 44)
        copy.db.exec "INSERT INTO stamp_removals (lineage, at) VALUES ('L9', '2026-11-26T11:00')"
        copy.save
        copy.close
        home.import_from!(copy_path)
        home.db.scalar("SELECT count(*) FROM stamps").as(Int64).should eq(2)
        home.db.scalar("SELECT at FROM stamps WHERE stable_id = 's1'").as(String).should eq("2026-11-26T10:00")
        home.db.scalar("SELECT count(*) FROM stamp_removals").as(Int64).should eq(1)
        # Once more: nothing new lands.
        home.import_from!(copy_path)
        home.db.scalar("SELECT count(*) FROM stamps").as(Int64).should eq(2)
        home.db.scalar("SELECT count(*) FROM stamp_removals").as(Int64).should eq(1)
      end
    end
  end

  # The keys are named, so that a stamp is not keyed on every column but
  # `at` (the default for an identity table without an entry).
  it "names a key for each stamp table" do
    Burl::Migrate::IDENTITY_KEYS["stamps"].should eq(%w[stable_id])
    Burl::Migrate::IDENTITY_KEYS["stamp_removals"].should eq(%w[lineage])
  end
end

describe "Burl::Migrate v38 stamps indexes (plan 1857)" do
  # Predicted: `#to_v32` creates every IDENTITY_DDL table in an older file,
  # so a file can hold `stamps` and lack its indexes. Opening it gives the
  # indexes back, with the text a fresh file has, and a second open changes
  # nothing.
  it "gives a file that holds the tables and not the indexes its indexes" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      v38s_raw(path) do |raw|
        raw.exec "DROP INDEX stamps_note_idx"
        raw.exec "DROP INDEX sqlar_content_hash_idx"
        raw.exec "PRAGMA user_version = 37"
      end
      db = Burl::Database.open(path)
      begin
        Burl::Migrate::STAMPS_INDEXES.each do |name, sql|
          db.db.scalar("SELECT sql FROM sqlite_schema WHERE type = 'index' AND name = ?", name).as(String).should eq(sql)
        end
        db.db.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
      ensure
        db.close
      end
    end
  end
end
