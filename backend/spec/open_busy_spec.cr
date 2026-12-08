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
    with_short_busy_timeout do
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

  # #578: a file not yet in WAL mode (a rollback-journal .burl, e.g. one
  # built with `sqlite3 f.burl < schema.sql`) fails earlier, in `connect`'s
  # switch to WAL, which sat outside the conversion above and escaped as
  # a bare SQLite3::Exception -- exit 1 and a crash report in burl-ui.
  #
  # Tagged `busy_wait` (BUSYWAIT, #382): the five seconds are
  # `Database.enter_wal_mode` retrying the WAL switch to its deadline,
  # which is `BUSY_TIMEOUT_MS` itself, not a connection's busy timeout, so
  # `with_short_busy_timeout` cannot shorten them.
  it "refuses with OpenBusy for a file still in a rollback journal mode", tags: "busy_wait" do
    path = File.tempname("burl-spec-delete-mode", ".burl")
    begin
      Burl::Database.create(path).close
      uri = "sqlite3://#{URI.encode_path(File.expand_path(path))}"
      DB.open(uri) { |db| db.exec "PRAGMA journal_mode=DELETE" }
      # The fixture fired: the file really is out of WAL before the lock.
      DB.open(uri) { |db| db.scalar("PRAGMA journal_mode").should eq("delete") }
      DB.open(uri) do |holder|
        holder.using_connection do |conn|
          conn.exec "BEGIN IMMEDIATE"
          refusal = expect_raises(Burl::Database::OpenBusy) { Burl::Database.open(path) }
          refusal.path.should eq(path)
          conn.exec "ROLLBACK"
        end
      end
      Burl::Database.open(path).close
    ensure
      {path, "#{path}-wal", "#{path}-shm", "#{path}-journal"}.each { |f| File.delete(f) if File.exists?(f) }
    end
  end
end
