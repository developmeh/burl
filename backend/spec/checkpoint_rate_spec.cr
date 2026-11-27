require "./spec_helper"

# Plan 247, CHECKPOINTRATE: every write names a checkpoint, and once a
# checkpoint is an hour old the cascade keeps the newest per wall-clock
# 10-minute bucket (burl-coordinator's ruling B, 2026-11-27).
# `Merkle#prune_checkpoints!` says why a tier and not a limit at write
# time; the drain examples at the bottom are that reason, measured.

private def checkpoint_count(db : Burl::Database) : Int64
  db.db.scalar("SELECT COUNT(*) FROM merkle_roots WHERE kind = 'checkpoint'").as(Int64)
end

# Moves every checkpoint `seconds` into the past, as if it were written
# that long ago.
private def backdate_checkpoints(db : Burl::Database, seconds : Int32) : Nil
  db.db.exec("UPDATE merkle_roots SET created_at = " \
             "strftime('%Y-%m-%dT%H:%M:%fZ', created_at, '-' || ? || ' seconds') " \
             "WHERE kind = 'checkpoint'", seconds)
end

# Puts every checkpoint at one instant `seconds` ago: one bucket, ties
# broken by the time-ordered name, as `#prune_checkpoints!` breaks them.
private def stack_checkpoints(db : Burl::Database, seconds : Int32) : Nil
  db.db.exec("UPDATE merkle_roots SET created_at = " \
             "strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-' || ? || ' seconds') " \
             "WHERE kind = 'checkpoint'", seconds)
end

# The production cascade, as `Database#save` and `#compact!` run it.
private def prune!(db : Burl::Database) : Int64
  db.merkle.prune_checkpoints!(Burl::Database::CHECKPOINT_DENSE_HOURS,
    Burl::Database::CHECKPOINT_DAILY_KEEP_DAYS, Burl::Database::CHECKPOINT_MONTHLY_KEEP_DAYS)
end

private def retirable(db : Burl::Database) : Int64
  db.retirable_checkpoints
end

private def titled(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |n| n.title == title }.not_nil!
end

# A fresh note, then `count` writes to it, each naming a checkpoint; the
# hashes in the order they were made. Checkpoints from before the first
# write are deleted, so only these are counted.
private def writes(db : Burl::Database, count : Int32) : Array(String)
  notes = Burl::Notes.new(db.db)
  note = notes.create(nil, "A", body: "0")
  db.db.exec("DELETE FROM merkle_roots WHERE kind = 'checkpoint'")
  Array.new(count) do |i|
    notes.set_body(note.id, "body #{i + 1}")
    db.merkle.root_hash
  end
end

