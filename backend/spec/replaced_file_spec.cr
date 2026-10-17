require "./spec_helper"

# A running window keeps writing after its notebook is replaced on disk
# (plan 285 backlog, A1 on note 632). A sync tool, git or a file manager
# renames another file Y onto the open notebook X's path. Nothing written
# through this `Database` after that may reach Y.
#
# Two routes reach Y, and each example below is one of them (measured on
# master 3edaf64b, lane-replaced's probe):
#
# - **The shared WAL.** SQLite names `-wal` and `-shm` after the path, so
#   X's own connection goes on writing frames into the WAL that anything
#   opening Y reads as Y's. One write, then a checkpoint by any opener of
#   Y, left Y holding X's notes and missing its own.
# - **A new connection.** crystal-db opens each new connection by path,
#   so a grown pool has one on Y, and a write or a `#save` through it
#   lands in Y directly.
#
# So every write is refused once the path names a different file, on
# every connection, not only on new ones.

# Opens X with one note, saved, then renames a second notebook Y (one
# note, `y-own`) onto X's path. Yields the window's database and Y's
# bytes as they were the moment the rename landed.
private def with_replaced_notebook(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      Burl::Notes.new(db.db).create(nil, "x-before")
      db.save
      other = "#{path}.y"
      y = Burl::Database.create(other)
      Burl::Notes.new(y.db).create(nil, "y-own")
      y.close
      File.rename(other, path)
      yield db, File.read(path).to_slice.dup
    ensure
      db.close
      FileUtils.rm_rf("#{path}.y")
    end
  end
end

# What the WAL beside the path holds, in bytes: 0 when absent.
private def wal_bytes(path : String) : Int64
  wal = "#{path}-wal"
  File.exists?(wal) ? File.size(wal).to_i64 : 0_i64
end

# Y's note titles, read after the window has closed, by a fresh open.
private def titles_after_close(path : String) : Array(String)
  reader = Burl::Database.open_reader(path, checkpoint_on_close: false)
  begin
    reader.db.query_all("SELECT title FROM notes ORDER BY title", as: String)
  ensure
    reader.close
  end
end

# Did `block` raise a refusal? Any SQLite3 exception counts here; the
# class each route raises is asserted where it is named.
private def refused?(&) : Bool
  yield
  false
rescue SQLite3::Exception
  true
end

describe "a notebook replaced on disk" do
  it "refuses a write through the original connection, so nothing reaches the shared WAL" do
    with_replaced_notebook do |db, y_bytes|
      wal_bytes(db.path).should eq(0)
      db.db.pool.stats.open_connections.should eq(1)

      expect_raises(Burl::ReplacedRefused) { Burl::Notes.new(db.db).create(nil, "x-after") }
      db.replaced?.should be_true
      wal_bytes(db.path).should eq(0)
      File.read(db.path).to_slice.should eq(y_bytes)
    end
  end

  it "refuses a raw write that no WriteTransaction guards" do
    with_replaced_notebook do |db, y_bytes|
      refused? { db.db.exec("UPDATE notes SET title = 'renamed-by-x'") }.should be_true
      wal_bytes(db.path).should eq(0)
      File.read(db.path).to_slice.should eq(y_bytes)
    end
  end

  # The pool never grows onto the replacement, so no write or save can go
  # through a connection there.
  it "refuses a new connection on the replacement, then writes and a save" do
    with_replaced_notebook do |db, _y_bytes|
      old_conn = db.db.pool.checkout
      begin
        expect_raises(Burl::ReplacedRefused) { db.db.pool.checkout }
        db.db.pool.stats.open_connections.should eq(1)
      ensure
        db.db.pool.release(old_conn)
      end
      refused? { Burl::Notes.new(db.db).create(nil, "x-after") }.should be_true
      refused? { db.save }.should be_true
      path = db.path
      db.close
      titles_after_close(path).should eq(["y-own"])
    end
  end

  it "refuses #save and #compact! on the original connection" do
    with_replaced_notebook do |db, y_bytes|
      expect_raises(Burl::ReplacedRefused) { db.save }
      expect_raises(Burl::ReplacedRefused) { db.compact! }
      File.read(db.path).to_slice.should eq(y_bytes)
    end
  end

  it "stays refused after the replacement moves away again, until a reopen" do
    with_replaced_notebook do |db, _y_bytes|
      refused? { Burl::Notes.new(db.db).create(nil, "x-after") }.should be_true
      File.rename(db.path, "#{db.path}.y")
      refused? { Burl::Notes.new(db.db).create(nil, "x-later") }.should be_true
    end
  end

  # The no-standing cases: the refusal must not fire on a file nobody
  # replaced, nor on a rename away that leaves nothing at the path.
  it "writes and saves normally when nothing was replaced" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        refused? { Burl::Notes.new(db.db).create(nil, "kept") }.should be_false
        refused? { db.save }.should be_false
        db.replaced?.should be_false
      ensure
        db.close
      end
      titles_after_close(path).should eq(["kept"])
    end
  end

  it "does not count a rename away, with nothing at the path, as replaced" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        File.rename(path, "#{path}.away")
        # Refused while away, but not as replaced (lane-awaysave: the
        # commit would land in the old path's WAL).
        expect_raises(Burl::PathEmptyRefused) { Burl::Notes.new(db.db).create(nil, "while-away") }
        db.replaced?.should be_false
        File.rename("#{path}.away", path)
        db.replaced?.should be_false
        refused? { Burl::Notes.new(db.db).create(nil, "back") }.should be_false
        refused? { db.save }.should be_false
      ensure
        db.close
      end
      titles_after_close(path).should eq(["back"])
    end
  end
end

# A1b (plan 285, BUG note 666): frames this handle committed BEFORE the
# replacement still sit in `<path>-wal`, which is named after the path,
# so the replacement's first opener reads them as its own. When the
# replacement is seen, `Database#replaced?` empties them into the
# original file through its own connection (`#save_original!`).
private def with_unsaved_write_then_replaced(save_first : Bool, &)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      Burl::Notes.new(db.db).create(nil, "x-unsaved")
      db.save if save_first
      other = "#{path}.y"
      y = Burl::Database.create(other)
      Burl::Notes.new(y.db).create(nil, "y-own")
      y.close
      File.rename(other, path)
      yield db, path
    ensure
      db.close
      FileUtils.rm_rf("#{path}.y")
    end
  end
end

# What an opener of the replacement sees, opened while the window is
# still open -- the person reopening from the footer.
private def titles_seen_by_an_opener(path : String) : Array(String)
  opener = Burl::Database.open(path)
  begin
    opener.db.query_all("SELECT title FROM notes ORDER BY title", as: String)
  ensure
    opener.close
  end
end

describe "a notebook replaced on disk with writes not yet saved" do
  it "empties them into the original, so the replacement's opener sees only its own notes" do
    with_unsaved_write_then_replaced(save_first: false) do |db, path|
      wal_bytes(path).should be > 0 # the unsaved frames are there
      db.replaced?.should be_true
      db.final_save.should eq(Burl::Database::FinalSave::Saved)
      wal_bytes(path).should eq(0)
      titles_seen_by_an_opener(path).should eq(["y-own"])
    end
  end

  it "leaves the replacement as it was when the window had saved first" do
    with_unsaved_write_then_replaced(save_first: true) do |db, path|
      db.replaced?.should be_true
      titles_seen_by_an_opener(path).should eq(["y-own"])
    end
  end

  # The pool asked to grow onto the replacement: the new connection is
  # closed and refused. A connection that has read opens `<path>-wal`,
  # which holds the original's unsaved frames, and a plain close then
  # checkpoints them into the replacement. No step burl sets reads before
  # the held-key step, so a reading step is installed to run first
  # (`WriteAudit.install`'s block does), and counted. Then the final save
  # runs, as when nothing had tried to grow the pool.
  it "closes a refused connection without checkpointing into the replacement, and still saves" do
    with_unsaved_write_then_replaced(save_first: false) do |db, path|
      reads = 0
      Burl::WriteAudit.install(db.db) do |conn|
        conn.scalar("SELECT count(*) FROM notes")
        reads += 1
      end
      y_bytes = File.read(path).to_slice.dup
      unsaved = wal_bytes(path)
      unsaved.should be > 0
      reads_before = reads
      held = db.db.pool.checkout
      begin
        expect_raises(Burl::ReplacedRefused) { db.db.pool.checkout }
      ensure
        db.db.pool.release(held)
      end
      reads.should eq(reads_before + 1) # the refused connection read first
      File.read(path).to_slice.should eq(y_bytes)
      wal_bytes(path).should eq(unsaved)
      db.replaced?.should be_true
      db.final_save.should eq(Burl::Database::FinalSave::Saved)
      titles_seen_by_an_opener(path).should eq(["y-own"])
    end
  end

  # The pool closed before the replacement is noticed: no connection is
  # on the original to save through, and a new one would be refused.
  it "saves nothing when the pool has no connection left" do
    with_unsaved_write_then_replaced(save_first: false) do |db, path|
      unsaved = wal_bytes(path)
      unsaved.should be > 0
      db.db.close
      db.replaced?.should be_true
      db.final_save.should eq(Burl::Database::FinalSave::NoConnection)
      wal_bytes(path).should eq(unsaved)
    end
  end
end

# The commit hook runs inside SQLite's commit, holding the connection's
# mutex, so it only compares the path's file against the one opened and
# sets a flag (burl-fb's ruling on burl-ff's pre-pass, 2026-10-17). The
# rest -- letting the held key go under `@@held_mutex`, the final save --
# waits for the next `#replaced?` outside SQLite.
describe "a replacement first seen by the commit hook" do
  it "refuses the write and lets the key go only on the next #replaced?" do
    with_replaced_notebook do |db, y_bytes|
      refused? { db.db.exec("UPDATE notes SET title = 'renamed-by-x'") }.should be_true
      db.holding?.should be_true # the hook took no lock to let it go
      db.replaced?.should be_true
      db.holding?.should be_false
      File.read(db.path).to_slice.should eq(y_bytes)
    end
  end
end

# Everything the final save reads and writes runs on the one connection
# whose file was checked: a connection on the replacement would
# checkpoint the original's frames INTO the replacement and truncate the
# original to the replacement's size (burl-ff's pass, burl-fb's ruling).
# A spec cannot make the pool hand out a new connection mid-save, so it
# hands the step a connection on the replacement, which is what that
# would be.
class Burl::Database
  def write_original_on_for_spec(conn : DB::Connection) : FinalSave
    write_original_on(conn)
  end
end

describe "the final save's writes" do
  it "do nothing on a connection to a file that is not the one opened" do
    with_unsaved_write_then_replaced(save_first: false) do |db, path|
      y_bytes = File.read(path).to_slice.dup
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}?max_pool_size=1") do |y|
        outcome = y.using_connection { |conn| db.write_original_on_for_spec(conn) }
        File.read(path).to_slice.should eq(y_bytes)
        wal_bytes(path).should be > 0 # the original's frames were not checkpointed anywhere
        outcome.should eq(Burl::Database::FinalSave::MixedPool)
      end
    end
  end
