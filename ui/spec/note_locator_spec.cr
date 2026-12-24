require "./spec_helper"
require "../src/burl_ui/note_locator"
require "../src/burl_ui/hold_lock"
require "../src/burl_ui/note_ref"

# #520: a `burl://note/<stable_id>` link that no running burl took is
# looked for in the recent notebooks. These are the person's own files,
# so what is asserted is the answer AND that asking left nothing behind.
private def with_notebook(&)
  directory = File.tempname("note-locator-spec", "")
  Dir.mkdir_p(directory)
  path = File.join(directory, "book.burl")
  db = Burl::Database.create(path)
  note = Burl::Notes.new(db.db).create(nil, "Held here")
  stable_id = db.db.query_one("SELECT stable_id FROM notes WHERE id = ?", note.id, as: String)
  db.save
  db.close
  begin
    yield path, stable_id, directory
  ensure
    FileUtils.rm_rf(directory)
  end
end

# A file's mtime and ctime, each as {seconds, nanoseconds}.
private def stat_times(path : String) : { {Int64, Int64}, {Int64, Int64} }
  LibC.stat(path, out stat).should eq(0)
  {% if flag?(:darwin) %}
    { {stat.st_mtimespec.tv_sec.to_i64, stat.st_mtimespec.tv_nsec.to_i64},
     {stat.st_ctimespec.tv_sec.to_i64, stat.st_ctimespec.tv_nsec.to_i64} }
  {% else %}
    { {stat.st_mtim.tv_sec.to_i64, stat.st_mtim.tv_nsec.to_i64},
     {stat.st_ctim.tv_sec.to_i64, stat.st_ctim.tv_nsec.to_i64} }
  {% end %}
end

