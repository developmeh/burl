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
        Burl::Database.forget_last_busy_probe!
        held = Burl::Database.open_or_hold(path)
        # At once: `.open` would wait out BUSY_TIMEOUT_MS (5 s) here; the
        # probe that found it held could not wait (LOADBOUNDS-2).
        Burl::Database.last_busy_probe.should eq({Fiber.current, 0})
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
        Burl::Database.forget_last_busy_probe!
        held.upgrade_if_free!.should be_false
        Burl::Database.last_busy_probe.should eq({Fiber.current, 0})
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

  # lane-heldroot (plan 285's backlog): `.open` remembers what the file
  # holds as it opens, and `.open_or_hold` did not, so `#saved_root` and
  # `#saved_at` stayed nil until the first save. The away keep then saw
  # nothing committed since the open (BUG KEEPEDITS) and named no stranded
  # attachment (BUG STRANDATTACH). `.open_or_hold` is burl-ui's every
  # launch and every in-app Open, and its free-lock path upgrades too.
  it "remembers the file's saved root when it opens with the lock free" do
    with_test_db do |db|
      Burl::Notes.new(db.db).create(nil, "Kept")
      db.save
      root = db.merkle.stored_root_hash
      root.should_not be_nil
      opened = Burl::Database.open_or_hold(db.path)
      opened.held?.should be_false
      opened.saved_root.should eq(root)
      opened.saved_at.should_not be_nil
      opened.close
    end
  end

  # Remembered at the upgrade, not at the hold: a held window cannot
  # commit, so a root that moves between the two is the other program's
  # (the quitting burl's tail). This pins that the upgrade takes the root
  # the other program left, not the one the hold saw.
  it "remembers the saved root at the upgrade, after the other program's last commit" do
    with_test_db do |db|
      Burl::Notes.new(db.db).create(nil, "Kept")
      db.save
      at_hold = db.merkle.stored_root_hash
      path = db.path
      held : Burl::Database? = nil
      hold_lock(path) do
        held = Burl::Database.open_or_hold(path)
        held.not_nil!.held?.should be_true
        held.not_nil!.saved_root.should be_nil
        held.not_nil!.saved_at.should be_nil
      end
      # The other program commits after the hold and before the upgrade.
      Burl::Notes.new(db.db).create(nil, "The other program's tail")
      at_upgrade = db.merkle.stored_root_hash
      at_upgrade.should_not eq(at_hold)
      h = held.not_nil!
      h.upgrade_if_free!.should be_true
      h.saved_root.should eq(at_upgrade)
      h.saved_at.should_not be_nil
      h.close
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
        Burl::Database.forget_last_busy_probe!
        held = Burl::Database.open_or_hold(path)
        # No WAL switch while held: that switch is #578's five seconds.
        Burl::Database.last_busy_probe.should eq({Fiber.current, 0})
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

  # lane-heldmoved (plan 285's backlog, P1): `.write_lock_free?` answers
  # "free" when it cannot open the path, and a READWRITE open with no
  # CREATE cannot open a path nothing is at. So a held window whose
  # notebook was moved away tried to upgrade at its next probe. Measured
  # on 53b9474e: nothing was written, because SQLite refused the WAL
  # switch (`attempt to write a readonly database`) and the commit hook
  # refused the migration's COMMIT (`constraint failed`). But neither is
  # `SQLITE_BUSY`, so `#upgrade_if_free!` raised, and burl-ui's frame
  # loop rescues no `SQLite3::Exception`. Each example below raises there
  # without the guard; its asserts pin that nothing was written.
  it "stays held when its notebook was moved away while it waited" do
    path = File.tempname("burl-spec-held-moved", ".burl")
    moved = "#{path}.away"
    begin
      Burl::Database.create(path).close
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") { |d| d.exec "PRAGMA journal_mode=DELETE" }
      journal_mode(path).should eq("delete")
      held : Burl::Database? = nil
      hold_lock(path) do
        held = Burl::Database.open_or_hold(path)
        held.not_nil!.held?.should be_true
        File.rename(path, moved)
      end
      held = held.not_nil!
      held.path_empty?.should be_true
      held.upgrade_if_free!.should be_false
      held.held?.should be_true
      # Nothing was written: no WAL was made where the file used to be
      # (read before the close, which would delete one), and the moved
      # file is still out of WAL.
      File.exists?("#{path}-wal").should be_false
      held.close
      journal_mode(moved).should eq("delete")
    ensure
      cleanup(path)
      cleanup(moved)
    end
  end

  # The common case, a file already in WAL: the upgrade has no switch to
  # refuse, so it must be the guard that keeps the window held.
  it "stays held when its notebook, already in WAL, was moved away while it waited" do
    path = File.tempname("burl-spec-held-moved-wal", ".burl")
    moved = "#{path}.away"
    begin
      Burl::Database.create(path).close
      journal_mode(path).should eq("wal")
      held : Burl::Database? = nil
      hold_lock(path) do
        held = Burl::Database.open_or_hold(path)
        held.not_nil!.held?.should be_true
        File.rename(path, moved)
      end
      held = held.not_nil!
      held.path_empty?.should be_true
      wal = "#{path}-wal"
      before = File.exists?(wal) ? File.size(wal) : -1_i64
      held.upgrade_if_free!.should be_false
      held.held?.should be_true
      (File.exists?(wal) ? File.size(wal) : -1_i64).should eq(before)
      held.close
    ensure
      cleanup(path)
      cleanup(moved)
    end
  end

  # The same defect with another file renamed onto the path: the probe
  # asked the stranger's lock, and the upgrade's WAL switch named its WAL
  # after the stranger.
  it "stays held when another file was renamed onto its path while it waited" do
    path = File.tempname("burl-spec-held-replaced", ".burl")
    stranger = File.tempname("burl-spec-held-stranger", ".burl")
    begin
      Burl::Database.create(path).close
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") { |d| d.exec "PRAGMA journal_mode=DELETE" }
      Burl::Database.create(stranger).close
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(stranger))}") { |d| d.exec "PRAGMA journal_mode=DELETE" }
      journal_mode(path).should eq("delete")
      journal_mode(stranger).should eq("delete")
      stranger_bytes = File.read(stranger).to_slice.dup
      held : Burl::Database? = nil
      hold_lock(path) do
        held = Burl::Database.open_or_hold(path)
        held.not_nil!.held?.should be_true
        File.rename(stranger, path)
      end
      held = held.not_nil!
      held.path_empty?.should be_false
      held.upgrade_if_free!.should be_false
      held.held?.should be_true
      File.exists?("#{path}-wal").should be_false
      # The stranger is untouched, before the close and after it; read as
      # bytes, before anything opens it with SQLite.
      File.read(path).to_slice.should eq(stranger_bytes)
      held.close
      File.read(path).to_slice.should eq(stranger_bytes)
      journal_mode(path).should eq("delete")
    ensure
      cleanup(path)
      cleanup(stranger)
    end
  end

  # The control, the same case with the notebook still at its path: it
  # upgrades, and the WAL switch lands in the file.
  it "upgrades when its notebook is still at its path (the control)" do
    path = File.tempname("burl-spec-held-moved", ".burl")
    begin
      Burl::Database.create(path).close
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") { |d| d.exec "PRAGMA journal_mode=DELETE" }
      journal_mode(path).should eq("delete")
      held : Burl::Database? = nil
      hold_lock(path) do
        held = Burl::Database.open_or_hold(path)
        held.not_nil!.held?.should be_true
      end
      held = held.not_nil!
      held.path_empty?.should be_false
      held.upgrade_if_free!.should be_true
      held.held?.should be_false
      held.close
      journal_mode(path).should eq("wal")
    ensure
      cleanup(path)
    end
  end

  it "waits and refuses, as .open does, for a held file behind this build" do
    with_short_busy_timeout do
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
  end

  it "refuses a held file behind this build at once, with no wait, when asked not to wait" do
    # Plan note 284 slice 4: an open made from a window already on screen
    # must not freeze it for BUSY_TIMEOUT_MS.
    with_test_db do |db|
      path = db.path
      db.db.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION - 1}"
      hold_lock(path) do
        Burl::Database.forget_last_busy_probe!
        expect_raises(Burl::Database::HeldBehind) do
          Burl::Database.open_or_hold(path, wait_when_behind: false)
        end
        Burl::Database.last_busy_probe.should eq({Fiber.current, 0})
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
