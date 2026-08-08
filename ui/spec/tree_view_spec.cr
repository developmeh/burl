require "./spec_helper"

# Fixture tree, same shape used to verify backend/db/schema.sql:
#   1 Root
#     2 Child A
#       4 Grandchild
#     3 Child B
#   5 Tags
#     6 important
private def fixture_tree : Array(Burl::Note)
  [
    fixture_note(1_i64, nil, 1.0, "Root"),
    fixture_note(2_i64, 1_i64, 1.0, "Child A"),
    fixture_note(3_i64, 1_i64, 2.0, "Child B"),
    fixture_note(4_i64, 2_i64, 1.0, "Grandchild"),
    fixture_note(5_i64, nil, 2.0, "Tags"),
    fixture_note(6_i64, 5_i64, 1.0, "important"),
  ]
end

describe Burl::UI::TreeView do
  it "shows only root-level notes with nothing expanded" do
    tree = Burl::UI::TreeView.new(fixture_tree)
    rows = tree.visible_rows
    rows.map(&.note.id).should eq([1_i64, 5_i64])
    rows.map(&.depth).should eq([0, 0])
    rows.map(&.has_children).should eq([true, true])
    rows.map(&.expanded).should eq([false, false])
  end

  it "reveals children in tree order, indented, when expanded" do
    tree = Burl::UI::TreeView.new(fixture_tree)
    tree.expand(1_i64)
    rows = tree.visible_rows
    rows.map(&.note.id).should eq([1_i64, 2_i64, 3_i64, 5_i64])
    rows.map(&.depth).should eq([0, 1, 1, 0])
    # Child A(2) has a child (Grandchild); Child B(3) does not.
    rows.map(&.has_children).should eq([true, true, false, true])
  end

  it "nests arbitrarily deep as ancestors expand" do
    tree = Burl::UI::TreeView.new(fixture_tree)
    tree.expand(1_i64)
    tree.expand(2_i64)
    rows = tree.visible_rows
    rows.map(&.note.id).should eq([1_i64, 2_i64, 4_i64, 3_i64, 5_i64])
    rows.map(&.depth).should eq([0, 1, 2, 1, 0])
  end

  it "collapsing a note hides its descendants, however deep" do
    tree = Burl::UI::TreeView.new(fixture_tree)
    tree.expand(1_i64)
    tree.expand(2_i64)
    tree.collapse(1_i64)
    tree.visible_rows.map(&.note.id).should eq([1_i64, 5_i64])
  end

  it "toggle_expand flips state" do
    tree = Burl::UI::TreeView.new(fixture_tree)
    tree.expanded?(1_i64).should be_false
    tree.toggle_expand(1_i64)
    tree.expanded?(1_i64).should be_true
    tree.toggle_expand(1_i64)
    tree.expanded?(1_i64).should be_false
  end

  it "clamps selection movement to the visible row bounds" do
    tree = Burl::UI::TreeView.new(fixture_tree)
    tree.move_selection(-5)
    tree.selected.should eq(0)
    tree.move_selection(100)
    tree.selected.should eq(1) # only 2 root rows visible: index 0..1
  end

  it "move_right expands a collapsed parent, then descends into it" do
    tree = Burl::UI::TreeView.new(fixture_tree)
    tree.selected_row.not_nil!.note.id.should eq(1_i64) # Root

    tree.move_right # Root has children, collapsed -> expand, stay put
    tree.expanded?(1_i64).should be_true
    tree.selected_row.not_nil!.note.id.should eq(1_i64)

    tree.move_right # Root now expanded -> descend to first child
    tree.selected_row.not_nil!.note.id.should eq(2_i64) # Child A

    tree.move_right # Child A has children, collapsed -> expand, stay put
    tree.expanded?(2_i64).should be_true
    tree.selected_row.not_nil!.note.id.should eq(2_i64)

    tree.move_right # Child A now expanded -> descend to Grandchild
    tree.selected_row.not_nil!.note.id.should eq(4_i64)

    tree.move_right # Grandchild has no children -> no-op
    tree.selected_row.not_nil!.note.id.should eq(4_i64)
  end

  it "move_left collapses an expanded row, or jumps to its parent" do
    tree = Burl::UI::TreeView.new(fixture_tree)
    tree.expand(1_i64)
    tree.expand(2_i64)
    tree.move_selection(2) # -> Grandchild(4), see the expand-order test above
    tree.selected_row.not_nil!.note.id.should eq(4_i64)

    tree.move_left # Grandchild has no children/isn't expanded -> jump to parent (Child A)
    tree.selected_row.not_nil!.note.id.should eq(2_i64)

    tree.move_left # Child A is expanded -> collapse it, selection stays put
    tree.expanded?(2_i64).should be_false
    tree.selected_row.not_nil!.note.id.should eq(2_i64)

    tree.move_left # Child A now collapsed -> jump to parent (Root)
    tree.selected_row.not_nil!.note.id.should eq(1_i64)

    tree.move_left # Root is expanded -> collapse it
    tree.expanded?(1_i64).should be_false
    tree.selected_row.not_nil!.note.id.should eq(1_i64)

    tree.move_left # Root has no parent -> no-op
    tree.selected_row.not_nil!.note.id.should eq(1_i64)
  end
end
