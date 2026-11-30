require "./spec_helper"

# Incident 2026-11-30 (burl.burl note 1977), v1.80.0: undoing a note delete
# the way `Burl::UI::EditController#delete_note!` does it -- capture the
# subtree, its blocks, guidance and attachments, `Notes#delete`, then `Notes#restore_subtree`.
# The first two examples are red at v1.80.0 (3e0061256); UNDOATTACH was added with the fix.
private def undo_a_delete(notes : Burl::Notes, root : Burl::Note) : Nil
  captured = [root] + notes.subtree(root.id, 1_000_000)
  blocks = notes.subtree_blocks(root.id).group_by(&.note_id)
  guidance = notes.subtree_guidance(root.id)
  attachments = notes.subtree_attachments(root.id)
  notes.delete(root.id)
  notes.restore_subtree(captured, blocks, guidance, attachments)
end

describe "undo of a delete (incident 2026-11-30)" do
  it "UNDOGUIDANCE: brings the guidance of the note and of its subtree back" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      work = notes.create(nil, "Work")
      plans = notes.create(work.id, "Plans")
      Burl::Guidance.new(db.db).set(work.id, ["Rule one", "Rule two"])
      Burl::Guidance.new(db.db).set(plans.id, ["Inner rule"])
      before = db.merkle.hash_of(work.id)
      undo_a_delete(notes, work)
      Burl::Guidance.new(db.db).of(work.id).map(&.text).should eq(["Rule one", "Rule two"])
      Burl::Guidance.new(db.db).of(plans.id).map(&.text).should eq(["Inner rule"])
      db.merkle.hash_of(work.id).should eq(before)
    end
  end

  it "UNDOPINS: leaves a note that was never deleted byte for byte as it was" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      work = notes.create(nil, "Work")
      # Written after Work exists, so nothing has bound its links yet --
      # the state every MCP-written referrer is in.
      journal = notes.create(nil, "Journal", body: "see [[Work]] and the example `[[Work|w]]`")
      body_before = notes.find(journal.id).not_nil!.body
      hash_before = db.merkle.hash_of(journal.id)
      undo_a_delete(notes, work)
      notes.find(journal.id).not_nil!.body.should eq(body_before)
      db.merkle.hash_of(journal.id).should eq(hash_before)
    end
  end

  it "UNDOATTACH: brings an embedded attachment back, bytes and hash included" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      work = notes.create(nil, "Work")
      bytes = Bytes.new(2048) { |i| (i % 251).to_u8 }
      Burl::Attachments.new(db.db).add(work.id, "a.png", bytes, "image/png")
      before = db.merkle.hash_of(work.id)
      undo_a_delete(notes, work)
      store = Burl::Attachments.new(db.db)
      listed = store.list(work.id)
      listed.map(&.filename).should eq(["a.png"])
      store.open_bytes(listed.first).should eq(bytes)
      db.merkle.hash_of(work.id).should eq(before)
    end
  end
end