end

# Reads after a replacement come from the original file X, the one the
# window opened (BUG note 666's backlog, burl-ff's A1 pre-pass). crystal-db
# opens every new connection by path, so a pool that grows after the
# rename gets a connection on Y; and with one idle connection kept, a
# release can retire X's and leave only Y's. Either way the window would
# show a mix of the two files. X has one note, `x-before`; Y has `y-own`.
private def titles_through(db : Burl::Database) : Array(String)
  db.db.query_all("SELECT title FROM notes ORDER BY title", as: String)
end

# What a read shows, or "refused": a refusal shows nothing from Y.
private def titles_or_refused(&) : Array(String) | String
  yield
rescue Burl::ReplacedRefused
  "refused"
end

describe "reads from a notebook replaced on disk" do
  it "never come from the replacement when the pool grows after the replacement is seen" do
    with_replaced_notebook do |db, _y_bytes|
      db.replaced?.should be_true
      held = db.db.pool.checkout
      grown = begin
        titles_or_refused { titles_through(db) }
      ensure
        db.db.pool.release(held)
      end
      grown.should_not eq(["y-own"])
      titles_through(db).should eq(["x-before"])
      grown.should eq("refused")
      db.db.pool.stats.open_connections.should eq(1)
    end
  end

  # The pool grows before anything asked `#replaced?`, and the release
  # order is the one that retires X's connection: the surplus is closed,
  # and the first one back is kept.
  it "never come from the replacement when the original's connection would be retired" do
    with_replaced_notebook do |db, _y_bytes|
      held = db.db.pool.checkout
      grown = begin
        titles_or_refused do
          db.db.pool.checkout.tap { |conn| db.db.pool.release(conn) }
          "grew"
        end
      ensure
        db.db.pool.release(held)
      end
      titles_through(db).should eq(["x-before"])
      grown.should eq("refused")
      db.replaced?.should be_true
    end
  end

  # The no-standing case: a pool on a file nobody replaced still grows.
  it "still grows the pool when nothing was replaced" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        Burl::Notes.new(db.db).create(nil, "kept")
        held = db.db.pool.checkout
        begin
          titles_through(db).should eq(["kept"])
          db.db.pool.stats.open_connections.should eq(2)
        ensure
          db.db.pool.release(held)
        end
        db.replaced?.should be_false
      ensure
        db.close
      end
    end
  end
