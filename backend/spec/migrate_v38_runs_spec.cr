require "./spec_helper"

# v38's second table (plan 430 slice 6, ADR-0061): `recipe_runs`, one row per
# run of one occurrence of a scheduled recipe. New, empty, outside the hash,
# and carried by a drain as an identity table keyed on (recipe, occurrence,
# device). Helpers are prefixed `v38r_`, since every backend spec shares one
# binary.

private def v38r_raw(path : String, & : DB::Database -> T) : T forall T
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

# A v37 file: a fresh one with both of v38's tables taken back out.
private def v38r_downgrade!(path : String) : Nil
  v38r_raw(path) do |raw|
    raw.exec "DROP TABLE recipe_runs"
    raw.exec "DROP TABLE key_revocations"
    raw.exec "PRAGMA user_version = 37"
  end
end

private def v38r_ddl(db : DB::Database) : String
  db.scalar("SELECT sql FROM sqlite_schema WHERE name = 'recipe_runs'").as(String)
end

private def v38r_run(db : DB::Database, device : String, detail : String, ran_at : String) : Nil
  db.exec "INSERT INTO recipe_runs (recipe_stable_id, scheduled_for, device, outcome, ran_at, recipe_hash, detail) " \
          "VALUES ('rid', '2026-11-26T07:00', ?, 'ran', ?, x'01', ?)", device, ran_at, detail
end

describe "Burl::Migrate v38 recipe_runs (plan 430 slice 6)" do
  # Predicted: opening a v37 file creates the table empty and stamps 38; the
  # DDL a migrated file stores is a fresh file's and IDENTITY_DDL's, which is
  # what a drain compares; a second open changes nothing.
  it "creates recipe_runs on a v37 file, empty, with the DDL a fresh file has" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      v38r_downgrade!(path)
      db = Burl::Database.open(path)
      begin
        db.db.scalar("SELECT count(*) FROM recipe_runs").as(Int64).should eq(0)
        db.db.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
        with_scratch_path do |fresh_path|
          fresh = Burl::Database.create(fresh_path)
          begin
            v38r_ddl(db.db).should eq(v38r_ddl(fresh.db))
            v38r_ddl(fresh.db).should eq(Burl::Migrate::IDENTITY_DDL["recipe_runs"])
          ensure
            fresh.close
          end
        end
      ensure
        db.close
      end
    end
  end

  # Predicted: an outcome other than ran, skipped or failed is refused; a
  # second row for the same (recipe, occurrence, device) is refused; the same
  # occurrence on another device is allowed.
  it "keeps one row per recipe, occurrence and device, and a known outcome" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        v38r_run(db.db, "d1", "{}", "2026-11-26T07:00")
        expect_raises(Exception, /UNIQUE|PRIMARY/) { v38r_run(db.db, "d1", "{}", "x") }
        v38r_run(db.db, "d2", "{}", "2026-11-26T07:03")
        expect_raises(Exception, /CHECK/) do
          db.db.exec "INSERT INTO recipe_runs (recipe_stable_id, scheduled_for, device, outcome, ran_at, recipe_hash) " \
                     "VALUES ('rid', '2026-11-27T07:00', 'd1', 'maybe', 'x', x'01')"
        end
        db.db.scalar("SELECT count(*) FROM recipe_runs").as(Int64).should eq(2)
      ensure
        db.close
      end
    end
  end

  # Predicted (measured at c44882b2f for an identity table, now for this
  # one): a copy whose only difference is a run row drains it into home,
  # whatever its tree says; a second machine's row for the same occurrence
  # is a second row; the same device's row with a different detail and
  # ran_at is the row home already holds, so still one.
  it "carries a run row across a drain by its key" do
    with_test_db do |home|
      Burl::Notes.new(home.db).create(nil, "N", body: "one")
      home.save
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        v38r_run(copy.db, "d2", %({"written": 0}), "2026-11-26T07:03")
        copy.save
        copy.close
        # Predicted: the preview and the result COUNT the run row, and
        # neither says "nothing to do" while it lands; the drain after it
        # has nothing left, and says so.
        report = Burl::Import.report(home, copy_path)
        report.nothing_to_do.should be_false
        report.empty?.should be_false
        report.runs.should eq(1)
        report.runs_line.should eq("1 run record(s)")
        result = home.import_from!(copy_path)
        result.nothing_to_do.should be_false
        result.runs_carried.should eq(1)
        home.db.scalar("SELECT count(*) FROM recipe_runs").as(Int64).should eq(1)
        again = home.import_from!(copy_path)
        again.nothing_to_do.should be_true
        again.runs_carried.should eq(0)
        Burl::Import.report(home, copy_path).runs_line.should be_nil
        # Home's own run of the same occurrence is another device's row.
        v38r_run(home.db, "d1", %({"written": 2}), "2026-11-26T07:00")
        # The same device again, differing in detail and ran_at: one row.
        copy = Burl::Database.open(copy_path)
        copy.db.exec "UPDATE recipe_runs SET detail = '{\"written\": 9}', ran_at = '2026-11-26T08:00'"
        copy.save
        copy.close
        home.import_from!(copy_path)
        home.db.scalar("SELECT count(*) FROM recipe_runs").as(Int64).should eq(2)
        home.db.scalar("SELECT detail FROM recipe_runs WHERE device = 'd2'").as(String).should eq(%({"written": 0}))
      end
    end
  end
end
