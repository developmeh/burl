require "./spec_helper"

# A file under 64 MiB stored in the large format (`files`/`file_chunks`).
# A copy made without attachments turns every embedded file into a
# large-format handle (`Strip`), and a rehydrate fills it where it is, so
# such a notebook holds its files this way whatever their size. A note's
# hash says which format each file is in, so everything that rewrites a
# note's attachments from a tree has to keep the tree's format. Helpers are
# prefixed `lf_`, since every backend spec shares one binary.

private LF_BYTES = "a small made-up file".to_slice

private def lf_rows(db : Burl::Database) : Array(Burl::SyncExchange::RootRow)
  db.merkle.roots.map { |r| Burl::SyncExchange::RootRow.new(r.name, r.hash, r.kind, r.created_at) }
end

# The first attachment of note `title` in `db`, read.
private def lf_read(db : Burl::Database, title : String = "Files") : Bytes
  attachments = Burl::Attachments.new(db.db)
  id = db.db.query_one("SELECT id FROM notes WHERE title = ?", title, as: Int64)
  attachments.open_bytes(attachments.list(id).first)
end

# Large-format records with no bytes, as a copy without attachments holds.
private def lf_empty(db : Burl::Database) : Nil
  db.db.exec "DELETE FROM file_chunks"
  db.db.exec "UPDATE files SET size_stored = 0"
end

# Deletes a note made for it, and names the History root that kept the
# tree from before.
private def lf_mark(db : Burl::Database) : String
  notes = Burl::Notes.new(db.db)
  other = notes.create(nil, "Other", body: "o")
  notes.delete(other.id)
  db.db.query_one("SELECT name FROM merkle_roots WHERE kind = 'history' AND reason = ?",
    "delete #{other.stable_id}", as: String)
end

# An embedded file under a name the note already has, as a copy made by an
# older burl holds beside an unfilled record.
private def lf_add_beside(db : Burl::Database, note_id : Int64, filename : String) : Nil
  store = Burl::Attachments.new(db.db)
  db.db.transaction do |tx|
    store.insert_unhashed(tx.connection, note_id, filename, LF_BYTES)
  end
  db.merkle.touch!(note_id)
  db.save
end

private def lf_pull_and_merge(home : Burl::Database, desk : Burl::Database,
                              rebuilt : Proc(Burl::Database, Nil)? = nil) : Nil
  with_scratch_path do |dest|
    plan = Burl::SyncExchange.plan_pull(desk, lf_rows(home))
    tree = Burl::SyncExchange.tree_down(home, plan.want, plan.held)
    Burl::SyncExchange.rebuild!(desk, tree, plan, dest) do |hash|
      Burl::Attachments.local_bytes(home.db, hash) || raise "home does not hold #{hash}"
    end
    if rebuilt
      built = Burl::Database.open(dest)
      begin
        rebuilt.call(built)
      ensure
        built.close
      end
    end
    desk.import_from!(dest)
    Burl::SyncExchange.keep_pulled!(desk, dest)
    desk.save
  end
end

# A notebook with the notes `Files` and `Kept`, and a snapshot of it.
private def lf_pair(&)
  saved = Burl::Attribution.process
  Burl::Attribution.process = Burl::Attribution::Writer.new("paul", "cli", "laptop")
  with_test_db do |home|
    note = Burl::Notes.new(home.db).create(nil, "Files", body: "f")
    Burl::Notes.new(home.db).create(nil, "Kept", body: "k")
    home.save
    with_scratch_path do |desk_path|
      home.publish_snapshot_to(desk_path)
      desk = Burl::Database.open(desk_path)
      begin
        yield home, desk, note
      ensure
        desk.close
      end
    end
  end
ensure
  Burl::Attribution.process = saved
end

# How `db` holds its files: the embedded names, and the large-format ones.
private def lf_formats(db : Burl::Database) : {Array(String), Array(String)}
  {db.db.query_all("SELECT filename FROM sqlar ORDER BY 1", as: String),
   db.db.query_all("SELECT filename FROM note_files ORDER BY 1", as: String)}
end

