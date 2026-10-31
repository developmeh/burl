require "./spec_helper"
require "../src/burl_ui/edit_controller"

# A live note moved or restored into the Archive is refused, as creating
# one there is (Paul, plan 280, 2026-10-31: "Refuse it"). Every move in
# the app funnels through `EditController#perform_move` to `Notes#move`,
# which refuses, so each way in is driven here: a drag
# (`move_selected_to`), Tab, a reorder, and the undo of a delete.
#
# Helpers carry an `a2_` prefix: the UI spec is one binary, and a
# private def sharing another file's name is silently replaced.

private def a2_controller_for(notes : Burl::Notes, select_id : Int64) : Burl::UI::EditController
  tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
  tree.reveal(select_id)
  tree.select_item(select_id)
  Burl::UI::EditController.new(notes, tree)
end

private def a2_place(notes : Burl::Notes, id : Int64) : {Int64?, String, Bool}
  note = notes.find(id).not_nil!
  {note.parent_id, note.sort_key, note.archived?}
end

describe "plan 280: a live note cannot be moved into the Archive" do
  it "refuses a drag onto an archived note and leaves nothing to undo" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      folder = notes.create(nil, "Folder")
      loose = notes.create(nil, "Loose")
      Burl::Archive.archive!(notes, folder.id)
      before = a2_place(notes, loose.id)

      ctl = a2_controller_for(notes, loose.id)
      expect_raises(Burl::ReadOnly::Refused) do
        ctl.move_selected_to(folder.id, notes.next_sort_key(folder.id))
      end
      a2_place(notes, loose.id).should eq(before)
      ctl.can_undo?.should be_false
    end
  end

  # Tab makes the previous sibling the parent. The Archive section is
  # appended last among the roots, so a root made after it has the
  # section as its previous sibling.
  it "refuses Tab under the Archive section" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      folder = notes.create(nil, "Folder")
      Burl::Archive.archive!(notes, folder.id)
      loose = notes.create(nil, "Loose")
      section = notes.archive_section!
      # Setup control: the section is the sibling just above.
      roots = notes.children(nil).map(&.id)
      roots.index(section.id).not_nil!.should eq(roots.index(loose.id).not_nil! - 1)
      before = a2_place(notes, loose.id)

      ctl = a2_controller_for(notes, loose.id)
      expect_raises(Burl::ReadOnly::Refused) { ctl.indent_selected }
      a2_place(notes, loose.id).should eq(before)
    end
  end

  # A live note can only already be inside the Archive in a file
  # archived before #564, or by a drain's flag-only write. Reordering it
  # is a move under an archived note, so it is refused with the rest.
  it "refuses a reorder of a live note left inside an archived folder" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      folder = notes.create(nil, "Old folder")
      first = notes.create(folder.id, "First")
      notes.create(folder.id, "Second")
      raw = Burl::Notes.new(db.db, bypass: Burl::ReadOnly::Bypass::Drain)
      section = notes.archive_section!
      raw.move(folder.id, section.id, notes.next_sort_key(section.id))
      raw.set_archived(folder.id, true)
      before = a2_place(notes, first.id)

      ctl = a2_controller_for(notes, first.id)
      expect_raises(Burl::ReadOnly::Refused) { ctl.reorder_selected(1) }
      a2_place(notes, first.id).should eq(before)
    end
  end

  it "still moves a live note anywhere outside the Archive" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      other = notes.create(nil, "Other")
      loose = notes.create(nil, "Loose")

      ctl = a2_controller_for(notes, loose.id)
      ctl.move_selected_to(other.id, notes.next_sort_key(other.id)).should be_true
      notes.find(loose.id).not_nil!.parent_id.should eq(other.id)
    end
  end
end

describe "plan 280: undoing a delete cannot put a live note inside the Archive" do
  # The folder is archived by another program between the delete and
  # its undo; in this app, the archive's own undo would come first.
  it "refuses the undo when the note's folder was archived since" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      # The section first: SQLite reuses the highest deleted id, and the
      # section made by the archive below would otherwise take the row's.
      notes.archive_section!
      folder = notes.create(nil, "Folder")
      gone = notes.create(folder.id, "Gone")

      ctl = a2_controller_for(notes, gone.id)
      ctl.delete_selected
      notes.find(gone.id).should be_nil
      Burl::Archive.archive!(notes, folder.id)

      expect_raises(Burl::ReadOnly::Refused) { ctl.undo }
      notes.find(gone.id).should be_nil
    end
  end

  # A folder archived before #564 has live children. Its delete's undo
  # replays rows that were there a moment before, so only the top row is
  # asked, and it is archived.
  it "puts back an old archived folder with its live child" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      section = notes.archive_section!
      folder = notes.create(nil, "Old folder")
      child = notes.create(folder.id, "Old child")
      raw = Burl::Notes.new(db.db, bypass: Burl::ReadOnly::Bypass::Drain)
      raw.move(folder.id, section.id, notes.next_sort_key(section.id))
      raw.set_archived(folder.id, true)

      ctl = a2_controller_for(notes, folder.id)
      ctl.delete_selected
      notes.find(child.id).should be_nil

      ctl.undo.should be_true
      back = notes.find(child.id).not_nil!
      back.parent_id.should eq(folder.id)
      back.archived?.should be_false
    end
  end

  it "puts the note back when its folder is still live" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      folder = notes.create(nil, "Folder")
      gone = notes.create(folder.id, "Gone")

      ctl = a2_controller_for(notes, gone.id)
      ctl.delete_selected
      notes.find(gone.id).should be_nil

      ctl.undo.should be_true
      notes.find(gone.id).not_nil!.parent_id.should eq(folder.id)
    end
  end
end
