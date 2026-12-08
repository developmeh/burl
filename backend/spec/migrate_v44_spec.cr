require "./spec_helper"

# Format v44 (plan 280, #418-b): `note_files.filename`, the name a note
# shows a tier-2 file under, by rebuild, filled from `files.name_hint`.
# Inside the hash (`LinkedEntry#name`), but equal to what the hash read
# before, so a migrated file's every note hashes as it did. Helpers are
# prefixed `v44_`, since every backend spec shares one binary.

private def v44_raw(path : String, & : DB::Database -> T) : T forall T
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

# `note_files` as v43 declared it, with its index and triggers.
private V44_V43_NOTE_FILES = <<-SQL
  CREATE TABLE note_files (
      note_id    INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
      file_id    INTEGER NOT NULL REFERENCES files(id) ON DELETE CASCADE,
      role       TEXT NOT NULL DEFAULT 'embedded',
      created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
      PRIMARY KEY (note_id, file_id, role)
  ) STRICT
  SQL

# Puts a current file's `note_files` back as v43 had it: no `filename`,
# the same rows, index and triggers, stamped 43.
private def v44_rewind(path : String) : Nil
  v44_raw(path) do |raw|
    raw.exec "DROP TRIGGER note_files_gc_delete"
    raw.exec "DROP TRIGGER note_files_gc_update"
    raw.exec "DROP INDEX note_files_file_id_idx"
    raw.exec "ALTER TABLE note_files RENAME TO note_files_v44"
    raw.exec V44_V43_NOTE_FILES
    raw.exec "INSERT INTO note_files (note_id, file_id, role, created_at) " \
             "SELECT note_id, file_id, role, created_at FROM note_files_v44"
    raw.exec "DROP TABLE note_files_v44"
    Burl::Migrate::NOTE_FILES_DDL.each { |name, ddl| raw.exec ddl unless name == "note_files" }
    raw.exec "PRAGMA user_version = 43"
    raw.query_all("SELECT name FROM pragma_table_info('note_files')", as: String).should_not contain("filename")
  end
end

private def v44_schema(path : String) : Array({String, String?})
  v44_raw(path) do |raw|
    raw.query_all("SELECT name, sql FROM sqlite_schema WHERE tbl_name = 'note_files' ORDER BY name",
      as: {String, String?})
  end
end

private def v44_normal(rows : Array({String, String?})) : Array({String, String?})
  rows.map { |(name, sql)| {name, sql.try(&.gsub(/\s+/, " ").strip)} }
end

# A file with two notes sharing one large file, a third with its own in
# two roles, and a note with nothing attached; returns their ids.
private def v44_seed(path : String) : {Int64, Int64, Int64}
  db = Burl::Database.create(path)
  begin
    notes = Burl::Notes.new(db.db)
    a, b, c = notes.create(nil, "A"), notes.create(nil, "B"), notes.create(nil, "C")
    notes.create(nil, "Plain", body: "a line")
    files = notes.attachments
    files.add_chunked(a.id, "talk.pdf", "shared bytes".to_slice)
    files.add_chunked(b.id, "talk.pdf", "shared bytes".to_slice)
    own = files.add_chunked(c.id, "own.bin", "own bytes".to_slice)
    db.db.exec "INSERT INTO note_files (note_id, file_id, role, filename) VALUES (?, ?, 'cover', 'own.bin')",
      c.id, own.file_id
    db.merkle.touch!(c.id)
    db.save
    {a.id, b.id, c.id}
  ensure
    db.close
  end
end

describe "Burl::Migrate to v44 (plan 280, #418-b)" do
  it "is the current version or older" do
    Burl::Migrate::CURRENT_VERSION.should be >= 44
  end

  it "fills each row's filename from its file's name and moves no note's hash" do
    with_scratch_path do |path|
      v44_seed(path)
      before = Burl::Database.open(path)
      root, hashes = begin
        {before.merkle.root_hash, before.db.query_all("SELECT note_id, hash FROM note_hashes ORDER BY note_id",
          as: {Int64, Bytes})}
      ensure
        before.close
      end
      v44_rewind(path)

      db = Burl::Database.open(path)
      begin
        db.db.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
        rows = db.db.query_all(<<-SQL, as: {String, String})
          SELECT nf.filename, f.name_hint FROM note_files nf JOIN files f ON f.id = nf.file_id
          SQL
        rows.size.should eq(4)
        rows.each { |(filename, hint)| filename.should eq(hint) }
        # The key proof: the stored tree is the one before, and it still
        # describes the rows when every note is hashed again from them.
        db.merkle.root_hash.should eq(root)
        db.db.query_all("SELECT note_id, hash FROM note_hashes ORDER BY note_id", as: {Int64, Bytes}).should eq(hashes)
        db.merkle.consistent?.should be_true
      ensure
        db.close
      end
    end
  end

  it "leaves note_files, its index and triggers as a fresh file declares them" do
    with_scratch_path do |fresh|
      Burl::Database.create(fresh).close
      with_scratch_path do |path|
        v44_seed(path)
        v44_rewind(path)
        Burl::Database.open(path).close
        v44_normal(v44_schema(path)).should eq(v44_normal(v44_schema(fresh)))
      end
    end
  end

  it "keeps every files row through the rebuild, and the GC triggers still collect" do
    with_scratch_path do |path|
      _, _, c = v44_seed(path)
      v44_rewind(path)
      db = Burl::Database.open(path)
      begin
        db.db.scalar("SELECT count(*) FROM files").as(Int64).should eq(2)
        db.db.exec "DELETE FROM note_files WHERE note_id = ?", c
        db.db.scalar("SELECT count(*) FROM files").as(Int64).should eq(1)
      ensure
        db.close
      end
    end
  end

  # A dangling reference is refused by the check every migrating open
  # runs (`Migrate#check_foreign_keys`), not by v44's NOT NULL: the rebuild
  # carries the row, and the refusal names it. The file is left at v43.
  it "refuses a row whose file is missing by the foreign-key check, and leaves the file as it was" do
    with_scratch_path do |path|
      a, _, _ = v44_seed(path)
      v44_rewind(path)
      v44_raw(path) do |raw|
        raw.exec "INSERT INTO note_files (note_id, file_id, role) VALUES (?, 999, 'embedded')", a
      end
      expect_raises(Burl::Migrate::Error, /migration left dangling references: note_files/) do
        Burl::Database.open(path).close
      end
      v44_raw(path) do |raw|
        raw.scalar("PRAGMA user_version").as(Int64).should eq(43)
        raw.query_all("SELECT name FROM pragma_table_info('note_files')", as: String).should_not contain("filename")
        raw.scalar("SELECT count(*) FROM note_files").as(Int64).should eq(5)
      end
    end
  end
end
