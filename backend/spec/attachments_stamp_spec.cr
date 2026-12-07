require "./spec_helper"

# Plan 2184 RECORDS-9a: `Attachments.embedded_on_note?`, which burl-ui's
# stamp asks before attaching a picture (`store_stamp_picture!`), answers
# what the stamp's own query answered: an embedded file with those bytes
# on that note, and nothing else.
describe "Burl::Attachments.embedded_on_note? (plan 2184, RECORDS-9a)" do
  it "is true only for an embedded file with those bytes on that note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      here = notes.create(nil, "Here", body: "x").id
      there = notes.create(nil, "There", body: "y").id
      files = Burl::Attachments.new(db.db)
      picture = "a picture".to_slice
      chunked = "a chunked picture".to_slice
      files.add(here, "pic.png", picture)
      files.add_chunked(here, "big.png", chunked)
      digest = Burl::Attachments.content_digest(picture)
      Burl::Attachments.embedded_on_note?(db.db, here, digest).should be_true
      Burl::Attachments.embedded_on_note?(db.db, there, digest).should be_false
      Burl::Attachments.embedded_on_note?(db.db, here, "0" * 64).should be_false
      # A chunked file holding the bytes is not an embedded one.
      Burl::Attachments.embedded_on_note?(db.db, here, Burl::Attachments.content_digest(chunked)).should be_false
    end
  end
end
