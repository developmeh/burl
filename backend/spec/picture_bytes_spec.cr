require "./spec_helper"

# Plan 1857 STAMPS S1d (ADR-0062): finding a sticker's picture by the content
# hash it names. Helpers are prefixed `pb_`, since every backend spec shares
# one binary.

private def pb_bytes(seed : Int32, size : Int32) : Bytes
  Bytes.new(size) { |i| ((i * 31 + seed) & 0xFF).to_u8 }
end

private def pb_hash(bytes : Bytes) : String
  Burl::Attachments.content_digest(bytes)
end

describe Burl::PictureBytes do
  it "finds an embedded picture by its hash, whatever the attachment is called" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Pic", body: "x")
      bytes = pb_bytes(1, 300)
      Burl::Attachments.new(db.db).add_sqlar(note.id, "cat.png", bytes)
      Burl::PictureBytes.new(db.db).read(pb_hash(bytes)).should eq(bytes)
      db.db.exec "UPDATE sqlar SET name = 'notes/' || note_id || '/renamed.png', filename = 'renamed.png'"
      Burl::PictureBytes.new(db.db).read(pb_hash(bytes)).should eq(bytes)
    end
  end

  it "inflates an embedded picture that is stored deflated" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Pic", body: "x")
      bytes = Bytes.new(6000) { |i| (i // 1000).to_u8 }
      Burl::Attachments.new(db.db).add_sqlar(note.id, "flat.bmp", bytes)
      stored = db.db.scalar("SELECT length(data) FROM sqlar").as(Int64)
      stored.should be < bytes.size # the fixture really is deflated
      Burl::PictureBytes.new(db.db).read(pb_hash(bytes)).should eq(bytes)
    end
  end

  it "finds a chunked picture by its hash, across chunks" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Pic", body: "x")
      bytes = pb_bytes(2, Burl::Attachments::CHUNK_BYTES + 777)
      Burl::Attachments.new(db.db).add_chunked(note.id, "big.gif", bytes)
      db.db.scalar("SELECT count(*) FROM sqlar").as(Int64).should eq(0)
      db.db.scalar("SELECT count(*) FROM file_chunks").as(Int64).should be > 1
      Burl::PictureBytes.new(db.db).read(pb_hash(bytes)).should eq(bytes)
    end
  end

  it "answers nil for a hash nothing holds, and for a malformed one" do
    with_test_db do |db|
      pictures = Burl::PictureBytes.new(db.db)
      pictures.read("0" * 64).should be_nil
      pictures.read("").should be_nil
      pictures.read("not a hash").should be_nil
      pictures.read("A" * 64).should be_nil # upper case is not how a hash is written
    end
  end

  it "answers nil for a chunked picture whose chunks have not arrived" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Pic", body: "x")
      bytes = pb_bytes(3, 900)
      Burl::Attachments.new(db.db).add_chunked(note.id, "late.png", bytes)
      db.db.exec "DELETE FROM file_chunks"
      Burl::PictureBytes.new(db.db).read(pb_hash(bytes)).should be_nil
    end
  end

  it "prefers the embedded copy when both tiers hold the same bytes" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Pic", body: "x")
      bytes = pb_bytes(4, 500)
      attachments = Burl::Attachments.new(db.db)
      attachments.add_sqlar(note.id, "a.png", bytes)
      attachments.add_chunked(note.id, "b.png", bytes)
      db.db.exec "DELETE FROM file_chunks"
      # The chunked tier has nothing left to give, so a hit is the embedded one.
      Burl::PictureBytes.new(db.db).read(pb_hash(bytes)).should eq(bytes)
    end
  end

  # Plan 1857 PICTURE-REOPEN: a reopened panel labels an earlier picture by
  # the name it is attached under.
  describe "#filename" do
    it "names an embedded picture by its attachment's filename, and a chunked one by its name hint" do
      with_test_db do |db|
        note = Burl::Notes.new(db.db).create(nil, "Pic", body: "x")
        small, big = pb_bytes(5, 300), pb_bytes(6, Burl::Attachments::CHUNK_BYTES + 1)
        attachments = Burl::Attachments.new(db.db)
        attachments.add_sqlar(note.id, "cat.png", small)
        attachments.add_chunked(note.id, "dog.gif", big)
        pictures = Burl::PictureBytes.new(db.db)
        pictures.filename(pb_hash(small)).should eq("cat.png")
        pictures.filename(pb_hash(big)).should eq("dog.gif")
      end
    end

    it "answers nil for a hash nothing holds" do
      with_test_db do |db|
        Burl::PictureBytes.new(db.db).filename("0" * 64).should be_nil
      end
    end
  end

  it "uses the content-hash index and not a scan of sqlar" do
    with_test_db do |db|
      plan = [] of String
      db.db.query("EXPLAIN QUERY PLAN SELECT sz, data FROM sqlar WHERE content_hash = ? LIMIT 1", "0" * 64) do |rs|
        rs.each { rs.read(Int32, Int32, Int32, String).tap { |row| plan << row[3] } }
      end
      plan.join(" ").should contain("sqlar_content_hash_idx")
    end
  end
end