end

# F4 on BUG note 666: crystal-sqlite3 opens every connection with
# `CREATE`, so a pool that grew while nothing was at the path made an
# empty file there. The held-key step then refused that file as a
# stranger, so a notebook moved away and back stayed read-only, and a
# move left an empty file behind at the old path.
describe "a pool that grows while nothing is at the notebook's path" do
  it "creates no file there, and works again once the notebook is back" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        Burl::Notes.new(db.db).create(nil, "kept")
        db.save
        File.rename(path, "#{path}.away")
        held = db.db.pool.checkout
        grew = begin
          titles_through(db)
          "grew"
        rescue ex
          ex.class.name
        ensure
          db.db.pool.release(held)
        end
        File.exists?(path).should be_false
        grew.should eq("Burl::PathEmptyRefused")
        db.replaced?.should be_false

        File.rename("#{path}.away", path)
        held = db.db.pool.checkout
        begin
          titles_through(db).should eq(["kept"])
          db.db.pool.stats.open_connections.should eq(2)
        ensure
          db.db.pool.release(held)
        end
        db.replaced?.should be_false
        refused? { Burl::Notes.new(db.db).create(nil, "after") }.should be_false
        refused? { db.save }.should be_false
      ensure
        db.close
        FileUtils.rm_rf("#{path}.away")
      end
      titles_after_close(path).should eq(["after", "kept"])
    end
  end
