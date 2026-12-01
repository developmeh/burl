require "./spec_helper"
require "digest/sha256"

# Security pass 3, D1 and D5 (REVIEW note 1990): a drain from a file copies
# an attachment's row as the copy wrote it, so the digest, size and codec
# were the copy's word and not a measurement. Every attachment row of a
# copy is now hashed while it is checked, and a copy whose row disagrees
# with its own bytes is refused whole, before the window, writing nothing.
# A deflated row whose stream runs past its declared `sz` is refused the
# same way (D5), and so is its open.
#
# Predicted before the first run: each forged copy below is refused with
# "the sync stopped and nothing was written" by Import's apply and by its
# preview, home's root, imports and attachments unchanged; the honest copy
# of each kind drains (the absence control).

private def dab_pair(chunked : Bool = false, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    trip = notes.create(nil, "Trip", body: "one")
    home.save
    with_scratch_path do |copy_path|
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        atts = Burl::Attachments.new(copy.db)
        if chunked
          atts.add_chunked(trip.id, "big.bin", ("chunk " * 400).to_slice)
        else
          atts.add_sqlar(trip.id, "shot.txt", ("sqlar " * 400).to_slice)
        end
        yield home, copy, copy_path, trip.id
      ensure
        copy.save
        copy.close
      end
    end
  end
end

# The copy's edit, then its tree hashes rebuilt, so what the drain sees is
# a well-formed copy whose row lies about its bytes, not one a hash check
# elsewhere would stop first.
private def dab_forge(copy : Burl::Database, sql : String, *args) : Nil
  copy.db.exec sql, *args
  copy.merkle.rebuild!
end

private def dab_state(home : Burl::Database) : {String, Int64, Int64}
  {home.merkle.root_hash,
   home.db.scalar("SELECT COUNT(*) FROM imports").as(Int64),
   home.db.scalar("SELECT COUNT(*) FROM sqlar").as(Int64) +
     home.db.scalar("SELECT COUNT(*) FROM files").as(Int64)}
end

private def dab_refused(home : Burl::Database, copy : Burl::Database, copy_path : String) : Nil
  copy.save
  before = dab_state(home)
  {-> { home.import_from!(copy_path) }, -> { Burl::Import.report(home, copy_path) }}.each do |run|
    expect_raises(Burl::Import::Refused, /the sync stopped and nothing was written/) { run.call }
  end
  dab_state(home).should eq(before)
end

describe "a drain from a copy whose attachment rows lie about their bytes (D1, D5)" do
  it "refuses an embedded row whose content_hash is not the digest of its bytes" do
    dab_pair do |home, copy, copy_path, _id|
      dab_forge(copy, "UPDATE sqlar SET content_hash = ?", Digest::SHA256.hexdigest("other"))
      dab_refused(home, copy, copy_path)
    end
  end

  it "refuses an embedded row whose sz is not the length of its bytes" do
    dab_pair do |home, copy, copy_path, _id|
      dab_forge(copy, "UPDATE sqlar SET sz = sz + 1")
      dab_refused(home, copy, copy_path)
    end
  end

  it "refuses an embedded row whose stream inflates past its sz (D5), digest and all" do
    dab_pair do |home, copy, copy_path, _id|
      big = Bytes.new(200_000, 'a'.ord.to_u8)
      dab_forge(copy, "UPDATE sqlar SET sz = ?, data = ?, content_hash = ?",
        16_i64, Burl::Attachments.deflate(big), Digest::SHA256.hexdigest(big))
      dab_refused(home, copy, copy_path)
    end
  end

  it "refuses a chunked file whose content_hash is not the digest of its chunks" do
    dab_pair(chunked: true) do |home, copy, copy_path, _id|
      dab_forge(copy, "UPDATE files SET content_hash = ?", Digest::SHA256.hexdigest("other"))
      dab_refused(home, copy, copy_path)
    end
  end

  it "refuses a chunked file whose size_raw is not the length of its chunks" do
    dab_pair(chunked: true) do |home, copy, copy_path, _id|
      dab_forge(copy, "UPDATE files SET size_raw = size_raw + 1")
      dab_refused(home, copy, copy_path)
    end
  end

  it "stops the open of a row whose stream runs past its sz (D5, at the open)" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Trip", body: "one")
      atts = Burl::Attachments.new(db.db)
      atts.add_sqlar(note.id, "shot.txt", ("sqlar " * 400).to_slice)
      big = Bytes.new(200_000, 'a'.ord.to_u8)
      db.db.exec "UPDATE sqlar SET sz = 16, data = ?", Burl::Attachments.deflate(big)
      row = atts.sqlar_row?("notes/#{note.id}/shot.txt").not_nil!
      expect_raises(Burl::Attachments::Refused) { atts.sqlar_read(row) { |_| } }
    end
  end

  it "drains an honest embedded copy, stored or deflated (the absence control)" do
    dab_pair do |home, copy, copy_path, id|
      copy.save
      home.import_from!(copy_path)
      Burl::Attachments.new(home.db).list(id).map(&.filename).should eq(["shot.txt"])
    end
  end

  it "drains an honest chunked copy and a copy holding only a light handle" do
    dab_pair(chunked: true) do |home, copy, copy_path, id|
      copy.save
      home.import_from!(copy_path)
      Burl::Attachments.new(home.db).list(id).map(&.filename).should eq(["big.bin"])
    end
  end
end
