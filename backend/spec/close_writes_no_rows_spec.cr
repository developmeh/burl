require "./spec_helper"

# Plan 284's backlog, "an old server's close-time save is not rechecked"
# (lane-mcpwrite, 2026-11-05), closed by burl-coordinator's ruling
# (2026-11-20): `Database#close` does not save and writes no rows, so
# there is no close-time write to recheck. This pins that.
#
# The instrument is `PRAGMA data_version` on an observer connection held
# open across the close: it moves when any other connection commits, so
# a close that wrote a row would move it. A checkpoint does not move it,
# and that is the point. SQLite's checkpoint-on-close copies committed
# WAL frames into the file -- a newer build's own committed pages
# included -- and writes nothing of this build's, so it is
# format-neutral. Skipping it when the file is from the future
# (`SQLITE_DBCONFIG_NO_CKPT_ON_CLOSE`) was considered and rejected: it
# would leave the `.burl` not self-contained (ADR-0010) until that newer
# build next ran.
private def cwr_data_version(observer : DB::Database) : Int64
  observer.scalar("PRAGMA data_version").as(Int64)
end

private def with_closing_notebook(&)
  path = File.tempname("cwr", ".burl")
  db = Burl::Database.create(path)
  Burl::Notes.new(db.db).create(nil, "Written before the close", body: "one")
  db.save
  observer = DB.open("sqlite3://#{path}")
  begin
    yield db, observer, path
  ensure
    observer.close
    File.delete(path) if File.exists?(path)
  end
end

describe "closing a notebook (plan 284's close-time item)" do
  it "commits nothing: an observer's data_version does not move" do
    with_closing_notebook do |db, observer, _|
      before = cwr_data_version(observer)
      db.close
      cwr_data_version(observer).should eq(before)
    end
  end

  # The case the item was about: another process moved the file past
  # this build while it was open. The close still commits nothing, and
  # leaves the newer format as it found it.
  it "commits nothing and keeps the newer format when another process moved the file past this build" do
    with_closing_notebook do |db, observer, _|
      newer = Burl::Migrate::CURRENT_VERSION + 1
      observer.exec "PRAGMA user_version = #{newer}"
      before = cwr_data_version(observer)
      db.close
      cwr_data_version(observer).should eq(before)
      observer.scalar("PRAGMA user_version").as(Int64).should eq(newer)
    end
  end

  # The control: the instrument sees a commit by the closing pool, so a
  # close that wrote would be caught.
  it "sees a commit by the same pool, so the instrument can fail" do
    with_closing_notebook do |db, observer, _|
      before = cwr_data_version(observer)
      Burl::Notes.new(db.db).create(nil, "Written by the pool")
      cwr_data_version(observer).should_not eq(before)
      db.close
    end
  end
end
