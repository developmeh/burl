require "./spec_helper"

# A second burl launched while the first is still compacting on its way
# out (2026-09-26): every `Database.open` takes the write lock
# (`Migrate.run` begins `BEGIN IMMEDIATE`), waits `BUSY_TIMEOUT_MS`, and
# used to raise a bare "database is locked" that burl-ui did not handle.
# It is a refusal now, typed, so ui.cr can say so and exit.
#
# Five seconds of wall clock, because the busy timeout is the thing under
# test and it is not a parameter of `.open`.
describe "Database.open against a write lock held elsewhere" do
  it "refuses with OpenBusy, naming the path, and opens once the lock is gone" do
    with_test_db do |db|
      path = db.path
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |holder|
        holder.using_connection do |conn|
          conn.exec "BEGIN IMMEDIATE"
          refusal = expect_raises(Burl::Database::OpenBusy) { Burl::Database.open(path) }
          refusal.path.should eq(path)
          refusal.code.should eq(5)
          conn.exec "ROLLBACK"
        end
      end
      # The positive control: the same open, with nobody holding the lock.
      Burl::Database.open(path).close
    end
  end
end