describe "a file under 64 MiB in the large format" do
  # The way one comes to be, with no help from a spec: a copy without
  # attachments, rehydrated. It is here so the rest may use `add_chunked`.
  it "is what a copy without attachments holds after a rehydrate" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Files", body: "f")
      Burl::Attachments.new(db.db).add(note.id, "a.txt", LF_BYTES)
      db.save
      with_scratch_path do |path|
        db.publish_stripped_snapshot_to(path)
        copy = Burl::Database.open(path)
        begin
          attachments = Burl::Attachments.new(copy.db)
          handle = attachments.absent_handles.first
          attachments.fill!(handle, LF_BYTES).should be_true
          lf_formats(copy).should eq({[] of String, ["a.txt"]})
        ensure
          copy.close
        end
      end
    end
  end

  it "comes to a desk that pulls it, in the large format" do
    lf_pair do |home, desk, note|
      Burl::Attachments.new(home.db).add_chunked(note.id, "a.txt", LF_BYTES)
      home.save

      lf_pull_and_merge(home, desk)

      lf_formats(desk).should eq({[] of String, ["a.txt"]})
      desk.merkle.root_hash.should eq(home.merkle.root_hash)
    end
  end

  # Home rehydrated a copy, the desk still has the file as it was attached.
  it "does not stop the pull of a desk that holds the same file embedded" do
    lf_pair do |home, desk, note|
      Burl::Attachments.new(desk.db).add(note.id, "a.txt", LF_BYTES)
      Burl::Attachments.new(home.db).add_chunked(note.id, "a.txt", LF_BYTES)
      Burl::Notes.new(home.db).append_body(note.id, "from home")
      desk.save
      home.save

      lf_pull_and_merge(home, desk)

      desk.db.query_one("SELECT body FROM notes WHERE title = 'Files'", as: String).should contain("from home")
      attachments = Burl::Attachments.new(desk.db)
      listed = attachments.list(desk.db.query_one("SELECT id FROM notes WHERE title = 'Files'", as: Int64))
      listed.map(&.filename).should eq(["a.txt"])
      attachments.open_bytes(listed.first).should eq(LF_BYTES)
    end
  end

  # The other way round: the desk is the rehydrated copy.
  it "does not stop the pull of a desk that holds it large when home holds it embedded" do
    lf_pair do |home, desk, note|
      Burl::Attachments.new(desk.db).add_chunked(note.id, "a.txt", LF_BYTES)
      Burl::Attachments.new(home.db).add(note.id, "a.txt", LF_BYTES)
      Burl::Notes.new(home.db).append_body(note.id, "from home")
      desk.save
      home.save

      lf_pull_and_merge(home, desk)

      desk.db.query_one("SELECT body FROM notes WHERE title = 'Files'", as: String).should contain("from home")
      attachments = Burl::Attachments.new(desk.db)
      listed = attachments.list(desk.db.query_one("SELECT id FROM notes WHERE title = 'Files'", as: Int64))
      listed.map(&.filename).should eq(["a.txt"])
      attachments.open_bytes(listed.first).should eq(LF_BYTES)
    end
  end

  it "comes back in the large format when History reverts to a tree that lists it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Files", body: "f")
      Burl::Attachments.new(db.db).add_chunked(note.id, "a.txt", LF_BYTES)
      notes.create(nil, "Other", body: "o")
      Burl::Attachments.new(db.db).add_chunked(notes.resolve_title("Other").not_nil!, "kept.txt", LF_BYTES)
      notes.delete(note.id)
      name = db.db.query_one("SELECT name FROM merkle_roots WHERE kind = 'history' AND reason = ?",
        "delete #{note.stable_id}", as: String)

      db.revert_to!(name)

      lf_formats(db).should eq({[] of String, ["a.txt", "kept.txt"]})
      db.merkle.root_hash.should eq(db.merkle.root_hash_named(name))
    end
  end

  # Another note keeps the record, unfilled, after this one's attachment is
  # removed. The same file attached again is embedded, and the revert
  # stores it over the record.
  it "keeps the bytes through a revert that stores them over an unfilled record, and back" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      attachments = Burl::Attachments.new(db.db)
      note = notes.create(nil, "Files", body: "f")
      kept = notes.create(nil, "Kept", body: "k")
      attachments.add_chunked(note.id, "a.txt", LF_BYTES)
      attachments.add_chunked(kept.id, "kept.txt", LF_BYTES)
      lf_empty(db)
      name = lf_mark(db)
      attachments.remove(attachments.list(note.id).first)
      attachments.add(note.id, "a.txt", LF_BYTES)

      back = db.revert_to!(name)
      lf_formats(db).should eq({[] of String, ["a.txt", "kept.txt"]})
      lf_read(db).should eq(LF_BYTES)

      db.revert_to!(back)
      lf_formats(db).should eq({["a.txt"], ["kept.txt"]})
      lf_read(db).should eq(LF_BYTES)
    end
  end

  # The note holds the unfilled record and the embedded file at once, and
  # the version reverted to lists only the first.
  it "keeps the bytes through a revert that drops the embedded file beside an unfilled record, and back" do
    with_test_db do |db|
      attachments = Burl::Attachments.new(db.db)
      note = Burl::Notes.new(db.db).create(nil, "Files", body: "f")
      attachments.add_chunked(note.id, "a.txt", LF_BYTES)
      lf_empty(db)
      name = lf_mark(db)
      lf_add_beside(db, note.id, "a.txt")

      back = db.revert_to!(name)
      lf_formats(db).should eq({[] of String, ["a.txt"]})
      lf_read(db).should eq(LF_BYTES)

      db.revert_to!(back)
      lf_formats(db).should eq({["a.txt"], ["a.txt"]})
      lf_read(db).should eq(LF_BYTES)
    end
  end

  # The rebuilt file only: the merge that follows links the desk's own
  # record and leaves it unfilled, as a file drain does.
  it "is readable in the file rebuilt for a desk that holds an unfilled record of the same bytes" do
    lf_pair do |home, desk, note|
      { {home, "kept.txt"}, {desk, "kept.txt"} }.each do |(db, filename)|
        id = db.db.query_one("SELECT id FROM notes WHERE title = 'Kept'", as: Int64)
        Burl::Attachments.new(db.db).add_chunked(id, filename, LF_BYTES)
      end
      lf_empty(desk)
      Burl::Attachments.new(home.db).add_chunked(note.id, "a.txt", LF_BYTES)
      desk.save
      home.save

      built = 0
      lf_pull_and_merge(home, desk, ->(file : Burl::Database) {
        built += 1
        lf_read(file).should eq(LF_BYTES)
      })

      built.should eq(1)
    end
  end

  it "is readable in the rebuilt file when the desk's embedded one gives way to an unfilled record" do
    lf_pair do |home, desk, note|
      id = desk.db.query_one("SELECT id FROM notes WHERE title = 'Files'", as: Int64)
      Burl::Attachments.new(desk.db).add_chunked(id, "a.txt", LF_BYTES)
      lf_empty(desk)
      lf_add_beside(desk, id, "a.txt")
      Burl::Attachments.new(home.db).add_chunked(note.id, "a.txt", LF_BYTES)
      desk.save
      home.save

      built = 0
      lf_pull_and_merge(home, desk, ->(file : Burl::Database) {
        built += 1
        lf_formats(file).should eq({[] of String, ["a.txt"]})
        lf_read(file).should eq(LF_BYTES)
      })

      built.should eq(1)
    end
  end

  # The size a record states came from another file, with no bytes to
  # check it against.
  it "takes the true size when a record stating a wrong one is filled by a stored file" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      attachments = Burl::Attachments.new(db.db)
      note = notes.create(nil, "Files", body: "f")
      kept = notes.create(nil, "Kept", body: "k")
      attachments.add_chunked(note.id, "a.txt", LF_BYTES)
      attachments.add_chunked(kept.id, "kept.txt", LF_BYTES)
      lf_empty(db)
      db.db.exec "UPDATE files SET size_raw = 999"
      name = lf_mark(db)
      attachments.remove(attachments.list(note.id).first)
      attachments.add(note.id, "a.txt", LF_BYTES)

      db.revert_to!(name)

      lf_read(db).should eq(LF_BYTES)
      db.db.scalar("SELECT size_raw FROM files").should eq(LF_BYTES.size)
    end
  end

  it "fills a record that states no bytes before the embedded file goes" do
    with_test_db do |db|
      attachments = Burl::Attachments.new(db.db)
      note = Burl::Notes.new(db.db).create(nil, "Files", body: "f")
      attachments.add_chunked(note.id, "a.txt", LF_BYTES)
      lf_empty(db)
      db.db.exec "UPDATE files SET size_raw = 0"
      name = lf_mark(db)
      lf_add_beside(db, note.id, "a.txt")

      db.revert_to!(name)

      lf_formats(db).should eq({[] of String, ["a.txt"]})
      lf_read(db).should eq(LF_BYTES)
      db.db.scalar("SELECT size_raw FROM files").should eq(LF_BYTES.size)
    end
  end

  it "does not write the bytes of a filled record a second time" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      attachments = Burl::Attachments.new(db.db)
      attachments.add_chunked(notes.create(nil, "Files", body: "f").id, "a.txt", LF_BYTES)
      rows = -> { db.db.query_all("SELECT rowid FROM file_chunks ORDER BY 1", as: Int64) }
      before = rows.call

      attachments.add_chunked(notes.create(nil, "Kept", body: "k").id, "b.txt", LF_BYTES)

      rows.call.should eq(before)
      db.db.scalar("SELECT COUNT(*) FROM files").should eq(1)
    end
  end
end
