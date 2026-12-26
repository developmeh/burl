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

private def lf_pull_and_merge(home : Burl::Database, desk : Burl::Database) : Nil
  with_scratch_path do |dest|
    plan = Burl::SyncExchange.plan_pull(desk, lf_rows(home))
    tree = Burl::SyncExchange.tree_down(home, plan.want, plan.held)
    Burl::SyncExchange.rebuild!(desk, tree, plan, dest) do |hash|
      Burl::Attachments.local_bytes(home.db, hash) || raise "home does not hold #{hash}"
    end
    desk.import_from!(dest)
    Burl::SyncExchange.keep_pulled!(desk, dest)
    desk.save
  end
end

# A notebook at `path` with one note, and a snapshot of it at `copy`.
private def lf_pair(&)
  saved = Burl::Attribution.process
  Burl::Attribution.process = Burl::Attribution::Writer.new("paul", "cli", "laptop")
  with_test_db do |home|
    note = Burl::Notes.new(home.db).create(nil, "Files", body: "f")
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
end