describe "checkpoint rate (plan 247, CHECKPOINTRATE)" do
  it "thins after an hour, to one per 10 minutes" do
    Burl::Merkle::CHECKPOINT_THIN_AFTER_SECONDS.should eq(3600)
    Burl::Merkle::CHECKPOINT_BUCKET_SECONDS.should eq(600)
  end

  it "names a checkpoint for every write, and keeps them all for the first hour" do
    with_test_db do |db|
      writes(db, 100)
      checkpoint_count(db).should eq(100)
      retirable(db).should eq(0)
      prune!(db).should eq(0)
      checkpoint_count(db).should eq(100)
    end
  end

  it "leaves one checkpoint, the newest, for 100 writes in a minute once they are an hour old" do
    with_test_db do |db|
      made = writes(db, 100)
      stack_checkpoints(db, 3600 + 120)
      retirable(db).should eq(99)
      prune!(db).should eq(99)
      db.db.query_all("SELECT lower(hex(hash)) FROM merkle_roots WHERE kind = 'checkpoint'", as: String)
        .should eq([made.last])
    end
  end

  it "keeps both of two checkpoints a bucket apart" do
    with_test_db do |db|
      writes(db, 1)
      backdate_checkpoints(db, 600)
      notes = Burl::Notes.new(db.db)
      notes.set_body(titled(db, "A").id, "a bucket later")
      checkpoint_count(db).should eq(2)
      backdate_checkpoints(db, 7200)
      # The fixture fired: two buckets, both past the hour.
      db.db.scalar("SELECT COUNT(DISTINCT CAST(strftime('%s', created_at) AS INTEGER) / 600) " \
                   "FROM merkle_roots WHERE kind = 'checkpoint'").as(Int64).should eq(2)
      prune!(db).should eq(0)
      checkpoint_count(db).should eq(2)
    end
  end

  it "leaves a pin as it was" do
    with_test_db do |db|
      writes(db, 1)
      db.merkle.pin!("fork:rate-spec")
      before = db.db.query_one("SELECT lower(hex(hash)), created_at FROM merkle_roots WHERE name = 'fork:rate-spec'",
        as: {String, String})
      notes = Burl::Notes.new(db.db)
      20.times { |i| notes.set_body(titled(db, "A").id, "body #{i}") }
      stack_checkpoints(db, 7200)
      prune!(db).should eq(20)
      db.db.query_one("SELECT lower(hex(hash)), created_at FROM merkle_roots WHERE name = 'fork:rate-spec'",
        as: {String, String}).should eq(before)
    end
  end

  # The cascade past the dense window: three days of checkpoints every
  # 5 minutes thin to one per 10 minutes inside 48 h (past the first hour)
  # and to one per day past it, which is what the daily tier kept before.
  it "leaves the 48 h, daily and monthly cascade as it was" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "A", body: "0")
      db.db.exec("DELETE FROM merkle_roots WHERE kind = 'checkpoint'")
      864.times do |i|
        backdate_checkpoints(db, 300)
        notes.set_body(note.id, "five minutes #{i}")
      end
      checkpoint_count(db).should eq(864) # one per write, five minutes apart
      hour = db.db.scalar("SELECT COUNT(*) FROM merkle_roots WHERE kind = 'checkpoint' " \
                          "AND created_at > strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-3600 seconds')").as(Int64)
      newest_per_day_past_48h = db.db.query_all(<<-SQL, as: String)
        SELECT name FROM (
          SELECT name, ROW_NUMBER() OVER (PARTITION BY date(created_at) ORDER BY created_at DESC, name DESC) rn
          FROM merkle_roots WHERE kind = 'checkpoint'
            AND date(created_at) < date('now', '-48 hours')
        ) WHERE rn = 1 ORDER BY name
        SQL
      counted = retirable(db)
      prune!(db).should eq(counted)
      checkpoint_count(db).should eq(864 - counted)
      # The first hour is untouched.
      db.db.scalar("SELECT COUNT(*) FROM merkle_roots WHERE kind = 'checkpoint' " \
                   "AND created_at > strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-3600 seconds')").as(Int64)
        .should eq(hour)
      # Between the hour and 48 h, one per 10-minute bucket.
      db.db.query_one("SELECT COUNT(*), COUNT(DISTINCT CAST(strftime('%s', created_at) AS INTEGER) / 600) " \
                      "FROM merkle_roots WHERE kind = 'checkpoint' " \
                      "AND created_at <= strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-3600 seconds') " \
                      "AND created_at > strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-48 hours')", as: {Int64, Int64})
        .tap { |(rows, buckets)| rows.should eq(buckets); rows.should be > 250 }
      # Past 48 h, exactly the rows the daily tier kept before plan 247.
      db.db.query_all(<<-SQL, as: String).should eq(newest_per_day_past_48h)
        SELECT name FROM merkle_roots WHERE kind = 'checkpoint'
          AND date(created_at) < date('now', '-48 hours') ORDER BY name
        SQL
    end
  end

  # The ruling's reason. A `cp` carries no pin, so the drain's base is the
  # newest checkpoint both files hold. Within the hour every write's
  # checkpoint is still there, so the base is the tree the copy was made
  # from, and home's replaced line stays replaced. A write-time limit got
  # this wrong both ways: replacing the bucket's row was refused with
  # NoCommonRoot, and keeping its first write put "beta 0" back.
  it "drains a cp copy made and drained within the hour cleanly" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "alpha 0")
      notes.create(nil, "Beta", body: "beta 0")
      home.save
      with_scratch_path do |raw_path|
        File.copy(home.path, raw_path)
        home.db.scalar("SELECT COUNT(*) FROM merkle_roots WHERE kind = 'pin'").as(Int64)
          .should eq(0) # nothing but a checkpoint can be the base

        notes.set_body(titled(home, "Beta").id, "typed at home")
        home.save
        edit_copy(raw_path, "Alpha")

        result = home.import_from!(raw_path)
        result.conflict_count.should eq(0)
        titled(home, "Alpha").body.should eq("typed on the copy")
        titled(home, "Beta").body.should eq("typed at home")
      end
    end
  end

  # Past the hour, the copy's tree may have been thinned away at home, and
  # the drain merges on an older checkpoint, the one an earlier bucket
  # kept. That is what the daily tier already does to a copy older than
  # 48 h. It is stated here, not fixed (burl-coordinator, 2026-11-27):
  # the drain finds a base, and its result is the one the same copy gets
  # once the daily tier has thinned it instead. Measured on 2026-11-27,
  # that result keeps both of Alpha's lines ("alpha 1", then "typed on
  # the copy"), because to an older base both files changed Alpha.
  it "still finds a base for a cp copy drained after the hour's thinning, as the daily tier does" do
    hour = drain_after_thinning(earlier: 1200, age: 7200)
    day = drain_after_thinning(earlier: 86400, age: 3 * 86400)
    hour.should eq(day)
    hour[0].lines.last.should eq("typed on the copy")
    hour[1].lines.last.should eq("typed at home")
  end
end

# Alpha and Beta are made, then aged by `earlier` seconds into an older
# bucket (or day); Alpha is edited; the file is copied with `cp`; home
# edits Beta. Then both files age by `age` seconds alike, home is
# thinned, the copy edits Alpha, and the copy is drained home. Answers
# Alpha's and Beta's bodies after the drain. A base that is not found
# raises `NoCommonRoot` out of here.
private def drain_after_thinning(earlier : Int32, age : Int32) : {String, String}
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    notes.create(nil, "Alpha", body: "alpha 0")
    notes.create(nil, "Beta", body: "beta 0")
    home.save
    backdate_checkpoints(home, earlier)
    notes.set_body(titled(home, "Alpha").id, "alpha 1")
    home.save
    with_scratch_path do |raw_path|
      File.copy(home.path, raw_path)
      notes.set_body(titled(home, "Beta").id, "typed at home")
      home.save
      # Both files age alike: a voter must be byte-identical on both sides.
      backdate_checkpoints(home, age)
      with_db_at(raw_path) { |copy| backdate_checkpoints(copy, age) }
      before = checkpoint_count(home)
      prune!(home)
      checkpoint_count(home).should be < before # the fixture fired: home was thinned

      edit_copy(raw_path, "Alpha")
      home.import_from!(raw_path).nothing_to_do.should be_false
      return {titled(home, "Alpha").body, titled(home, "Beta").body}
    end
  end
  raise "unreachable"
end

private def with_db_at(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db
    db.save
  ensure
    db.close
  end
end

private def edit_copy(path : String, title : String) : Nil
  with_db_at(path) do |copy|
    Burl::Notes.new(copy.db).set_body(titled(copy, title).id, "typed on the copy")
  end
end
