require "./spec_helper"

# Plan 1967, pass 4 (files at rest): what a notebook written by another
# program can make this burl do when it is opened or read. Every example
# here is red at master 106dea132 and asserts the behaviour the fix is
# expected to have; the review note under plan 1967 carries the severity
# and the reasoning. Nothing in this file is a payload: the "bomb" is a
# few megabytes of zeros, small enough for a spec run and large enough to
# show the declared size being ignored.

# A `sqlar` row whose stored bytes inflate to far more than the size the
# row declares, written the way another program would write it.
private def sqlar_row_declaring(db : Burl::Database, note_id : Int64, filename : String,
                                declared : Int64, inflated : Int32) : String
  deflated = Burl::Attachments.deflate(Bytes.new(inflated))
  name = "notes/#{note_id}/#{filename}"
  db.db.exec(<<-SQL, name, note_id, filename, declared, deflated, "0" * 64)
    INSERT INTO sqlar (name, note_id, filename, mime_type, sz, data, content_hash)
    VALUES (?, ?, ?, 'application/octet-stream', ?, ?, ?)
    SQL
  name
end

describe "a notebook from elsewhere (plan 1967, pass 4)" do
  it "hands back no more attachment bytes than the sqlar row declares" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Carrier")
      name = sqlar_row_declaring(db, note.id, "small.bin", 16_i64, 4 * 1024 * 1024)
      read = begin
        Burl::Attachments.new(db.db).sqlar_bytes?(name)
      rescue
        nil
      end
      (read.try(&.size) || 0).should be <= 16
    end
  end

  it "hands back no more chunked bytes than the files row declares" do
    with_test_db do |db|
      deflated = Burl::Attachments.deflate(Bytes.new(4 * 1024 * 1024))
      db.db.exec(<<-SQL, "1" * 64, deflated.size.to_i64)
        INSERT INTO files (content_hash, name_hint, mime, size_raw, size_stored, codec)
        VALUES (?, 'small.bin', 'application/octet-stream', 16, ?, 'deflate')
        SQL
      file_id = db.db.scalar("SELECT id FROM files WHERE content_hash = ?", "1" * 64).as(Int64)
      db.db.exec("INSERT INTO file_chunks (file_id, seq, data, size_raw) VALUES (?, 0, ?, 16)",
        file_id, deflated)
      read = begin
        Burl::Attachments.file_bytes?(db.db, file_id)
      rescue
        nil
      end
      (read.try(&.size) || 0).should be <= 16
    end
  end

  it "does not let the file's own schema call burl's REGEXP function" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      replay_sql_script("CREATE VIEW elsewhere_view AS SELECT ('a' REGEXP 'a') AS r;", into: path)
      db = Burl::Database.open(path)
      begin
        expect_raises(SQLite3::Exception, /unsafe use of regexp/i) do
          db.db.scalar("SELECT r FROM elsewhere_view")
        end
      ensure
        db.close
      end
    end
  end
end
