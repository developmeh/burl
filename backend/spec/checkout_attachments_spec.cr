require "./spec_helper"

# Slice REVERTATTACH (note 1981). A revert to a history root has to put
# back the attachments of a note it re-creates, or say which files it
# cannot. Until then `Checkout.apply!` rebuilt such a note without them and
# the hash gate in `Checkout.revert!` refused, whatever the target held.

private BYTES = Bytes.new(2_000) { |i| (i % 11).to_u8 }

# The name of the history root the delete of `note` retained.
private def delete_root(db, note) : String
  db.db.query_one("SELECT name FROM merkle_roots WHERE kind = 'history' AND reason = ?",
    "delete #{note.stable_id}", as: String)
end

describe Burl::Checkout do
  it "brings a re-created note's attachment back when another note holds the same bytes" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      attachments = Burl::Attachments.new(db.db)
      a = notes.create(nil, "Note A")
      b = notes.create(nil, "Note B")
      attachments.add(a.id, "a.png", BYTES, "image/png")
      attachments.add(b.id, "a.png", BYTES, "image/png")

      notes.delete(a.id)
      name = delete_root(db, a)
      db.revert_to!(name)

      back = notes.resolve_stable_id(a.stable_id).not_nil!
      listed = attachments.list(back)
      listed.map(&.filename).should eq(["a.png"])
      Burl::Attachments.content_digest(attachments.open_bytes(listed.first)).should eq(Burl::Attachments.content_digest(BYTES))
      db.merkle.root_hash.should eq(db.merkle.root_hash_named(name))
    end
  end

  it "refuses before writing, naming the note and file, when the bytes are gone" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      attachments = Burl::Attachments.new(db.db)
      a = notes.create(nil, "Only A")
      attachments.add(a.id, "lost.png", BYTES, "image/png")

      notes.delete(a.id)
      name = delete_root(db, a)
      before = db.merkle.root_hash

      error = expect_raises(Burl::Checkout::Error) { db.revert_to!(name) }
      error.message.to_s.should contain("Only A")
      error.message.to_s.should contain("lost.png")
      error.message.to_s.should_not contain("rebuilt to")
      db.merkle.root_hash.should eq(before)
    end
  end
end