end

# lane-awaysave, on BUG note 666's backlog: a notebook moved away is still
# open, and SQLite keeps writing through the descriptors it holds. The
# main file's follows the move; `<path>-wal` is the old path's, so a commit
# landed there and the moved file never had it, and `#save` then raised
# `NotFoundError`, which no rescue in the window catches.
describe "a notebook that is not at its path" do
  it "refuses a write and a save, puts nothing in the old path's WAL, and takes both once it is back" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        Burl::Notes.new(db.db).create(nil, "kept")
        db.save
        wal_bytes(path).should eq(0)
        File.rename(path, "#{path}.away")

        expect_raises(Burl::PathEmptyRefused) { Burl::Notes.new(db.db).create(nil, "while away") }
        # A raw write never passes `WriteTransaction`; the commit hook
        # refuses it.
        # Counted as away, not as replaced, so a caller that reads the count
        # can tell a transient move from a replacement (W3).
        hook_refusals = db.commits_refused
        away_refusals = db.commits_refused_away
        refused? { db.db.exec("UPDATE notes SET title = 'raw while away' WHERE title = 'kept'") }.should be_true
        db.commits_refused_away.should eq(away_refusals + 1)
        db.commits_refused.should eq(hook_refusals)
        expect_raises(Burl::PathEmptyRefused) { db.save }
        wal_bytes(path).should eq(0)
        File.exists?(path).should be_false
        db.replaced?.should be_false

        File.rename("#{path}.away", path)
        refused? { Burl::Notes.new(db.db).create(nil, "after") }.should be_false
        refused? { db.save }.should be_false
      ensure
        db.close
        FileUtils.rm_rf("#{path}.away")
      end
      titles_after_close(path).should eq(["after", "kept"])
    end
  end

  it "refuses a save of a notebook deleted from its path" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        Burl::Notes.new(db.db).create(nil, "kept")
        db.save
        File.delete(path)
        expect_raises(Burl::PathEmptyRefused) { db.save }
        expect_raises(Burl::PathEmptyRefused) { db.compact! }
        File.exists?(path).should be_false
      ensure
        db.close
      end
    end
  end
end
