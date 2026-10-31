require "./spec_helper"
require "../src/burl_ui/edit_controller"

# Taking a folder back out of the Archive brings its whole subtree back,
# including a note that was archived on its own before the folder was:
# "bring everything back; the earlier note comes back editable and you
# archive it again by hand" (#564, Paul on plan 280, 2026-10-31, option
# 3). Nothing records which archive set a flag, and the ruling chose not
# to record it.
#
# A note "archived on its own before" can only still be inside a live
# folder by the flag-only paths -- `Conflicts.resolve!` and a drain's
# scalar write (#562) -- because `Archive.archive!` moves the note it
# archives to the top of the Archive. So the fixture sets that flag with
# `Notes#set_archived`, the same call those paths make.

private def controller_for(notes : Burl::Notes, select_id : Int64) : Burl::UI::EditController
  tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
  tree.reveal(select_id)
  tree.select_item(select_id)
  Burl::UI::EditController.new(notes, tree)
end

private def flags(notes : Burl::Notes, ids : Enumerable(Int64)) : Array(Bool)
  ids.map { |id| notes.find(id).not_nil!.archived? }.to_a
end

# Folder > Child > Grandchild, with Earlier (flag-only archived) under
# Child.
private def with_folder(db : Burl::Database, &)
  notes = Burl::Notes.new(db.db)
  folder = notes.create(nil, "Folder")
  child = notes.create(folder.id, "Child")
  grandchild = notes.create(child.id, "Grandchild")
  earlier = notes.create(child.id, "Earlier")
  notes.set_archived(earlier.id, true)
  yield notes, folder, child, grandchild, earlier
end

describe "#564: a folder leaving the Archive brings its subtree back" do
  it "clears the whole subtree on a move out, the earlier-archived note included, and undo puts it back" do
    with_test_db do |db|
      with_folder(db) do |notes, folder, child, grandchild, earlier|
        ids = {folder.id, child.id, grandchild.id, earlier.id}
        Burl::Archive.archive!(notes, folder.id)
        # Setup control: the cascade archived all four.
        flags(notes, ids).should eq([true, true, true, true])
        section = notes.archive_section!.id

        ctl = controller_for(notes, folder.id)
        ctl.move_selected_to(nil, notes.next_sort_key(nil)).should be_true

        notes.find(folder.id).not_nil!.parent_id.should be_nil
        # The ruling's arm: Earlier comes back live with the rest.
        flags(notes, ids).should eq([false, false, false, false])
        # Live means writable, asserted through a writer.
        notes.set_body(earlier.id, "edited again")

        ctl.undo
        notes.find(folder.id).not_nil!.parent_id.should eq(section)
        flags(notes, ids).should eq([true, true, true, true])

        ctl.redo
        flags(notes, ids).should eq([false, false, false, false])
      end
    end
  end

  # A descendant taken out on its own: it and its subtree come back,
  # and the folder it left stays archived.
  it "clears only the moved note's subtree when a descendant is taken out alone" do
    with_test_db do |db|
      with_folder(db) do |notes, folder, child, grandchild, earlier|
        Burl::Archive.archive!(notes, folder.id)

        ctl = controller_for(notes, child.id)
        ctl.move_selected_to(nil, notes.next_sort_key(nil)).should be_true

        flags(notes, {child.id, grandchild.id, earlier.id}).should eq([false, false, false])
        flags(notes, {folder.id}).should eq([true])
      end
    end
  end

  # The archive gesture's undo is a restore, not an un-archive: it puts
  # back the state before the gesture, which had Earlier archived and
  # the rest live.
  it "the gesture archives the subtree and its undo restores each note's own earlier flag" do
    with_test_db do |db|
      with_folder(db) do |notes, folder, child, grandchild, earlier|
        ids = {folder.id, child.id, grandchild.id, earlier.id}
        # Setup control: only Earlier is archived before the gesture.
        flags(notes, ids).should eq([false, false, false, true])

        ctl = controller_for(notes, folder.id)
        ctl.archive_selected.should_not be_nil
        flags(notes, ids).should eq([true, true, true, true])

        ctl.undo
        notes.find(folder.id).not_nil!.parent_id.should be_nil
        flags(notes, ids).should eq([false, false, false, true])

        ctl.redo
        flags(notes, ids).should eq([true, true, true, true])
      end
    end
  end

  # The undo after a redo clears what that redo flagged, not the first
  # archive's list. A note another program adds under the folder between
  # the undo and the redo is flagged by the redo, so the next undo has to
  # clear it too (burl-support's break pass, L1).
  it "the undo after a redo clears a note added between the undo and the redo" do
    with_test_db do |db|
      with_folder(db) do |notes, folder, _, _, _|
        ctl = controller_for(notes, folder.id)
        ctl.archive_selected.should_not be_nil
        ctl.undo
        # Written straight to the notes, as another program would: the
        # controller's redo stack survives it.
        added = notes.create(folder.id, "Added between")

        ctl.redo
        flags(notes, {added.id}).should eq([true]) # setup control: the redo flagged it
        ctl.undo
        flags(notes, {added.id, folder.id}).should eq([false, false])
      end
    end
  end
end
