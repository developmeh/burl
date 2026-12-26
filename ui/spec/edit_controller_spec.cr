require "./spec_helper"
require "../src/burl_ui/edit_controller"

private def controller_over(db : Burl::Database) : Burl::UI::EditController
  notes = Burl::Notes.new(db.db)
  tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
  Burl::UI::EditController.new(notes, tree)
end

describe Burl::UI::EditController do
  it "creates a first root note when nothing is selected yet" do
    with_test_db do |db|
      ctl = controller_over(db)
      note = ctl.create_sibling_after_selected("Root")
      note.should_not be_nil
      ctl.tree.visible_rows.map(&.item.title).should eq(["Root"])
      ctl.tree.selected_row.try(&.item.id).should eq(note.not_nil!.id)
    end
  end

  # The empty tree stopped being a theoretical state when the empty-state
  # screen landed (`app_empty_state.cr`): burl launched with no `.burl`
  # argument now opens against a database with nothing in it, so every
  # binding in `#update_tree` is reachable with no row selected -- a
  # combination nothing had ever been driven into before, since every
  # previous way of starting the app handed it a seeded or existing file.
  #
  # `create_sibling_after_selected` is covered above and is the one that
  # has to *do* something (Enter is what the screen tells the user to
  # press). These are the rest, and the claim is that they are quiet
  # no-ops rather than exceptions: `TreeView#selected_row` answers nil
  # over an empty projection and each method returns on it. Verified live
  # as well -- every one of these keys pressed against the real binary on
  # the empty screen -- but a spec is where it stays verified.
  it "leaves every other edit a no-op on a completely empty tree" do
    with_test_db do |db|
      ctl = controller_over(db)
      ctl.tree.visible_rows.should be_empty
      ctl.tree.selected_row.should be_nil

      ctl.create_child_of_selected.should be_nil
      ctl.rename_selected("Nothing")
      ctl.indent_selected
      ctl.outdent_selected
      ctl.move_selected_to(nil, "V111111")
      ctl.delete_selected
      ctl.undo
      ctl.redo

      ctl.tree.visible_rows.should be_empty
      ctl.can_undo?.should be_false
      ctl.can_redo?.should be_false
    end
  end

  it "creates a sibling after the selected row, same parent" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      a = notes.create(root.id, "A")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.expand(root.id)
      tree.select_item(a.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      inserted = ctl.create_sibling_after_selected("B")

      rows = ctl.tree.visible_rows
      rows.map(&.item.title).should eq(["Root", "A", "B"])
      inserted.not_nil!.parent_id.should eq(root.id)
    end
  end

  it "creates a child of the selected row and expands+selects it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.select_item(root.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      child = ctl.create_child_of_selected("Child")

      ctl.tree.expanded?(root.id).should be_true
      ctl.tree.visible_rows.map(&.item.title).should eq(["Root", "Child"])
      ctl.tree.selected_row.try(&.item.id).should eq(child.not_nil!.id)
    end
  end

  it "renames the selected row" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Old")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.select_item(root.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.rename_selected("New")

      ctl.tree.visible_rows.map(&.item.title).should eq(["New"])
    end
  end

  # Plan 285, BUG NULTITLE: the tree row shows the title as stored, folded,
  # never the one typed. A typed title that folds to the one already
  # stored is no rename at all, and leaves nothing to undo.
  it "shows the stored, folded title in the row, and a rename that folds to the same title is no edit" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Old")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.select_item(root.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.rename_selected("a\tb\n")
      ctl.tree.selected_row.not_nil!.item.title.should eq("a b")
      ctl.can_undo?.should be_true

      ctl.undo
      ctl.can_undo?.should be_false
      ctl.rename_selected("Old\r\n")
      notes.find(root.id).not_nil!.title.should eq("Old")
      ctl.can_undo?.should be_false
    end
  end

  # Undo and redo of a rename restore a title, as `Notes#restore` does,
  # so they never refuse one that folds to nothing. A title stored before
  # the fold can be only control characters; renaming it and undoing put
  # back "", rather than raising `TitleFoldsEmptyError` into the window.
  it "undoes a rename of a pre-fold title that folds to nothing, and redoes it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Prefold")
      db.db.exec("UPDATE notes SET title = ? WHERE id = ?", "\n\t", root.id)
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.select_item(root.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.rename_selected("Named")
      notes.find(root.id).not_nil!.title.should eq("Named")
      ctl.undo.should be_true
      notes.find(root.id).not_nil!.title.should eq("")
      ctl.redo.should be_true
      notes.find(root.id).not_nil!.title.should eq("Named")
    end
  end

  # A typed title that folds to nothing keeps the old one, as the app's
  # rename field already does for "": no rename, nothing to undo.
  it "keeps the old title when the typed one folds to nothing" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Old")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.select_item(root.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.rename_selected("\u0007\n")
      notes.find(root.id).not_nil!.title.should eq("Old")
      ctl.can_undo?.should be_false
    end
  end

  it "indents the selected row under its previous sibling (Tab)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      a = notes.create(root.id, "A")
      b = notes.create(root.id, "B")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.expand(root.id)
      tree.select_item(b.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.indent_selected

      notes.find(b.id).try(&.parent_id).should eq(a.id)
      ctl.tree.expanded?(a.id).should be_true
      ctl.tree.visible_rows.map(&.item.title).should eq(["Root", "A", "B"])
    end
  end

  it "does nothing indenting the first child of its parent" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      a = notes.create(root.id, "A")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.expand(root.id)
      tree.select_item(a.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.indent_selected

      notes.find(a.id).try(&.parent_id).should eq(root.id)
      ctl.can_undo?.should be_false
    end
  end

  it "outdents the selected row to just after its parent (Shift-Tab)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      child = notes.create(root.id, "Child")
      trailing_root = notes.create(nil, "Trailing root")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.expand(root.id)
      tree.select_item(child.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.outdent_selected

      moved = notes.find(child.id).not_nil!
      moved.parent_id.should be_nil
      moved.sort_key.should be > root.sort_key
      moved.sort_key.should be < trailing_root.sort_key
    end
  end

  it "does nothing outdenting an already-root row" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.select_item(root.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.outdent_selected

      ctl.can_undo?.should be_false
    end
  end

  # Alt-Up / Alt-Down. Three siblings rather than two throughout, because
  # two cannot tell "swapped with the neighbour" apart from "moved to the
  # end of the list" -- the middle row passing exactly one of its
  # neighbours is the assertion.
  it "moves the selected row up past its previous sibling (Alt-Up)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      notes.create(root.id, "A")
      b = notes.create(root.id, "B")
      notes.create(root.id, "C")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.expand(root.id)
      tree.select_item(b.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.reorder_selected(-1)

      ctl.tree.visible_rows.map(&.item.title).should eq(["Root", "B", "A", "C"])
      notes.find(b.id).try(&.parent_id).should eq(root.id)
      ctl.tree.selected_row.try(&.item.id).should eq(b.id)
    end
  end

  it "moves the selected row down past its next sibling (Alt-Down)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      notes.create(root.id, "A")
      b = notes.create(root.id, "B")
      notes.create(root.id, "C")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.expand(root.id)
      tree.select_item(b.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.reorder_selected(1)

      ctl.tree.visible_rows.map(&.item.title).should eq(["Root", "A", "C", "B"])
      ctl.tree.selected_row.try(&.item.id).should eq(b.id)
    end
  end

  it "reorders root notes too, where the sibling list has no parent" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "First")
      second = notes.create(nil, "Second")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.select_item(second.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.reorder_selected(-1)

      ctl.tree.visible_rows.map(&.item.title).should eq(["Second", "First"])
      notes.find(second.id).try(&.parent_id).should be_nil
    end
  end

  # The boundaries, both of which have a specific way of going wrong:
  # Crystal's `Array#[]?` counts a negative index from the *end*, so an
  # unguarded `siblings[idx - 1]?` at the top of the list would swap the
  # first row with the last one instead of doing nothing.
  it "does nothing reordering the first sibling up" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      a = notes.create(root.id, "A")
      notes.create(root.id, "B")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.expand(root.id)
      tree.select_item(a.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.reorder_selected(-1)

      ctl.tree.visible_rows.map(&.item.title).should eq(["Root", "A", "B"])
      ctl.can_undo?.should be_false
    end
  end

  it "does nothing reordering the last sibling down" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      notes.create(root.id, "A")
      b = notes.create(root.id, "B")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.expand(root.id)
      tree.select_item(b.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.reorder_selected(1)

      ctl.tree.visible_rows.map(&.item.title).should eq(["Root", "A", "B"])
      ctl.can_undo?.should be_false
    end
  end

  it "does nothing reordering with no selection" do
    with_test_db do |db|
      ctl = controller_over(db)
      ctl.reorder_selected(1)
      ctl.can_undo?.should be_false
    end
  end

  it "reorders past a sibling without disturbing that sibling's own children" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      a = notes.create(root.id, "A")
      notes.create(a.id, "A's child")
      b = notes.create(root.id, "B")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.expand(root.id)
      tree.expand(a.id)
      tree.select_item(b.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.reorder_selected(-1)

      # B jumps the whole of A, subtree included -- reordering siblings
      # moves a branch, not a visible row.
      ctl.tree.visible_rows.map(&.item.title).should eq(["Root", "B", "A", "A's child"])
    end
  end

  it "undoes and redoes a reorder, restoring the original sibling order" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      notes.create(root.id, "A")
      b = notes.create(root.id, "B")
      notes.create(root.id, "C")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.expand(root.id)
      tree.select_item(b.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.reorder_selected(1)
      ctl.tree.visible_rows.map(&.item.title).should eq(["Root", "A", "C", "B"])

      ctl.undo
      ctl.tree.visible_rows.map(&.item.title).should eq(["Root", "A", "B", "C"])

      ctl.redo
      ctl.tree.visible_rows.map(&.item.title).should eq(["Root", "A", "C", "B"])
    end
  end

  it "moves the selected row and keeps it selected, even across a reorder" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      a = notes.create(root.id, "A")
      b = notes.create(root.id, "B")
      trailing_root = notes.create(nil, "Trailing root")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.expand(root.id)
      tree.select_item(a.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      # A drag-to-reparent -- promote A to root, between Root's subtree
      # and Trailing root -- is exactly the shape a keyboard indent/
      # outdent never produces: A's row index drops out from under its
      # own old position (B slides up to take it). `TreeView#replace_items`
      # clamps `@selected` by *index*, not identity, so this is the one
      # case that catches a controller relying on that clamp landing on
      # the right row by accident.
      key = notes.sort_key_between(root.sort_key, trailing_root.sort_key, under: nil)
      ctl.move_selected_to(nil, key)

      moved = notes.find(a.id).not_nil!
      moved.parent_id.should be_nil
      ctl.tree.selected_row.try(&.item.id).should eq(a.id)
      ctl.tree.visible_rows.map(&.item.title).should eq(["Root", "B", "A", "Trailing root"])
    end
  end

  it "reveals and selects a note moved under a leaf, which is now a collapsed parent (#580)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      leaf = notes.create(nil, "Leaf")
      root = notes.create(nil, "Root")
      a = notes.create(root.id, "A")
      trailing_root = notes.create(nil, "Trailing root")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.expand(root.id)
      tree.select_item(a.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.move_selected_to(leaf.id, notes.next_sort_key(leaf.id))

      notes.find(a.id).try(&.parent_id).should eq(leaf.id)
      ctl.tree.expanded?(leaf.id).should be_true
      ctl.tree.selected_row.try(&.item.id).should eq(a.id)
      ctl.tree.visible_rows.map(&.item.title).should eq(["Leaf", "A", "Root", "Trailing root"])
    end
  end

  it "undoes and redoes a move_selected_to" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      other_root = notes.create(nil, "Other root")
      a = notes.create(root.id, "A")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.expand(root.id)
      tree.select_item(a.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.move_selected_to(other_root.id, notes.next_sort_key(other_root.id))
      notes.find(a.id).try(&.parent_id).should eq(other_root.id)

      ctl.undo
      notes.find(a.id).try(&.parent_id).should eq(root.id)

      ctl.redo
      notes.find(a.id).try(&.parent_id).should eq(other_root.id)
    end
  end

  it "deletes the selected row and its subtree" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      child = notes.create(root.id, "Child")
      grandchild = notes.create(child.id, "Grandchild")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.expand(root.id)
      tree.select_item(child.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.delete_selected

      ids = notes.all.map(&.id)
      ids.should_not contain(child.id)
      ids.should_not contain(grandchild.id)
      ids.should contain(root.id)
    end
  end

  it "undoes and redoes a delete, restoring the full subtree" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      child = notes.create(root.id, "Child", body: "child body")
      grandchild = notes.create(child.id, "Grandchild")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.expand(root.id)
      tree.select_item(child.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.delete_selected
      ctl.undo

      restored = notes.all
      restored.map(&.id).should contain(child.id)
      restored.map(&.id).should contain(grandchild.id)
      restored.find! { |n| n.id == child.id }.body.should eq("child body")
      restored.find! { |n| n.id == grandchild.id }.parent_id.should eq(child.id)

      ctl.redo
      notes.all.map(&.id).should_not contain(child.id)
    end
  end

  it "gives a deleted subtree its block identities back, not just its text" do
    # Ticket #46. `links` are re-derived from body text on restore, which
    # is why capturing them would have been the wrong fix (ticket #10);
    # a block's `stable_id` is derived from nothing, it *is* the identity,
    # and it is inside the note's content hash since #40. Restore without
    # it and the subtree comes back textually perfect with fresh block ids
    # and a different hash -- so every peer sees every block deleted and
    # recreated where a delete was undone and nothing happened at all.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      child = notes.create(root.id, "Child", body: "one\ntwo\nthree")
      grandchild = notes.create(child.id, "Grandchild", body: "deep")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.expand(root.id)
      tree.select_item(child.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      before_child = notes.blocks.of(child.id).map(&.stable_id)
      before_grandchild = notes.blocks.of(grandchild.id).map(&.stable_id)
      before_hash = notes.merkle.hash_of(child.id)

      ctl.delete_selected
      ctl.undo

      notes.blocks.of(child.id).map(&.stable_id).should eq(before_child)
      notes.blocks.of(grandchild.id).map(&.stable_id).should eq(before_grandchild)
      notes.blocks.of(child.id).map(&.text).should eq(["one", "two", "three"])
      # Which is the whole point: the same identities hash to the same
      # thing, so an undo puts the tree back rather than producing a new
      # one that says the same words.
      notes.merkle.hash_of(child.id).should eq(before_hash)
      notes.blocks.consistent?.should be_true
      notes.merkle.consistent?.should be_true
    end
  end

  it "undoes and redoes a create" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.select_item(root.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      created = ctl.create_child_of_selected("Child").not_nil!
      ctl.undo
      notes.all.map(&.id).should_not contain(created.id)

      ctl.redo
      restored_ids = notes.all.map(&.id)
      restored_ids.should contain(created.id)
    end
  end

  # Ticket #509, and the test directly above is the reason this is a
  # separate example rather than two more assertions inside it. That one
  # asks whether the id came back, which was true throughout the life of
  # the bug: redo restored the note reliably, and restored it blank.
  #
  # An example is only worth the name if some plausible implementation
  # fails it, so the two below are built against the two fixes that
  # would have looked right. Capturing the creation-time struct fails the
  # body assertion here; capturing the row but rebuilding its blocks from
  # the body text passes here and fails the identities one underneath.
  it "redoes a create with the body the note had when it was undone, not the empty one it was created as" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.select_item(root.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      created = ctl.create_child_of_selected("Child").not_nil!
      # The separating condition, asserted before the gesture rather than
      # argued about after it: the struct `#perform_create` closes over
      # really is empty-bodied. So text coming back out of a redo can
      # only have come from a capture taken later than the create, and
      # the example cannot pass by the fixture happening to agree with
      # the note's initial state.
      created.body.should eq("")

      # The editor's own write path, which is the whole of the ticket.
      # `#set_body_lines` pushes no `Edit`, so after this line the undo
      # stack still holds exactly one entry -- the create -- and knows
      # nothing about the three lines now in the note.
      lines = Array({String?, String}).new
      lines << {nil, "one"}
      lines << {nil, "two"}
      lines << {nil, "three"}
      notes.set_body_lines(created.id, lines)
      notes.find(created.id).not_nil!.body.should eq("one\ntwo\nthree")
      ctl.can_undo?.should be_true

      ctl.undo
      notes.all.map(&.id).should_not contain(created.id)

      ctl.redo
      notes.find(created.id).not_nil!.body.should eq("one\ntwo\nthree")
    end
  end

  # The same gesture asked ticket #46's question, which
  # "gives a deleted subtree its block identities back" asks of the
  # delete path and nothing asked of the create path. A redo that
  # rebuilt the blocks from the body text alone would satisfy the
  # example above completely and still mint new `stable_id`s, which is a
  # different note wearing the same words: every peer reads it as this
  # note's blocks deleted and recreated, where the person at the screen
  # pressed undo and then changed their mind.
  it "gives a re-created note its block identities back, not just its text" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.select_item(root.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      created = ctl.create_child_of_selected("Child").not_nil!
      lines = Array({String?, String}).new
      lines << {nil, "one"}
      lines << {nil, "two"}
      notes.set_body_lines(created.id, lines)

      before_ids = notes.blocks.of(created.id).map(&.stable_id)
      before_hash = notes.merkle.hash_of(created.id)
      # Guards the guard: two blocks really were written, so the
      # comparison below is over something rather than over two empty
      # arrays that would match however the restore was done.
      before_ids.size.should eq(2)

      ctl.undo
      ctl.redo

      notes.blocks.of(created.id).map(&.stable_id).should eq(before_ids)
      notes.blocks.of(created.id).map(&.text).should eq(["one", "two"])
      notes.merkle.hash_of(created.id).should eq(before_hash)
      notes.blocks.consistent?.should be_true
      notes.merkle.consistent?.should be_true
    end
  end

  # The example that actually earns the subtree capture, and the one
  # that would have caught the hole in "a created note is still a leaf
  # when its create is undone".
  #
  # That claim is true of every verb in `EditController` -- each pushes
  # its own `Edit`, so LIFO takes a child's create off the stack first --
  # and it is not the question, because `notes.parent_id` is `ON DELETE
  # CASCADE` and the undo's `#delete` does not care who made the child.
  #
  # `#create_link_picker_note!` is the live case: writing `[[Foo` in a
  # note's body and taking the create calls `Notes#create` with that note
  # as the parent and pushes nothing. The bare `notes.create` below
  # stands in for it deliberately, because what matters is the shape --
  # a child arriving outside the controller -- rather than which surface
  # produced it, and a second such surface would be covered by the same
  # example.
  #
  # It is also the case `#clear_history!` cannot reach: the picker writes
  # on the app's own connection, so `PRAGMA data_version` never moves and
  # the external-change detector never fires.
  it "redoes a create with the children something outside the controller put under it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.select_item(root.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      created = ctl.create_child_of_selected("Child").not_nil!
      # The picker's path: straight to `Notes`, no `Edit` pushed, the
      # note being edited as the parent.
      picked = notes.create(created.id, "Foo")
      lines = Array({String?, String}).new
      lines << {nil, "picked body"}
      notes.set_body_lines(picked.id, lines)
      before_ids = notes.blocks.of(picked.id).map(&.stable_id)
      before_ids.size.should eq(1)
      ctl.can_undo?.should be_true

      ctl.undo
      # The cascade is the mechanism, so assert it fired. Without this
      # line an `undo` that had stopped deleting the subtree at all would
      # satisfy every assertion below for entirely the wrong reason.
      notes.all.map(&.id).should_not contain(picked.id)

      ctl.redo
      # Asked as its own assertion before the `not_nil!` below, so a redo
      # that restores the parent alone fails by name here instead of
      # raising a `NilAssertionError` three lines down -- the difference
      # between a report that says the child was not brought back and one
      # that says something was nil.
      notes.find(picked.id).should_not be_nil
      restored = notes.find(picked.id).not_nil!
      restored.body.should eq("picked body")
      # Still a child of the note it was made under, not re-rooted: a
      # restore that put the subtree back at the top level would return
      # the text and lose the structure.
      restored.parent_id.should eq(created.id)
      notes.blocks.of(picked.id).map(&.stable_id).should eq(before_ids)
      notes.blocks.consistent?.should be_true
      notes.merkle.consistent?.should be_true
    end
  end

  # #512. `#create_child_of` is the verb the wikilink picker now creates
  # through, and the whole point of the ticket is that its result is on
  # the undo stack -- so the assertion is the round trip, not the row.
  it "creates a child of a named parent, and puts it on the undo stack" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      other = notes.create(nil, "Other")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      # Selecting the *wrong* note on purpose: `#create_child_of_selected`
      # would put the child under this one, and the picker's parent is
      # the note being written in rather than the row the outline has.
      # Without this line the example would pass for a reused
      # selection-based verb, which is the fix it must not accept.
      tree.select_item(other.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      made = ctl.create_child_of(root.id, "Foo").not_nil!
      made.parent_id.should eq(root.id)
      tree.selected_row.try(&.item.id).should eq(other.id)
      ctl.can_undo?.should be_true

      ctl.undo
      notes.all.map(&.id).should_not contain(made.id)

      ctl.redo
      notes.all.map(&.id).should contain(made.id)
      notes.find(made.id).not_nil!.parent_id.should eq(root.id)
    end
  end

  # The half the acceptance criteria single out, and for a reason: the
  # example directly above asserts the id comes back, which is exactly
  # what `undoes and redoes a create` asserted while #509's body loss
  # shipped underneath it. A note made through the picker is a note
  # somebody then types into.
  it "redoes a picker-style create with the body typed into it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.select_item(root.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      made = ctl.create_child_of(root.id, "Foo").not_nil!
      made.body.should eq("")

      lines = Array({String?, String}).new
      lines << {nil, "typed after the link was made"}
      notes.set_body_lines(made.id, lines)
      before_ids = notes.blocks.of(made.id).map(&.stable_id)
      before_ids.size.should eq(1)

      ctl.undo
      ctl.redo

      notes.find(made.id).not_nil!.body.should eq("typed after the link was made")
      notes.blocks.of(made.id).map(&.stable_id).should eq(before_ids)
      notes.blocks.consistent?.should be_true
      notes.merkle.consistent?.should be_true
    end
  end

  # Nil rather than a root note, because the alternative is silent: a
  # caller that asked for a child of a note that is gone would otherwise
  # get one at the top level and no indication it had not got what it
  # asked for.
  it "refuses to create a child of a parent that does not exist" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      ctl = Burl::UI::EditController.new(notes, tree)
      gone = root.id + 9999

      ctl.create_child_of(gone, "Foo").should be_nil
      notes.all.map(&.title).should eq(["Root"])
      # And nothing was pushed, so a later undo cannot pop a no-op and
      # take an unrelated edit's place in the stack.
      ctl.can_undo?.should be_false
    end
  end

  it "undoes and redoes a rename" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Old")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.select_item(root.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.rename_selected("New")
      ctl.undo
      notes.find(root.id).try(&.title).should eq("Old")

      ctl.redo
      notes.find(root.id).try(&.title).should eq("New")
    end
  end

  it "undoes and redoes a move (indent)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      a = notes.create(root.id, "A")
      b = notes.create(root.id, "B")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.expand(root.id)
      tree.select_item(b.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.indent_selected
      notes.find(b.id).try(&.parent_id).should eq(a.id)

      ctl.undo
      notes.find(b.id).try(&.parent_id).should eq(root.id)

      ctl.redo
      notes.find(b.id).try(&.parent_id).should eq(a.id)
    end
  end

  it "brings a deleted note's links back on undo" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      hub = notes.create(nil, "Hub", body: "points at [[Spoke]]")
      spoke = notes.create(nil, "Spoke", body: "points back at [[Hub]]")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.select_item(spoke.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.delete_selected
      notes.backlinks(hub.id).should be_empty

      # Ticket #10. Nothing in `#delete_selected` captures a link: the
      # rows are derived from the bodies it does capture, so restoring
      # the text is what restores the edges -- in both directions, which
      # is the half a captured-rows approach would have missed (the
      # links *into* the deleted note live in someone else's body).
      ctl.undo
      notes.backlinks(hub.id).map(&.title).should eq(["Spoke"])
      notes.links_out(hub.id).map(&.title).should eq(["Spoke"])
    end
  end

  it "clears redo history once a new edit is made after an undo" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      tree.select_item(root.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.rename_selected("First")
      ctl.undo
      ctl.can_redo?.should be_true

      ctl.rename_selected("Second")
      ctl.can_redo?.should be_false
    end
  end
end

describe "Tab beside a smart view (#500)" do
  it "indents under the visible previous sibling, never under the view" do
    # A kept view is a root row the tree never draws. Before `Notes#children`
    # filtered it out, a note created after the view (by an assistant, or a
    # drain) had the view as its previous sibling, and Tab made the view its
    # parent -- `TreeView#build_rows` never recurses into a key it has no
    # item for, so the note vanished with no error. Asserted on the parent
    # id, not on visibility: a move skipped entirely would also keep the
    # note visible, for the wrong reason.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      first = notes.create(nil, "First")
      view = notes.create(nil, "Kept", body: "find:burl", format: Burl::Note::VIEW_FORMAT)
      late = notes.create(nil, "Late")
      late.sort_key.should be > view.sort_key
      ctl = controller_over(db)
      ctl.tree.visible_rows.map(&.item.title).should eq(["First", "Late"])
      ctl.tree.select_item(late.id)
      ctl.indent_selected
      moved = notes.find(late.id).not_nil!
      moved.parent_id.should eq(first.id)
      moved.parent_id.should_not eq(view.id)
      ctl.tree.visible_rows.map(&.item.title).should eq(["First", "Late"])
    end
  end
end

describe "Deleting a smart view (#507)" do
  it "deletes a note the tree is not selecting, and undo brings its clauses back by id" do
    # #507's `x` on a view row. A view is never a row of `@tree` --
    # `Notes#all` does not hand it over, deliberately (`NOT_A_VIEW`) --
    # so `#delete_selected` cannot reach one, and Paul's rule is that
    # deleting a view goes "through the deletion the tree already has
    # rather than being a second quieter path". `#delete_note!` is that
    # path with the selection lookup lifted out.
    #
    # The assertion that matters is the block ids on undo, for
    # `#delete_note!`'s own stated reason: restore without them and every
    # peer sees the clauses deleted and a stranger's created where a
    # delete was undone and nothing happened at all.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      keep = notes.create(nil, "First")
      view = notes.create(nil, "Kept", body: "find:burl\ntag:+burl", format: Burl::Note::VIEW_FORMAT)
      was = notes.blocks.of(view.id).to_h { |b| {b.text, b.stable_id} }
      was.size.should eq(2)

      ctl = controller_over(db)
      ctl.tree.select_item(keep.id)
      ctl.delete_note!(view)

      notes.find(view.id).should be_nil
      notes.views.should be_empty
      # The selection the tree did have is untouched: a view's `x` is not
      # a gesture about the note somebody has open.
      ctl.tree.selected_row.try(&.item.id).should eq(keep.id)
      notes.find(keep.id).should_not be_nil

      ctl.undo
      notes.views.map(&.title).should eq(["Kept"])
      notes.blocks.of(view.id).to_h { |b| {b.text, b.stable_id} }.should eq(was)
    end
  end

  it "is the same method Delete on a tree row reaches" do
    # Not two paths that agree today: one path. Asserted by driving the
    # tree's own verb and getting the identical undo behaviour, so a
    # future edit to one of them cannot leave the other behind.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Only", body: "a line")
      was = notes.blocks.of(note.id).map(&.stable_id)
      ctl = controller_over(db)
      ctl.tree.select_item(note.id)
      ctl.delete_selected
      notes.find(note.id).should be_nil
      ctl.undo
      notes.blocks.of(note.id).map(&.stable_id).should eq(was)
    end
  end
end

describe "on_notes_changed (#507)" do
  # The seam that stops the saved-view band needing a special case per
  # verb. `App` wires it to `#seed_smart_views!`; what is asserted here
  # is that **every** verb reaches it, counted, because the defect it
  # exists for is silent -- a view restored by a verb that rebuilt only
  # `@tree` is a note in the file drawn nowhere.
  #
  # Counted per verb rather than in aggregate: a callback that fired
  # once for the whole list would satisfy "it fires" and would be
  # exactly the bug. The list is meant to be extended by whoever adds a
  # verb.
  #
  # **Each step selects what it needs first, and that is not tidiness.**
  # Written without it, `indent_selected` ran on a note that was already
  # an only child, returned early, and reported zero -- a fixture that
  # never fired, reading as a missing callback. The verb was fine. Set
  # the world up so every verb can actually act, or the assertion is
  # about the fixture rather than about the code.
  it "fires once for every verb that changes the set of notes" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a = notes.create(nil, "A")
      b = notes.create(nil, "B")
      c = notes.create(nil, "C")
      ctl = controller_over(db)
      fired = 0
      ctl.on_notes_changed = -> { fired += 1; nil }

      steps = [
        {"create_sibling_after_selected",
         -> { ctl.tree.select_item(a.id); ctl.create_sibling_after_selected("New"); nil }},
        {"create_child_of_selected",
         -> { ctl.tree.select_item(a.id); ctl.create_child_of_selected("Child"); nil }},
        {"rename_selected", -> { ctl.rename_selected("Renamed") }},
        {"indent_selected", -> { ctl.tree.select_item(c.id); ctl.indent_selected }},
        {"outdent_selected", -> { ctl.tree.select_item(c.id); ctl.outdent_selected }},
        {"reorder_selected", -> { ctl.tree.select_item(b.id); ctl.reorder_selected(-1) }},
        {"delete_selected", -> { ctl.tree.select_item(b.id); ctl.delete_selected }},
        {"undo", -> { ctl.undo }},
        {"redo", -> { ctl.redo }},
      ]

      steps.each do |(name, verb)|
        before = fired
        verb.call
        (fired - before).should eq(1), "#{name} did not fire on_notes_changed"
      end
    end
  end

  it "is optional, so nothing that has no band pays for one" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Only")
      ctl = controller_over(db)
      ctl.on_notes_changed.should be_nil
      ctl.create_sibling_after_selected("A").should_not be_nil
    end
  end
end

describe "Undoing the delete of an archived note (#538, #562)" do
  # **The app path #538 left untested (#562).** The archive gesture made
  # archived notes reachable from the tree, and nothing here had ever
  # deleted one: `archived` does not appear anywhere else in this file.
  # So the delete/undo population was incomplete the moment the state
  # existed, and the two facts -- a new state, an existing verb -- were
  # connected by nothing.
  #
  # Three keystrokes: archive, delete, Ctrl+Z. Before `Notes#restore`
  # carried the column, the note came back **inside the Archive section
  # with the flag clear** -- counted by the tree, ignored by every
  # refusal, and hashing differently from the note that was deleted, so
  # a peer read the undo as an edit nobody made.
  it "undoes the delete of an archived note without un-archiving it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Settled")
      Burl::Archive.archive!(notes, note.id)
      before = notes.find_with_hash(note.id).not_nil![1]

      tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
      section = notes.archive_section!
      tree.expand(section.id)
      tree.select_item(note.id)
      ctl = Burl::UI::EditController.new(notes, tree)

      ctl.delete_selected
      notes.find(note.id).should be_nil

      ctl.undo
      back = notes.find(note.id).not_nil!
      back.archived?.should be_true
      back.parent_id.should eq(section.id)
      # The guarantee rather than the field: what actually broke is
      # `#restore`'s promise that an undo puts the tree back byte for
      # byte, and a peer is what notices.
      notes.find_with_hash(note.id).not_nil![1].should eq(before)
    end
  end
end

class Burl::UI::EditController
  def ec_push!(edit : Edit) : Nil
    push_edit(edit)
  end
end

# Plan 285 (lane-busywrites, 2026-10-07): an undo or redo whose replay
# raises -- under a held lock, after the 5 s wait, `WriteRefused` --
# returns the edit to the stack it came from, and the error still
# reaches the caller (ui.cr's backstop). The edit used to be popped
# before the replay, so a raise left it on neither stack. Driven
# directly: the closures raise on their first call only, so a second
# press proves the SAME edit came back.
describe "EditController undo/redo when the replay raises (plan 285)" do
  it "puts a refused undo back on the undo stack, and undoes it on the next press" do
    with_test_db do |db|
      ctl = controller_over(db)
      undone = 0
      refuse = true
      ctl.ec_push!(Burl::UI::EditController::Edit.new(
        -> { nil },
        -> { raise Exception.new("refused") if refuse; undone += 1; nil }))

      expect_raises(Exception, "refused") { ctl.undo }
      ctl.can_undo?.should be_true
      ctl.can_redo?.should be_false

      refuse = false
      ctl.undo
      undone.should eq(1)
      ctl.can_undo?.should be_false
      ctl.can_redo?.should be_true
    end
  end

  it "puts a refused redo back on the redo stack, and redoes it on the next press" do
    with_test_db do |db|
      ctl = controller_over(db)
      redone = 0
      refuse = false
      ctl.ec_push!(Burl::UI::EditController::Edit.new(
        -> { raise Exception.new("refused") if refuse; redone += 1; nil },
        -> { nil }))
      ctl.undo
      ctl.can_redo?.should be_true

      refuse = true
      expect_raises(Exception, "refused") { ctl.redo }
      ctl.can_redo?.should be_true
      ctl.can_undo?.should be_false

      refuse = false
      ctl.redo
      redone.should eq(1)
      ctl.can_redo?.should be_false
      ctl.can_undo?.should be_true
    end
  end
end