describe Burl::UI::NoteLocator do
  # Both arms, so neither can be a constant.
  it "answers yes for a note the notebook holds and no for one it does not" do
    with_notebook do |path, stable_id, _dir|
      Burl::UI::NoteLocator.holds?(path, stable_id).should be_true
      Burl::UI::NoteLocator.holds?(path, "f" * 32).should be_false
    end
  end

  it "finds the first notebook in the list that holds it" do
    with_notebook do |first, _other_id, _d1|
      with_notebook do |second, stable_id, _d2|
        Burl::UI::NoteLocator.find([first, second], stable_id).should eq(second)
        Burl::UI::NoteLocator.find([first], stable_id).should be_nil
      end
    end
  end

  # No sibling left behind and not a byte of the notebook changed -- for
  # a notebook with an empty -wal, the immutable-only case. One with a
  # non-empty -wal is read `mode=ro` first, which does touch -shm; see
  # `NoteLocator.read_modes`.
  #
  # **Weaker than it looks, and measured to be:** a plain read-write open
  # of this file passes it too, because SQLite removes its own -wal and
  # -shm when the last connection closes and a SELECT writes nothing. So
  # this holds the outcome, not the flags. What only the flags buy --
  # no locks taken, no checkpoint while another process holds the file --
  # has no single-process witness; the example below is the one that a
  # writable open (it CREATES a missing path) does turn red.
  it "leaves the notebook and its directory exactly as they were" do
    with_notebook do |path, stable_id, dir|
      before = Dir.children(dir).sort
      bytes = File.read(path)
      mtime = File.info(path).modification_time
      Burl::UI::NoteLocator.holds?(path, stable_id).should be_true
      Dir.children(dir).sort.should eq(before)
      File.read(path).should eq(bytes)
      File.info(path).modification_time.should eq(mtime)
    end
  end

  # A burl that was killed, or a writer that still has the file open,
  # leaves committed rows in the -wal that the main file does not have
  # yet. Found end to end: a notebook whose ids had been rewritten and
  # then SIGTERMed was reported as holding its OLD ids, so a link opened
  # the wrong notebook and landed nowhere. The writer is held open here
  # so its WAL cannot be checkpointed away on close.
  it "sees a note that so far exists only in the notebook's -wal" do
    with_notebook do |path, _stable_id, _dir|
      writer = DB.open("sqlite3:#{path}?wal_autocheckpoint=0")
      begin
        writer.exec("UPDATE notes SET stable_id = ?", "a" * 32)
        File.size("#{path}-wal").should be > 0 # the premise, not the finding
        Burl::UI::NoteLocator.holds?(path, "a" * 32).should be_true
      ensure
        writer.close
      end
    end
  end

  # The seat, on N2: `mode=ro` on a crashed WAL database has to build the
  # WAL index, so in a directory it cannot write it fails outright -- and
  # a notebook on read-only media then looked like it held nothing. The
  # immutable fallback answers from the main file instead: stale, but an
  # answer.
  #
  # The crash is made by copying the main file and its -wal (no -shm)
  # while a writer holds them: the copy is what a killed burl leaves.
  it "still answers, from the main file, for a crashed notebook in a directory it cannot write" do
    with_notebook do |path, stable_id, dir|
      writer = DB.open("sqlite3:#{path}?wal_autocheckpoint=0")
      crashed_dir = File.join(dir, "readonly")
      Dir.mkdir(crashed_dir)
      copy = File.join(crashed_dir, "book.burl")
      begin
        writer.exec("UPDATE notes SET stable_id = ?", "a" * 32)
        File.copy(path, copy)
        File.copy("#{path}-wal", "#{copy}-wal")
      ensure
        writer.close
      end
      File.size("#{copy}-wal").should be > 0 # the premise: a crashed WAL
      File.chmod(crashed_dir, 0o555)
      begin
        # Only meaningful where the directory really is unwritable; root
        # would write it anyway and this would test nothing.
        File.writable?(crashed_dir).should be_false
        # The main file still names the old id: answered, from there.
        Burl::UI::NoteLocator.holds?(copy, stable_id).should be_true
        # And nothing was created beside it.
        Dir.children(crashed_dir).sort.should eq(["book.burl", "book.burl-wal"])
      ensure
        File.chmod(crashed_dir, 0o755)
      end
    end
  end

  # A notebook replaced on disk (plan 285, BUG 666): another file moved
  # onto the path of a crashed one leaves the crashed one's -wal beside
  # it, and `mode=ro` reads that WAL's frames over the new file's pages.
  # Measured with sqlite3 on 2026-10-17: the read returned the OLD
  # notebook's rows. The -wal was last written before the file now at
  # the path arrived, so it is skipped and the file is read on its own.
  #
  # The control is the same crashed copy before the replacement, whose
  # -wal is read: its WAL-only id is found.
  it "reads a notebook moved onto a crashed one's path without the -wal it left" do
    with_notebook do |path, _stable_id, dir|
      writer = DB.open("sqlite3:#{path}?wal_autocheckpoint=0")
      crashed_dir = File.join(dir, "crashed")
      Dir.mkdir(crashed_dir)
      copy = File.join(crashed_dir, "book.burl")
      begin
        writer.exec("UPDATE notes SET stable_id = ?", "a" * 32)
        # Main file first, then its -wal, as a crashed burl leaves them: the
        # -wal is the newer, which is what makes this copy a control.
        File.copy(path, copy)
        File.copy("#{path}-wal", "#{copy}-wal")
      ensure
        writer.close
      end
      File.size("#{copy}-wal").should be > 0 # the premise: a crashed WAL
      Burl::UI::NoteLocator.holds?(copy, "a" * 32).should be_true

      with_notebook do |other, other_id, _d2|
        # Past the clock's tick, so the rename's ctime is later than the
        # -wal's last write by more than the filesystem's resolution.
        sleep 50.milliseconds
        File.rename(other, copy)
        File.size("#{copy}-wal").should be > 0 # the old -wal is still there
        Burl::UI::NoteLocator.holds?(copy, other_id).should be_true
        Burl::UI::NoteLocator.holds?(copy, "a" * 32).should be_false
      end
    end
  end

  # burl's own save is a `wal_checkpoint(TRUNCATE)`, and with one reader
  # still in a transaction it backfills only part of the -wal. A backfill
  # copies a page's newest frame only if that frame is at or before the
  # reader's mark, so a page written before the reader began and never
  # after is copied: the main file is written after the -wal's last
  # append, and its ctime passes the -wal's mtime with frames still in
  # the -wal (burl-ff's reproduction, 2026-10-17). Here that page is a
  # scratch table's; the notes page is written again after the mark and
  # stays in the -wal. A checkpoint writes content, so the file's mtime
  # moves with its ctime, and that alone tells this apart from a move:
  # the -wal is read, and the note only in the unbackfilled frames is
  # found.
  it "reads the -wal after a save that a reader cut short" do
    with_notebook do |path, _stable_id, _dir|
      writer = DB.connect("sqlite3:#{path}?wal_autocheckpoint=0")
      reader = DB.connect("sqlite3:#{path}")
      begin
        writer.exec("CREATE TABLE spec_scratch(x)")
        writer.exec("INSERT INTO spec_scratch VALUES (1)")
        reader.exec("BEGIN")
        reader.query_one("SELECT count(*) FROM notes", as: Int64)
        writer.exec("UPDATE notes SET stable_id = ?", "b" * 32)
        sleep 50.milliseconds
        busy, log, done = writer.query_one("PRAGMA wal_checkpoint(TRUNCATE)", as: {Int64, Int64, Int64})
        # The premise: a partial backfill, frames left in the -wal, and
        # the file written after the -wal was, which a move also leaves.
        # Only the file's mtime tells the two apart.
        busy.should eq(1)
        done.should be > 0
        done.should be < log
        File.size("#{path}-wal").should be > 0
        file_written, file_changed = stat_times(path)
        (stat_times("#{path}-wal")[0] < file_changed).should be_true
        file_written.should eq(file_changed)
        Burl::UI::NoteLocator.holds?(path, "b" * 32).should be_true
      ensure
        reader.exec("COMMIT") rescue nil
        reader.close
        writer.close
      end
    end
  end

  # A notebook this process holds is not read through its path
  # (burl-fb's ruling, 2026-10-17). Closed again, it is found: the guard
  # is the only thing that changed.
  it "answers no for a notebook this process holds, and yes once it is closed" do
    with_notebook do |path, stable_id, _dir|
      db = Burl::Database.open(path)
      begin
        Burl::UI::NoteLocator.holds?(path, stable_id).should be_false
      ensure
        db.close
      end
      Burl::UI::NoteLocator.holds?(path, stable_id).should be_true
    end
  end

  # ADR-0074 (plan 2623 slice 2a): a window attaches a write queue to
  # every notebook it opens. The queue goes with the close and leaves
  # neither a file nor a hold behind, so a notebook the window has left
  # and another program now writes is still found -- the in-app note
  # link to a held recent notebook (inapp-note-link-held).
  it "answers yes for a held notebook once this process's queue on it has closed" do
    with_notebook do |path, stable_id, _dir|
      db = Burl::Database.open(path)
      begin
        Burl::WriteQueue.attach(db.db, path)
        Burl::WriteQueue.for(db.db).should_not be_nil
        Burl::UI::NoteLocator.holds?(path, stable_id).should be_false
      ensure
        db.close
      end
      Burl::WriteQueue.for(db.db).should be_nil
      File.exists?(Burl::WriteQueue.path_for(path)).should be_false
      hold = Burl::UI::HoldLock.new(nil)
      hold.hold!(path)
      begin
        Burl::UI::NoteLocator.holds?(path, stable_id).should be_true
      ensure
        hold.release!
      end
    end
  end

  # Every failure is "not here", and none of them creates anything.
  it "answers no, and creates nothing, for a missing path or a file that is not a notebook" do
    with_notebook do |_path, stable_id, dir|
      missing = File.join(dir, "gone.burl")
      Burl::UI::NoteLocator.holds?(missing, stable_id).should be_false
      File.exists?(missing).should be_false

      text = File.join(dir, "notes.txt")
      File.write(text, "not a database")
      Burl::UI::NoteLocator.holds?(text, stable_id).should be_false
    end
  end
