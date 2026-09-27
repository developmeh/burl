require "./spec_helper"

# Open 360 (note 257's R1c and R2, measured on note 262): a launch that
# meets a write lock held elsewhere opens READ-ONLY at once, and becomes
# writable in place when the lock frees.
#
# The holder is a second pool on the same file with `BEGIN IMMEDIATE`
# open, which is exactly what a quitting burl's compaction and a
# `sqlite3` session both hold. SQLite honours it between connections in
# one process as it does between processes.
private def hold_lock(path : String, &)
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |holder|
    holder.using_connection do |conn|
      conn.exec "BEGIN IMMEDIATE"
      begin
        yield
      ensure
        conn.exec "ROLLBACK"
      end
    end
  end
end

private def cleanup(path : String) : Nil
  {path, "#{path}-wal", "#{path}-shm", "#{path}-journal"}.each { |f| File.delete(f) if File.exists?(f) }
end

private def journal_mode(path : String) : String
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |db|
    db.scalar("PRAGMA journal_mode").as(String)
  end
end

describe "Database.open_or_hold" do
  it "opens read-only at once while another connection holds the write lock, then upgrades in place" do
    with_test_db do |db|
      Burl::Notes.new(db.db).create(nil, "Kept")
      path = db.path
      held : Burl::Database? = nil
      hold_lock(path) do
        started = Time.instant
        held = Burl::Database.open_or_hold(path)
        # At once: `.open` would wait out BUSY_TIMEOUT_MS (5 s) here.
        (Time.instant - started).should be < 1.second
        held.held?.should be_true

        notes = Burl::Notes.new(held.db)
        notes.all.map(&.title).should contain("Kept")

        # The chokepoint every gesture reaches, and the two file rewrites
        # `query_only` cannot see.
        expect_raises(Burl::HeldElsewhereRefused) { notes.create(nil, "Refused") }
        expect_raises(Burl::HeldElsewhereRefused) { held.save }
        expect_raises(Burl::HeldElsewhereRefused) { held.compact! }
        # The belt under them: a raw write that bypasses both is refused
        # by SQLite, not merely by burl.
        expect_raises(SQLite3::Exception, /readonly/) { held.db.exec "UPDATE notes SET title = 'raw'" }

        # A probe while the lock is still held answers at once and changes
        # nothing -- the frame must never block on it.
        started = Time.instant
        held.upgrade_if_free!.should be_false
        (Time.instant - started).should be < 500.milliseconds
        held.held?.should be_true
      end

      # The lock is gone: the same pool, writable, without a reopen.
      held = held.not_nil!
      pool = held.db
      held.upgrade_if_free!.should be_true
      held.db.should be(pool)
      held.held?.should be_false
      Burl::Notes.new(held.db).create(nil, "Written after")
      held.save
      Burl::Notes.new(held.db).all.map(&.title).should contain("Written after")
      held.close
    end
  end

  it "opens writable at once when nobody holds the lock (the control)" do
    with_test_db do |db|
      database = Burl::Database.open_or_hold(db.path)
      database.held?.should be_false
      Burl::Notes.new(database.db).create(nil, "Writable")
      database.close
    end
  end

  it "does not upgrade while a connection is checked out, so none is left read-only" do
    # `#setup_connection` re-runs its hook over IDLE connections only. A
    # connection out during the upgrade would keep `query_only=1` and fail
    # a write long after (the seat's finding, read off ce79132a).
    with_test_db do |db|
      path = db.path
      held : Burl::Database? = nil
      taken = nil
      hold_lock(path) do
        held = Burl::Database.open_or_hold(path)
        taken = held.not_nil!.db.checkout
      end
      held = held.not_nil!
      taken = taken.not_nil!
      # The lock is free, and the upgrade still declines: one is out.
      held.upgrade_if_free!.should be_false
      held.held?.should be_true
      taken.release
      held.upgrade_if_free!.should be_true
      # The connection that was out is the idle one now, and writable.
      held.db.using_connection do |conn|
        conn.should be(taken)
        conn.scalar("PRAGMA query_only").should eq(0)
      end
      Burl::Notes.new(held.db).create(nil, "Written on the connection that was out")
      held.close
    end
  end

  it "keeps WriteAudit armed through the held open and the upgrade" do
    # `DB::Database#setup_connection` replaces the hook. Installed beside
    # WriteAudit's rather than composed with it, `query_only` would
    # silently disarm the audit for the rest of this pool's life.
    with_test_db do |db|
      # A row for the raw UPDATE to touch: on an empty table it writes
      # nothing, the hook never fires, and "no violations" would be true
      # of an armed pool and a disarmed one alike.
      Burl::Notes.new(db.db).create(nil, "Touched")
      # The fixture fires on an ordinarily opened pool.
      Burl::WriteAudit.watching { db.db.exec "UPDATE notes SET title = title" }
        .map(&.table).should contain("notes")

      path = db.path
      held : Burl::Database? = nil
      hold_lock(path) { held = Burl::Database.open_or_hold(path) }
      held = held.not_nil!
      held.upgrade_if_free!.should be_true
      violations = Burl::WriteAudit.watching { held.db.exec "UPDATE notes SET title = title" }
      violations.map(&.table).should contain("notes")
      held.close
    end
  end

  it "reads a rollback-journal file under a held lock, and switches it to WAL at the upgrade" do
    path = File.tempname("burl-spec-held-delete", ".burl")
    begin
      Burl::Database.create(path).close
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") { |d| d.exec "PRAGMA journal_mode=DELETE" }
      # The fixture fired: out of WAL before the lock is taken.
      journal_mode(path).should eq("delete")
      held : Burl::Database? = nil
      hold_lock(path) do
        started = Time.instant
        held = Burl::Database.open_or_hold(path)
        # No WAL switch while held: that switch is #578's five seconds.
        (Time.instant - started).should be < 1.second
        held.held?.should be_true
        Burl::Notes.new(held.db).all
        held.db.scalar("PRAGMA journal_mode").should eq("delete")
      end
      held = held.not_nil!
      held.upgrade_if_free!.should be_true
      held.db.scalar("PRAGMA journal_mode").should eq("wal")
      held.close
    ensure
      cleanup(path)
    end
  end

  it "waits and refuses, as .open does, for a held file behind this build" do
    # A held pool cannot migrate, so it does not try to read a schema
    # older than this build's queries.
    with_test_db do |db|
      path = db.path
      db.db.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION - 1}"
      hold_lock(path) do
        expect_raises(Burl::Database::OpenBusy) { Burl::Database.open_or_hold(path) }
      end
      # Unheld, the same file opens and is migrated as ever.
      database = Burl::Database.open_or_hold(path)
      database.held?.should be_false
      database.db.scalar("PRAGMA user_version").should eq(Burl::Migrate::CURRENT_VERSION)
      database.close
    end
  end

  it "refuses a held file behind this build at once, with no wait, when asked not to wait" do
    # Plan note 284 slice 4: an open made from a window already on screen
    # must not freeze it for BUSY_TIMEOUT_MS.
    with_test_db do |db|
      path = db.path
      db.db.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION - 1}"
      hold_lock(path) do
        started = Time.instant
        expect_raises(Burl::Database::HeldBehind) do
          Burl::Database.open_or_hold(path, wait_when_behind: false)
        end
        (Time.instant - started).should be < 1.second
      end
      # The flag changes only what a HELD file does: unheld, the same file
      # opens and migrates as ever.
      database = Burl::Database.open_or_hold(path, wait_when_behind: false)
      database.held?.should be_false
      database.db.scalar("PRAGMA user_version").should eq(Burl::Migrate::CURRENT_VERSION)
      database.close
    end
  end

  it "still opens a held file of this build read-only when asked not to wait" do
    with_test_db do |db|
      path = db.path
      hold_lock(path) do
        held = Burl::Database.open_or_hold(path, wait_when_behind: false)
        held.held?.should be_true
        held.close
      end
    end
  end
end
