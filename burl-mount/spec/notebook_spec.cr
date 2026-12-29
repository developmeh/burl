require "./spec_helper"
require "../src/burl_mount/notebook"

private def with_notebook(&)
  path = File.tempname("mount", ".burl")
  begin
    db = Burl::Database.create(path)
    begin
      yield path, db, Burl::Notes.new(db.db)
    ensure
      db.close
    end
  ensure
    {"", "-wal", "-shm"}.each { |tail| File.delete?("#{path}#{tail}") }
  end
end

private def names(tree : Burl::Mount::Tree, folder : String? = nil) : Array(String)
  tree.children(folder).map(&.name)
end

# Every byte of the notebook and of the files SQLite keeps beside it that
# carry data. The `-shm` is an index of the `-wal`, which a reader writes.
private def bytes_of(path : String) : {Bytes?, Bytes?}
  {path, "#{path}-wal"}.map do |file|
    File.exists?(file) ? File.read(file).to_slice : nil
  end
end

describe Burl::Mount::Notebook do
  it "shows notes and their children, archived ones too, and no deleted note" do
    with_notebook do |path, _db, notes|
      top = notes.create(nil, "Top", "the top\n")
      notes.create(top.id, "Under", "under it")
      old = notes.create(nil, "Old", "kept")
      gone = notes.create(nil, "Gone", "thrown out")
      notes.create(gone.id, "Its child")
      Burl::Archive.archive!(notes, old.id)
      Burl::Deleted.trash!(notes, gone.id)

      tree = Burl::Mount::Notebook.new(path).tree
      shown = names(tree)
      shown.should contain("Top.note.md")
      shown.should_not contain("Old.note.md")
      archive = tree.child(nil, "Archive").not_nil!.note
      names(tree, archive.stable_id).should eq(["Old.note.md"])
      shown.join(' ').should_not contain("Gone")
      shown.join(' ').should_not contain("Deleted")
      names(tree, top.stable_id).should eq(["Under.note.md"])
      tree.child(nil, "Top.note.md").not_nil!.note.body.should eq("the top\n")
    end
  end

  it "gives each note the hash burl_note_read answers" do
    with_notebook do |path, _db, notes|
      note = notes.create(nil, "A", "text")
      shown = Burl::Mount::Notebook.new(path).tree.note(note.stable_id).not_nil!
      shown.version.should eq(notes.merkle.hash_of(note.id))
      shown.version.size.should eq(64)
    end
  end

  it "shows one note and what is under it, given its id" do
    with_notebook do |path, _db, notes|
      top = notes.create(nil, "Top", "")
      part = notes.create(top.id, "Part", "mine")
      notes.create(part.id, "Under", "")
      notes.create(nil, "Beside", "")
      tree = Burl::Mount::Notebook.new(path, part: part.stable_id).tree
      names(tree).should eq(["Part", "Part.note.md"])
      names(tree, part.stable_id).should eq(["Under.note.md"])
      tree.note(top.stable_id).should be_nil
    end
  end

  it "has no trace of a note's guidance" do
    with_notebook do |path, db, notes|
      note = notes.create(nil, "A", "the body")
      Burl::Guidance.new(db.db).set(note.id, ["never write to production"])
      tree = Burl::Mount::Notebook.new(path).tree
      names(tree).join(' ').should_not contain("production")
      tree.note(note.stable_id).not_nil!.body.should eq("the body")
    end
  end

  it "shows an edit made after it first read" do
    with_notebook do |path, _db, notes|
      note = notes.create(nil, "A", "one")
      notebook = Burl::Mount::Notebook.new(path)
      first = notebook.tree
      first.note(note.stable_id).not_nil!.body.should eq("one")
      notebook.tree.should be(first)

      notes.set_body(note.id, "two")
      after = notebook.tree.note(note.stable_id).not_nil!
      after.body.should eq("two")
      after.version.should_not eq(first.note(note.stable_id).not_nil!.version)
    end
  end

  it "leaves the notebook byte for byte as it was, open elsewhere or not" do
    with_notebook do |path, db, notes|
      notes.create(nil, "A", "one")
      before = bytes_of(path)
      Burl::Mount::Notebook.new(path).tree
      bytes_of(path).should eq(before)

      db.close
      closed = bytes_of(path)
      beside = {"-wal", "-shm"}.map { |tail| File.exists?("#{path}#{tail}") }
      Burl::Mount::Notebook.new(path).tree
      bytes_of(path).should eq(closed)
      {"-wal", "-shm"}.map { |tail| File.exists?("#{path}#{tail}") }.should eq(beside)
    end
  end

  it "refuses once the notebook is of another format than it first read" do
    with_notebook do |path, db, notes|
      notes.create(nil, "A", "one")
      notebook = Burl::Mount::Notebook.new(path)
      notebook.tree
      db.db.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION + 1}"
      2.times do
        expect_raises(Burl::Mount::Notebook::Unreadable) { notebook.tree }
      end
    end
  end

  it "refuses once the notebook is gone from its place" do
    with_notebook do |path, db, notes|
      notes.create(nil, "A", "one")
      notebook = Burl::Mount::Notebook.new(path)
      notebook.tree
      db.close
      File.rename(path, "#{path}.moved")
      begin
        expect_raises(Burl::Database::NotFoundError) { notebook.tree }
      ensure
        File.rename("#{path}.moved", path)
      end
    end
  end

  it "keeps what it last read for a short while when a reread fails otherwise" do
    with_notebook do |path, db, notes|
      notes.create(nil, "A", "one")
      held = Burl::Mount::Notebook.new(path)
      brief = Burl::Mount::Notebook.new(path, keep_for: Time::Span.zero)
      first = held.tree
      brief.tree
      db.close
      File.write(path, "not a database" * 100)
      held.tree.should be(first)
      expect_raises(Exception) { brief.tree }
    end
  end

  it "refuses a note whose id or hash burl did not write" do
    {
      "UPDATE notes SET stable_id = 'a/b'",
      "UPDATE notes SET stable_id = stable_id || '00'",
      "UPDATE note_hashes SET hash = x'00'",
    }.each do |change|
      with_notebook do |path, db, notes|
        notes.create(nil, "A", "one")
        # As a file made elsewhere would hold them, whatever else points there.
        db.db.using_connection do |conn|
          conn.exec "PRAGMA foreign_keys = OFF"
          conn.exec change
        end
        expect_raises(Burl::Mount::Notebook::Unreadable) do
          Burl::Mount::Notebook.new(path).tree
        end
      end
    end
  end

  it "shows an edit to a notebook it was given through a link" do
    with_notebook do |path, _db, notes|
      note = notes.create(nil, "A", "one")
      link = "#{path}.link"
      File.symlink(path, link)
      begin
        notebook = Burl::Mount::Notebook.new(link)
        notebook.tree
        notes.set_body(note.id, "two")
        notebook.tree.note(note.stable_id).not_nil!.body.should eq("two")
      ensure
        File.delete(link)
      end
    end
  end

  it "refuses a notebook of another format and leaves it as it was" do
    with_notebook do |path, db, _notes|
      {Burl::Migrate::CURRENT_VERSION - 1, Burl::Migrate::CURRENT_VERSION + 1}.each do |format|
        db.db.exec "PRAGMA user_version = #{format}"
        before = bytes_of(path)
        expect_raises(Burl::Mount::Notebook::Unreadable, "format v#{format}") do
          Burl::Mount::Notebook.new(path).tree
        end
        bytes_of(path).should eq(before)
      end
    end
  end
end