end

private def nh_id(path : String) : String
  db = Burl::Database.open(path)
  begin
    db.notebook_id
  ensure
    db.close
  end
end

# The notebook a link's 8 characters name, when no notebook holds its note.
describe "Burl::UI::NoteLocator.find_notebook" do
  it "finds the notebook whose id begins with them, and none for others" do
    with_notebook do |first, _note, dir|
      with_notebook do |second, _other, _d2|
        record = Burl::Serve::SyncRecord.new(File.join(dir, "config"))
        hint = nh_id(second)[0, 8]
        Burl::UI::NoteLocator.find_notebook([first, second], hint, record).should eq(second)
        Burl::UI::NoteLocator.find_notebook([first], hint, record).should be_nil
      end
    end
  end

  # Two copies made before notebooks had ids carry different ones: the id
  # the other computer states at a sync counts too.
  it "counts an id this notebook syncs with" do
    with_notebook do |path, _note, dir|
      record = Burl::Serve::SyncRecord.new(File.join(dir, "config"))
      record.used!(path, "SHA256:a", "Studio Mac", "http://studio:7373")
      record.ended!(record.computers(path).first, Burl::Serve::SyncRecord::Ended::Whole,
        their_notebook: "beefbeef" + "0" * 24)
      Burl::UI::NoteLocator.find_notebook([path], "beefbeef", record).should eq(path)
    end
  end

  it "picks neither of two notebooks that both match" do
    with_notebook do |first, _note, dir|
      with_notebook do |second, _other, _d2|
        record = Burl::Serve::SyncRecord.new(File.join(dir, "config"))
        {first, second}.each do |path|
          record.used!(path, "SHA256:a", "Studio Mac", "http://studio:7373")
          record.ended!(record.computers(path).first, Burl::Serve::SyncRecord::Ended::Whole,
            their_notebook: "beefbeef" + "0" * 24)
        end
        Burl::UI::NoteLocator.find_notebook([first, second], "beefbeef", record).should be_nil
      end
    end
  end

  it "takes the most recent of two files of one notebook" do
    with_notebook do |path, _note, dir|
      copy = File.join(dir, "copy.burl")
      File.copy(path, copy)
      record = Burl::Serve::SyncRecord.new(File.join(dir, "config"))
      Burl::UI::NoteLocator.find_notebook([copy, path], nh_id(path)[0, 8], record).should eq(copy)
    end
  end
end

# A window with the link's notebook open takes it when asked as that
# notebook's home, and only then.
describe "the handoff vet for a link whose note is not here" do
  it "takes it for its own notebook's 8 and declines another's" do
    with_notebook do |path, _note, _dir|
      db = Burl::Database.open(path)
      begin
        absent = "f" * 32
        mine = db.notebook_id[0, 8]
        other = mine == "00000000" ? "11111111" : "00000000"
        Burl::UI::NoteRef.handoff_accepts?("note burl://note/#{absent}#{mine} home", db.db).should be_true
        Burl::UI::NoteRef.handoff_accepts?("note burl://note/#{absent}#{other} home", db.db).should be_false
        Burl::UI::NoteRef.handoff_accepts?("note burl://note/#{absent}#{mine}", db.db).should be_false
        Burl::UI::NoteRef.handoff_accepts?("note burl://note/#{absent} home", db.db).should be_false
        Burl::UI::NoteRef.handoff_accepts?("note burl://note/#{absent}#{other} home", db.db, [other + "0" * 24]).should be_true
      ensure
        db.close
      end
    end
  end
end
