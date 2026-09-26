require "./spec_helper"
require "../src/burl_ui/note_locator"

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
