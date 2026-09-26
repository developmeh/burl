require "./spec_helper"

# `Guidance`'s three writers commit their rows and rehash the note in ONE
# transaction (`#set`, both `#set_line`s). They used to commit the rows
# and call `@merkle.touch!` after the transaction closed, so a `touch!`
# that raised left the rows new and the object stale. `#accepted?` asks
# the OBJECT, so the stale hash still matched: the person saw their new
# text with the accept strip down -- told they had approved text they had
# not -- while a model was handed the old text.
#
# State is read back the way burl-ui builds it (`App#build_guidance_view`,
# app.cr): `own` is the ROWS (`#of`), `own_accepted` asks `#accepted?` of
# the OBJECT (`#object_for`). The accept strip is up iff `!own_accepted`.

private class InjectedTouchFailure < Exception
end

private class TouchFailsMerkle < Burl::Merkle
  property armed = false

  def touch!(note_id : Int64?) : String
    raise InjectedTouchFailure.new("injected: the rehash failed") if armed
    super
  end
end

private record View, own : Array(String), accepted : Bool, cascade_text : String?, complete : Bool

private def ui_view(guidance : Burl::Guidance, notes : Burl::Notes, note_id : Int64) : View
  own = guidance.of(note_id).map(&.text)
  object = guidance.object_for(note_id)
  sid = notes.find(note_id).not_nil!.stable_id
  accepted = object ? guidance.accepted?(sid, object.hash) : false
  cascade = guidance.cascade(note_id)
  View.new(own, accepted, cascade.text, cascade.complete?)
end

private def with_accepted_guidance(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "Alpha", body: "a")
    merkle = TouchFailsMerkle.new(db.db)
    guidance = Burl::Guidance.new(db.db, merkle: merkle)
    guidance.set(note.id, ["be kind"])
    guidance.accept!(note.id).should_not be_nil
    yield guidance, notes, note, merkle, db
  end
end

# The edit either happened, or it did not: after a failed rehash the rows
# are the ones that were approved, the strip is down because they ARE
# approved, and a model gets the same text the person sees.
private def still_the_approved_text(v : View) : Nil
  v.own.should eq ["be kind"]
  v.accepted.should be_true
  v.complete.should be_true
  v.cascade_text.should eq "be kind"
end

describe "Guidance's writers and the rehash, in one transaction" do
  it "un-accepts on an edit that completes: the strip comes back" do
    with_accepted_guidance do |guidance, notes, note, _, _|
      guidance.set(note.id, ["be cruel"])
      v = ui_view(guidance, notes, note.id)
      v.own.should eq ["be cruel"]
      v.accepted.should be_false
      v.complete.should be_false
    end
  end

  it "#set: a failed rehash rolls the rows back" do
    with_accepted_guidance do |guidance, notes, note, merkle, _|
      merkle.armed = true
      expect_raises(InjectedTouchFailure) { guidance.set(note.id, ["be cruel"]) }
      merkle.armed = false
      still_the_approved_text(ui_view(guidance, notes, note.id))
    end
  end

  it "#set_line (text): a failed rehash rolls the row back" do
    with_accepted_guidance do |guidance, notes, note, merkle, _|
      sid = guidance.of(note.id).first.stable_id
      merkle.armed = true
      expect_raises(InjectedTouchFailure) { guidance.set_line(sid, "be cruel") }
      merkle.armed = false
      still_the_approved_text(ui_view(guidance, notes, note.id))
    end
  end

  it "#set_line (text and spans): a failed rehash rolls the row back" do
    with_accepted_guidance do |guidance, notes, note, merkle, _|
      sid = guidance.of(note.id).first.stable_id
      merkle.armed = true
      expect_raises(InjectedTouchFailure) { guidance.set_line(sid, "be cruel", nil) }
      merkle.armed = false
      still_the_approved_text(ui_view(guidance, notes, note.id))
    end
  end

  # The stale state is still reachable from outside `Guidance` -- raw SQL,
  # a damaged file -- and the next rehash of the note's path repairs it.
  # `Merkle#touch!` walks from the touched note to the root, so an edit to
  # the note itself or to anything under it both reach it.
  it "heals on the note's own next edit" do
    with_accepted_guidance do |guidance, notes, note, _, db|
      db.db.exec "UPDATE guidance_blocks SET text = 'be cruel' WHERE note_id = ?", note.id
      ui_view(guidance, notes, note.id).accepted.should be_true # stale: the window's state
      notes.set_body(note.id, "a, edited")
      v = ui_view(guidance, notes, note.id)
      v.accepted.should be_false
      v.complete.should be_false
    end
  end

  it "heals on a CHILD's edit, because touch! re-hashes every ancestor" do
    with_accepted_guidance do |guidance, notes, note, _, db|
      child = notes.create(note.id, "Child", body: "c")
      db.db.exec "UPDATE guidance_blocks SET text = 'be cruel' WHERE note_id = ?", note.id
      ui_view(guidance, notes, note.id).accepted.should be_true
      notes.set_body(child.id, "c, edited")
      ui_view(guidance, notes, note.id).accepted.should be_false
    end
  end
end
