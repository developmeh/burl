require "./spec_helper"
require "../src/burl_ui/edit_controller"

# Plan 285 backlog (b), lane-unarchiveone: moving a note out of the
# Archive is a move AND the archived flag, and so are its undo, the
# archive gesture's undo, and `Archive.archive!` itself. They used to be
# two write windows: a refusal of the second (a held lock, say) left an
# archived=1 note OUTSIDE the Archive -- the state archive.cr says nothing
# can reach -- or a live note inside it. Each is one `Notes#atomically`
# window now, so a refusal leaves neither half.
#
# The refusal is modelled by a `Notes` whose `set_archived` raises on
# demand: the flag write is always the second half, so this is a refusal
# landing exactly between the two writes of the old shape.

private class FlagRefused < Exception
end

private class RefusingNotes < Burl::Notes
  property refuse_flag = false

  def set_archived(id : Int64, archived : Bool) : Nil
    raise FlagRefused.new("set_archived refused") if @refuse_flag
    super
  end
end

private def state_of(notes : Burl::Notes, id : Int64) : {Int64?, Bool, String?}
  note, hash = notes.find_with_hash(id).not_nil!
  {note.parent_id, note.archived?, hash}
end

private def controller_for(notes : Burl::Notes, select_id : Int64) : Burl::UI::EditController
  tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
  tree.reveal(select_id)
  tree.select_item(select_id)
  Burl::UI::EditController.new(notes, tree)
end

describe "Archiving and un-archiving are one write window (plan 285 b)" do
  it "a refused flag leaves a note dragged out of the Archive unmoved and archived" do
    with_test_db do |db|
      notes = RefusingNotes.new(db.db)
      note = notes.create(nil, "Retired")
      Burl::Archive.archive!(notes, note.id)
      before = state_of(notes, note.id)
      before[1].should be_true # setup control: archived, inside the section

      ctl = controller_for(notes, note.id)
      notes.refuse_flag = true
      expect_raises(FlagRefused) { ctl.move_selected_to(nil, notes.next_sort_key(nil)) }
      state_of(notes, note.id).should eq(before)
    end
  end

  it "a refused flag leaves the undo of an un-archive undone in neither half" do
    with_test_db do |db|
      notes = RefusingNotes.new(db.db)
      note = notes.create(nil, "Retired")
      Burl::Archive.archive!(notes, note.id)
      ctl = controller_for(notes, note.id)
      ctl.move_selected_to(nil, notes.next_sort_key(nil))
      before = state_of(notes, note.id)
      before[0].should be_nil # setup control: out at the root, live
      before[1].should be_false

      notes.refuse_flag = true
      expect_raises(FlagRefused) { ctl.undo }
      state_of(notes, note.id).should eq(before)
    end
  end

  it "a refused flag leaves the undo of the archive gesture undone in neither half" do
    with_test_db do |db|
      notes = RefusingNotes.new(db.db)
      note = notes.create(nil, "Settled")
      ctl = controller_for(notes, note.id)
      ctl.archive_selected
      before = state_of(notes, note.id)
      before[1].should be_true # setup control: the gesture archived it

      notes.refuse_flag = true
      expect_raises(FlagRefused) { ctl.undo }
      state_of(notes, note.id).should eq(before)
    end
  end

  it "a refused flag leaves Archive.archive! with nothing moved" do
    with_test_db do |db|
      notes = RefusingNotes.new(db.db)
      note = notes.create(nil, "Settled")
      notes.archive_section! # the section exists before, so only the note can move
      before = state_of(notes, note.id)

      notes.refuse_flag = true
      expect_raises(FlagRefused) { Burl::Archive.archive!(notes, note.id) }
      state_of(notes, note.id).should eq(before)
    end
  end

  # The positive control: with nothing refused, each path does both halves.
  it "does both halves when nothing is refused" do
    with_test_db do |db|
      notes = RefusingNotes.new(db.db)
      note = notes.create(nil, "Settled")
      Burl::Archive.archive!(notes, note.id)
      after = notes.find(note.id).not_nil!
      {after.parent_id == notes.archive_section!.id, after.archived?}.should eq({true, true})

      ctl = controller_for(notes, note.id)
      ctl.move_selected_to(nil, notes.next_sort_key(nil))
      out = notes.find(note.id).not_nil!
      {out.parent_id, out.archived?}.should eq({nil, false})
    end
  end
end
