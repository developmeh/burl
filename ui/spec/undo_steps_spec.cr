require "./spec_helper"
require "../src/burl_ui/edit_controller"

# UNDOSTEPS (plan 285 DELETEGUARD, REVIEW 2082 Q2): Delete for good and
# Empty Deleted drop only the undo steps that name a note they removed.
# Ctrl+Z still takes back everything else, in order.

private def us_world(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    ctl = Burl::UI::EditController.new(notes, RaylibWidgets::TreeView(Burl::Note).new(notes.all))
    yield ctl, notes
  end
end

private def us_select(ctl : Burl::UI::EditController, notes : Burl::Notes, id : Int64) : Nil
  notes.ancestors(id).each { |a| ctl.tree.expand(a.id) }
  ctl.tree.select_item(id)
  ctl.tree.selected_row.not_nil!.item.id.should eq(id)
end

# A root note made outside the controller, so it pushes no step of its
# own and each example counts only the steps it means to.
private def us_root(ctl : Burl::UI::EditController, notes : Burl::Notes, title : String) : Int64
  id = notes.create(nil, title, "body").id
  ctl.tree.replace_items(notes.all)
  id
end

# Undoes until the stack is empty and answers how many steps ran. Any
# step that reaches a removed note raises here, which is the failure this
# file exists to catch.
private def us_undo_all(ctl : Burl::UI::EditController) : Int32
  count = 0
  while ctl.undo
    count += 1
  end
  count
end

describe "EditController undo steps across a delete for good" do
  it "keeps the steps that name no removed note, and undoes them in order" do
    us_world do |ctl, notes|
      a = us_root(ctl, notes, "A")
      b = us_root(ctl, notes, "B")
      us_select(ctl, notes, b)
      ctl.rename_selected("B2")
      ctl.trash_note!(notes.find(a).not_nil!)

      ctl.purge_note!(notes.find(a).not_nil!)
      notes.find(a).should be_nil

      ctl.undo.should be_true
      notes.find(b).not_nil!.title.should eq("B")
      ctl.undo.should be_false
    end
  end

  # Every verb that pushes a step, some on the note purged and some not.
  # Only the three steps that never reach P or C survive, and each undoes
  # cleanly: a step that forgot a note it reaches would survive and raise.
  it "runs every verb, purges, and undoes what is left without a failure" do
    us_world do |ctl, notes|
      p = us_root(ctl, notes, "P")
      q = us_root(ctl, notes, "Q")
      r = us_root(ctl, notes, "R")
      us_select(ctl, notes, p)
      c = ctl.create_child_of_selected("C").not_nil!.id
      us_select(ctl, notes, c)
      ctl.rename_selected("C2")
      us_select(ctl, notes, q)
      ctl.move_selected_to(r, notes.next_sort_key(r)).should be_true
      us_select(ctl, notes, q)
      ctl.rename_selected("Q2")
      us_select(ctl, notes, r)
      ctl.archive_selected.should_not be_nil
      ctl.trash_note!(notes.find(c).not_nil!)
      ctl.restore_note!(notes.find(c).not_nil!)
      ctl.trash_note!(notes.find(p).not_nil!)

      ctl.purge_note!(notes.find(p).not_nil!)
      notes.find(c).should be_nil

      us_undo_all(ctl).should eq(3)
      notes.find(r).not_nil!.archived?.should be_false
      notes.find(q).not_nil!.title.should eq("Q")
      notes.find(q).not_nil!.parent_id.should be_nil
    end
  end

  it "keeps a redo step that names no removed note" do
    us_world do |ctl, notes|
      a = us_root(ctl, notes, "A")
      b = us_root(ctl, notes, "B")
      ctl.trash_note!(notes.find(a).not_nil!)
      us_select(ctl, notes, b)
      ctl.rename_selected("B2")
      ctl.undo.should be_true

      ctl.purge_note!(notes.find(a).not_nil!)
      ctl.redo.should be_true
      notes.find(b).not_nil!.title.should eq("B2")
    end
  end

  # The child's delete names its old parent: undoing it would move C back
  # under P, which is gone.
  it "drops a delete whose old parent was deleted for good after it" do
    us_world do |ctl, notes|
      p = us_root(ctl, notes, "P")
      c = notes.create(p, "C", "body").id
      ctl.tree.replace_items(notes.all)
      ctl.trash_note!(notes.find(c).not_nil!)
      ctl.trash_note!(notes.find(p).not_nil!)

      ctl.purge_note!(notes.find(p).not_nil!)
      us_undo_all(ctl).should eq(0)
      Burl::Deleted.deleted?(notes, c).should be_true
    end
  end

  it "drops a redo step that names a removed note" do
    us_world do |ctl, notes|
      a = us_root(ctl, notes, "A")
      ctl.trash_note!(notes.find(a).not_nil!)
      ctl.restore_note!(notes.find(a).not_nil!)
      ctl.undo.should be_true

      ctl.purge_note!(notes.find(a).not_nil!)
      ctl.redo.should be_false
    end
  end

  it "drops a step that cannot name its notes on any delete for good" do
    us_world do |ctl, notes|
      a = us_root(ctl, notes, "A")
      ctl.trash_note!(notes.find(a).not_nil!)
      ctl.push_run("run", -> { nil }, -> { nil })
      ctl.purge_note!(notes.find(a).not_nil!)
      ctl.undo_top?("run").should be_false
    end
  end

  it "empties Deleted and keeps every step that names none of what went" do
    us_world do |ctl, notes|
      a = us_root(ctl, notes, "A")
      b = us_root(ctl, notes, "B")
      ctl.trash_note!(notes.find(a).not_nil!)
      us_select(ctl, notes, b)
      ctl.rename_selected("B2")

      ctl.empty_deleted!.should eq(1)
      ctl.undo.should be_true
      notes.find(b).not_nil!.title.should eq("B")
    end
  end
end
