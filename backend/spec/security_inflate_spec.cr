require "./spec_helper"

# Plan 1967, pass 4, F1: a deflated chunk may not inflate past what its
# file declares, on any read path. security_files_at_rest_spec.cr holds the
# first two examples (sqlar_bytes?, file_bytes? with a 4 MiB chunk); these
# cover the paths it does not reach -- open_bytes, copy_to and chunked_read
# -- and the two ways a chunk can lie that a per-chunk cap alone misses.

# A tier-2 attachment written through the API, then edited the way another
# program would: the declared total set to `declared`, and the one chunk
# replaced with `inflated` zero bytes, deflated.
private def lying_chunked(db : Burl::Database, declared : Int64, inflated : Int32)
  note = Burl::Notes.new(db.db).create(nil, "Carrier")
  attachments = Burl::Attachments.new(db.db)
  made = attachments.add_chunked(note.id, "lie.bin", Bytes.new(64) { |i| i.to_u8 })
  file_id = made.file_id.not_nil!
  db.db.exec("UPDATE files SET size_raw = ?, codec = 'deflate' WHERE id = ?", declared, file_id)
  db.db.exec("UPDATE file_chunks SET data = ?, size_raw = ? WHERE file_id = ?",
    Burl::Attachments.deflate(Bytes.new(inflated)), declared, file_id)
  {attachments, attachments.list(note.id).first, file_id}
end

# What a read path does with `declared` bytes promised and `inflated` held,
# as the number of bytes it handed out before it stopped (0 on a refusal).
private def handed_out(&) : Int32
  yield
rescue
  0
end

describe "an inflating chunk past its declared size (plan 1967, F1)" do
  it "open_bytes refuses a chunk past the file's declared total" do
    with_test_db do |db|
      attachments, attachment, _ = lying_chunked(db, 16_i64, 4 * 1024 * 1024)
      handed_out { attachments.open_bytes(attachment).size }.should be <= 16
    end
  end

  it "open_bytes refuses a small chunk that still exceeds the declared total" do
    with_test_db do |db|
      attachments, attachment, _ = lying_chunked(db, 16_i64, 1000)
      handed_out { attachments.open_bytes(attachment).size }.should be <= 16
    end
  end

  it "open_bytes refuses a chunk past CHUNK_BYTES though the file declares more" do
    with_test_db do |db|
      attachments, attachment, _ = lying_chunked(db, 64_i64 * 1024 * 1024, 4 * 1024 * 1024)
      handed_out { attachments.open_bytes(attachment).size }.should be <= Burl::Attachments::CHUNK_BYTES
    end
  end

  it "copy_to writes no more than the declared total" do
    with_test_db do |db|
      attachments, attachment, _ = lying_chunked(db, 16_i64, 4 * 1024 * 1024)
      io = IO::Memory.new
      begin
        attachments.copy_to(attachment, io)
      rescue
      end
      io.size.should be <= 16
    end
  end

  it "chunked_read yields no more than the blob's declared size" do
    with_test_db do |db|
      attachments, _, file_id = lying_chunked(db, 16_i64, 4 * 1024 * 1024)
      blob = Burl::Attachments::ChunkedBlob.new(file_id, 16_i64, "deflate")
      total = 0
      begin
        attachments.chunked_read(blob) { |slice| total += slice.size }
      rescue
      end
      total.should be <= 16
    end
  end

  it "file_bytes? refuses a small chunk that still exceeds the declared total" do
    with_test_db do |db|
      _, _, file_id = lying_chunked(db, 16_i64, 1000)
      handed_out { Burl::Attachments.file_bytes?(db.db, file_id).try(&.size) || 0 }.should be <= 16
    end
  end

  it "still hands back an honest deflated file whole" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Honest")
      attachments = Burl::Attachments.new(db.db)
      bytes = Bytes.new(3 * 1024 * 1024 + 5)
      made = attachments.add_chunked(note.id, "ok.bin", bytes)
      attachments.open_bytes(attachments.list(note.id).first).size.should eq bytes.size
      Burl::Attachments.file_bytes?(db.db, made.file_id.not_nil!).not_nil!.size.should eq bytes.size
    end
  end
end
