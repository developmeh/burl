require "./spec_helper"

# Plan 285's backlog (lane-readonly, 2026-10-07; lane-285b): a revert
# restores the whole state at its root, the archive flag included, and
# the note's extension with it. The store has carried both since
# `burl-note-v6`, but `Checkout` wrote neither, so its equality gate
# refused any revert across a change to them ("rebuilt to X, not Y"),
# safely, but the person could not go back.
describe "Checkout.revert! across an archive (plan 285, lane-285b)" do
  it "reverts to a root from before an archive: the note is live again, where it was" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      parent = notes.create(nil, "Parent", body: "")
      note = notes.create(parent.id, "A", body: "one")
      db.save
      target = db.merkle.retain!("before archive")
      Burl::Archive.archive!(notes, note.id)
      db.save
      # The fixture fired: the note is archived, and somewhere else.
      archived = notes.find(note.id).not_nil!
      archived.archived?.should be_true
      archived.parent_id.should_not eq(parent.id)

      Burl::Checkout.revert!(db, target)

      back = notes.find(note.id).not_nil!
      {back.archived?, back.parent_id, back.body}.should eq({false, parent.id, "one"})
    end
  end

  it "reverts to a root from after an archive: the note is archived again, in the Archive" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "A", body: "one")
      Burl::Archive.archive!(notes, note.id)
      db.save
      target = db.merkle.retain!("archived")
      archived_at = notes.find(note.id).not_nil!.parent_id
      # Un-archive as the editor does: the move out and the flag, together.
      notes.atomically do
        notes.move(note.id, nil, notes.next_sort_key(nil))
        notes.set_archived(note.id, false)
      end
      db.save
      notes.find(note.id).not_nil!.archived?.should be_false

      Burl::Checkout.revert!(db, target)

      back = notes.find(note.id).not_nil!
      {back.archived?, back.parent_id}.should eq({true, archived_at})
    end
  end

  it "reverts a note's extension to the root's" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Code", body: "puts 1", format: "code")
      notes.set_extension(note.id, ".cr")
      db.save
      target = db.merkle.retain!("crystal")
      notes.set_extension(note.id, ".py")
      db.save

      Burl::Checkout.revert!(db, target)

      notes.find(note.id).not_nil!.extension.should eq(".cr")
    end
  end
end
