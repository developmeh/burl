require "./spec_helper"

# Fixture tree:
#   1 Root
#     2 Child A
#       4 Grandchild
#     3 Child B
#   5 Tags
#     6 important
private def fixture_tree : Array(TestItem)
  [
    item(1_i64, nil, 1.0, "Root"),
    item(2_i64, 1_i64, 1.0, "Child A"),
    item(3_i64, 1_i64, 2.0, "Child B"),
    item(4_i64, 2_i64, 1.0, "Grandchild"),
    item(5_i64, nil, 2.0, "Tags"),
    item(6_i64, 5_i64, 1.0, "important"),
  ]
end

# Fully expanded fixture for all `drop_target` specs below:
#   visible_rows index: 0 Root(d0)  1 Child A(d1)  2 Grandchild(d2)
#                        3 Child B(d1)  4 Tags(d0)  5 important(d1)
private def expanded_tree : RaylibWidgets::TreeView(TestItem)
  tree = RaylibWidgets::TreeView.new(fixture_tree)
  tree.expand(1_i64)
  tree.expand(2_i64)
  tree.expand(5_i64)
  tree
end

describe RaylibWidgets::TreeView do
  it "shows only root-level items with nothing expanded" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    rows = tree.visible_rows
    rows.map(&.item.id).should eq([1_i64, 5_i64])
    rows.map(&.depth).should eq([0, 0])
    rows.map(&.has_children).should eq([true, true])
    rows.map(&.expanded).should eq([false, false])
  end

  it "reveals children in tree order, indented, when expanded" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    tree.expand(1_i64)
    rows = tree.visible_rows
    rows.map(&.item.id).should eq([1_i64, 2_i64, 3_i64, 5_i64])
    rows.map(&.depth).should eq([0, 1, 1, 0])
    # Child A(2) has a child (Grandchild); Child B(3) does not.
    rows.map(&.has_children).should eq([true, true, false, true])
  end

  it "nests arbitrarily deep as ancestors expand" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    tree.expand(1_i64)
    tree.expand(2_i64)
    rows = tree.visible_rows
    rows.map(&.item.id).should eq([1_i64, 2_i64, 4_i64, 3_i64, 5_i64])
    rows.map(&.depth).should eq([0, 1, 2, 1, 0])
  end

  it "collapsing an item hides its descendants, however deep" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    tree.expand(1_i64)
    tree.expand(2_i64)
    tree.collapse(1_i64)
    tree.visible_rows.map(&.item.id).should eq([1_i64, 5_i64])
  end

  it "toggle_expand flips state" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    tree.expanded?(1_i64).should be_false
    tree.toggle_expand(1_i64)
    tree.expanded?(1_i64).should be_true
    tree.toggle_expand(1_i64)
    tree.expanded?(1_i64).should be_false
  end

  it "clamps selection movement to the visible row bounds" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    tree.move_selection(-5)
    tree.selected.should eq(0)
    tree.move_selection(100)
    tree.selected.should eq(1) # only 2 root rows visible: index 0..1
  end

  it "select_index clamps into the visible row bounds" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    tree.select_index(-3)
    tree.selected.should eq(0)
    tree.select_index(1)
    tree.selected.should eq(1)
    tree.select_index(999)
    tree.selected.should eq(1) # only 2 root rows visible: index 0..1
  end

  it "select_item selects by id if the row is currently visible" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    tree.expand(1_i64)
    tree.select_item(3_i64) # Child B, visible once Root is expanded
    tree.selected_row.not_nil!.item.id.should eq(3_i64)
  end

  it "select_item is a no-op if the item isn't currently visible" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    tree.select_item(4_i64) # Grandchild, hidden -- Root/Child A both collapsed
    tree.selected.should eq(0)
  end

  it "reveal expands every ancestor of a buried item and selects it" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    # Grandchild(4) is two collapsed levels down -- exactly the case
    # `select_item` above is documented to ignore.
    tree.reveal(4_i64)
    tree.expanded?(1_i64).should be_true
    tree.expanded?(2_i64).should be_true
    tree.selected_row.not_nil!.item.id.should eq(4_i64)
    # Only the ancestors, not the whole tree: Tags(5) is untouched.
    tree.expanded?(5_i64).should be_false
  end

  it "reveal selects a root-level item without expanding anything" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    tree.reveal(5_i64)
    tree.selected_row.not_nil!.item.id.should eq(5_i64)
    tree.expanded?(5_i64).should be_false
  end

  it "reveal is a no-op for an id that isn't in the tree" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    tree.reveal(99_i64)
    tree.selected.should eq(0)
  end

  it "move_right expands a collapsed parent, then descends into it" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    tree.selected_row.not_nil!.item.id.should eq(1_i64) # Root

    tree.move_right # Root has children, collapsed -> expand, stay put
    tree.expanded?(1_i64).should be_true
    tree.selected_row.not_nil!.item.id.should eq(1_i64)

    tree.move_right                                     # Root now expanded -> descend to first child
    tree.selected_row.not_nil!.item.id.should eq(2_i64) # Child A

    tree.move_right # Child A has children, collapsed -> expand, stay put
    tree.expanded?(2_i64).should be_true
    tree.selected_row.not_nil!.item.id.should eq(2_i64)

    tree.move_right # Child A now expanded -> descend to Grandchild
    tree.selected_row.not_nil!.item.id.should eq(4_i64)

    tree.move_right # Grandchild has no children -> no-op
    tree.selected_row.not_nil!.item.id.should eq(4_i64)
  end

  it "move_left collapses an expanded row, or jumps to its parent" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    tree.expand(1_i64)
    tree.expand(2_i64)
    tree.move_selection(2) # -> Grandchild(4), see the expand-order test above
    tree.selected_row.not_nil!.item.id.should eq(4_i64)

    tree.move_left # Grandchild has no children/isn't expanded -> jump to parent (Child A)
    tree.selected_row.not_nil!.item.id.should eq(2_i64)

    tree.move_left # Child A is expanded -> collapse it, selection stays put
    tree.expanded?(2_i64).should be_false
    tree.selected_row.not_nil!.item.id.should eq(2_i64)

    tree.move_left # Child A now collapsed -> jump to parent (Root)
    tree.selected_row.not_nil!.item.id.should eq(1_i64)

    tree.move_left # Root is expanded -> collapse it
    tree.expanded?(1_i64).should be_false
    tree.selected_row.not_nil!.item.id.should eq(1_i64)

    tree.move_left # Root has no parent -> no-op
    tree.selected_row.not_nil!.item.id.should eq(1_i64)
  end

  # `#visible_rows` is memoised, so the specs above prove it produces the
  # right rows and these prove it stops producing stale ones. The failure
  # mode a cache introduces is silent and total -- a tree that never
  # updates again looks like a frozen UI, not like a wrong answer -- so
  # every mutating entry point gets its own assertion here rather than
  # trusting that `#invalidate_rows!` is called from the right places.
  #
  # `be` is identity (`same?`), not equality: "the same array object came
  # back" is the only way to distinguish a served memo from a rebuild
  # that happened to produce equal rows.
  describe "#visible_rows memoisation" do
    it "hands back the identical array when nothing has changed" do
      tree = RaylibWidgets::TreeView.new(fixture_tree)
      rows = tree.visible_rows
      tree.visible_rows.should be(rows)
      tree.visible_rows.should be(rows)
    end

    it "memoises an empty tree too, rather than treating it as a cold cache" do
      tree = RaylibWidgets::TreeView.new([] of TestItem)
      rows = tree.visible_rows
      rows.should be_empty
      tree.visible_rows.should be(rows)
    end

    it "rebuilds after expand, collapse and toggle_expand" do
      tree = RaylibWidgets::TreeView.new(fixture_tree)
      before = tree.visible_rows
      tree.expand(1_i64)
      tree.visible_rows.should_not be(before)
      tree.visible_rows.map(&.item.id).should eq([1_i64, 2_i64, 3_i64, 5_i64])

      expanded = tree.visible_rows
      tree.collapse(1_i64)
      tree.visible_rows.should_not be(expanded)
      tree.visible_rows.map(&.item.id).should eq([1_i64, 5_i64])

      collapsed = tree.visible_rows
      tree.toggle_expand(1_i64)
      tree.visible_rows.should_not be(collapsed)
      tree.visible_rows.map(&.item.id).should eq([1_i64, 2_i64, 3_i64, 5_i64])
    end

    it "rebuilds after reveal, which expands through expand" do
      tree = RaylibWidgets::TreeView.new(fixture_tree)
      before = tree.visible_rows
      tree.reveal(4_i64)
      tree.visible_rows.should_not be(before)
      tree.visible_rows.map(&.item.id).should eq([1_i64, 2_i64, 4_i64, 3_i64, 5_i64])
    end

    it "rebuilds after replace_items, and shows the new items" do
      tree = RaylibWidgets::TreeView.new(fixture_tree)
      before = tree.visible_rows
      renamed = fixture_tree.map { |i| i.id == 1_i64 ? item(1_i64, nil, 1.0, "Renamed") : i }
      tree.replace_items(renamed)
      tree.visible_rows.should_not be(before)
      tree.visible_rows.first.item.label.should eq("Renamed")
    end

    it "does not rebuild for a redundant expand or collapse" do
      tree = RaylibWidgets::TreeView.new(fixture_tree)
      tree.expand(1_i64)
      rows = tree.visible_rows
      tree.expand(1_i64)
      tree.visible_rows.should be(rows)
      # A row that was never expanded: collapsing it changes nothing.
      tree.collapse(3_i64)
      tree.visible_rows.should be(rows)
    end

    it "does not rebuild when only the selection moves" do
      tree = RaylibWidgets::TreeView.new(fixture_tree)
      rows = tree.visible_rows
      tree.move_selection(1)
      tree.select_index(0)
      tree.select_item(5_i64)
      tree.visible_rows.should be(rows)
    end
  end

  describe "#drop_target" do
    it "returns nil if the dragged item isn't currently visible" do
      tree = RaylibWidgets::TreeView.new(fixture_tree) # nothing expanded
      tree.drop_target(4_i64, 0, 0).should be_nil      # Grandchild, hidden
    end

    it "targets root with no siblings above when dropped at the very top" do
      tree = expanded_tree
      target = tree.drop_target(4_i64, 0, 0).not_nil! # drag Grandchild to index 0
      target.parent_id.should be_nil
      target.prev_sibling.should be_nil
      target.next_sibling.not_nil!.id.should eq(1_i64) # Root
      target.depth.should eq(0)
      target.line_row_index.should eq(0)
    end

    it "becomes a new first child when dropped just under a row, one level deeper" do
      tree = expanded_tree
      # Drag Grandchild(4) into the gap between Root(0) and Child A(1),
      # wanting depth 1 -- Root's first child, ahead of the existing one.
      target = tree.drop_target(4_i64, 1, 1).not_nil!
      target.parent_id.should eq(1_i64) # Root
      target.prev_sibling.should be_nil
      target.next_sibling.not_nil!.id.should eq(2_i64) # Child A
      target.depth.should eq(1)
      target.line_row_index.should eq(1)
    end

    it "clamps desired depth to one level deeper than the row directly above" do
      tree = expanded_tree
      # Same gap as above, but asking for depth 5 -- there's nothing to
      # nest five levels under here, so it clamps to Root's child depth (1).
      target = tree.drop_target(4_i64, 1, 5).not_nil!
      target.depth.should eq(1)
      target.parent_id.should eq(1_i64)
    end

    it "lands between two existing siblings at the requested depth" do
      tree = expanded_tree
      # Drag "important"(6) into the gap between Child A(1) and
      # Grandchild(2)'s own subtree end / Child B(3) -- i.e. raw_index 3,
      # depth 1 -- landing as Root's child between Child A and Child B.
      target = tree.drop_target(6_i64, 3, 1).not_nil!
      target.parent_id.should eq(1_i64)                # Root
      target.prev_sibling.not_nil!.id.should eq(2_i64) # Child A
      target.next_sibling.not_nil!.id.should eq(3_i64) # Child B
      target.depth.should eq(1)
    end

    it "always allows promoting all the way to root, regardless of what's below" do
      tree = expanded_tree
      # Same gap (row 2, inside Child A's subtree), but depth 0.
      target = tree.drop_target(6_i64, 2, 0).not_nil!
      target.parent_id.should be_nil
      target.depth.should eq(0)
    end

    it "excludes the dragged item's own subtree from candidacy" do
      tree = expanded_tree
      # Drag Child A(2), which owns Grandchild(4), to a point "inside" its
      # own now-excluded subtree (raw_index 2, the Grandchild row) -- must
      # not be offered as its own parent, and must not crash.
      target = tree.drop_target(2_i64, 2, 2).not_nil!
      target.parent_id.should_not eq(2_i64)
      [target.parent_id, target.prev_sibling.try(&.id), target.next_sibling.try(&.id)].should_not contain(4_i64)
    end

    it "treats any raw_index inside the dragged subtree as the gap right before it" do
      tree = expanded_tree
      before = tree.drop_target(2_i64, 1, 1).not_nil! # gap right before Child A
      inside = tree.drop_target(2_i64, 2, 1).not_nil! # the Grandchild row, inside Child A's subtree
      after = tree.drop_target(2_i64, 3, 1).not_nil!  # gap right after Child A's subtree
      inside.should eq(before)
      after.should eq(before)
    end

    it "reports line_row_index against the un-filtered row list, size for the end" do
      tree = expanded_tree
      target = tree.drop_target(4_i64, 6, 0).not_nil! # drag Grandchild to the very end
      target.line_row_index.should eq(6)              # visible_rows.size
    end
  end
end

# Plan 1509: a body flush re-reads one note and swaps it in, instead of
# re-reading every note. `replace_item` must leave the tree exactly as
# `replace_items` would, or refuse so the caller re-reads everything.
private def tree_state(tree : RaylibWidgets::TreeView(TestItem))
  {tree.visible_rows, tree.selected, tree.items.sort_by(&.id)}
end

describe "RaylibWidgets::TreeView#replace_item" do
  it "swaps in a changed item and leaves the tree replace_items would build" do
    tree = expanded_tree
    tree.select_item(4_i64)
    other = expanded_tree
    other.select_item(4_i64)
    renamed = item(4_i64, 2_i64, 1.0, "Grandchild, renamed")

    tree.replace_item(renamed).should be_true
    other.replace_items(fixture_tree.map { |i| i.id == 4 ? renamed : i })
    tree_state(tree).should eq(tree_state(other))
    tree.visible_rows[2].item.label.should eq("Grandchild, renamed")
  end

  it "refuses, changing nothing, when the item moved to another parent" do
    tree = expanded_tree
    before = tree_state(tree)
    tree.replace_item(item(4_i64, 3_i64, 1.0, "Grandchild")).should be_false
    tree_state(tree).should eq(before)
  end

  it "refuses, changing nothing, when the item's sort_key moved" do
    tree = expanded_tree
    before = tree_state(tree)
    tree.replace_item(item(2_i64, 1_i64, 3.0, "Child A")).should be_false
    tree_state(tree).should eq(before)
  end

  it "refuses an item the tree does not hold" do
    tree = expanded_tree
    before = tree_state(tree)
    tree.replace_item(item(99_i64, nil, 9.0, "Stranger")).should be_false
    tree_state(tree).should eq(before)
  end
end

# DESK-TREENAV (plan 285, note 1675): collapse all, folding every row but
# the open note's ancestors.
describe "RaylibWidgets::TreeView#collapse_all_but_path" do
  it "keeps the selected item's ancestors open, folds the rest, and keeps the selection" do
    tree = expanded_tree
    tree.select_item(4_i64) # Grandchild, under Root > Child A
    tree.collapse_all_but_path
    tree.visible_rows.map(&.item.id).should eq([1_i64, 2_i64, 4_i64, 3_i64, 5_i64])
    tree.expanded?(1_i64).should be_true
    tree.expanded?(2_i64).should be_true
    tree.expanded?(5_i64).should be_false
    tree.selected_row.not_nil!.item.id.should eq(4_i64)
  end

  it "folds the selected item's own children too" do
    tree = expanded_tree
    tree.select_item(2_i64) # Child A, open
    tree.collapse_all_but_path
    tree.expanded?(2_i64).should be_false
    tree.expanded?(1_i64).should be_true
    tree.visible_rows.map(&.item.id).should eq([1_i64, 2_i64, 3_i64, 5_i64])
    tree.selected_row.not_nil!.item.id.should eq(2_i64)
  end

  it "folds everything when a root is selected" do
    tree = expanded_tree
    tree.select_item(5_i64)
    tree.collapse_all_but_path
    tree.visible_rows.map(&.item.id).should eq([1_i64, 5_i64])
    tree.selected_row.not_nil!.item.id.should eq(5_i64)
  end

  it "does nothing to the rows when everything is already folded" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    tree.collapse_all_but_path
    tree.visible_rows.map(&.item.id).should eq([1_i64, 5_i64])
  end
end

# DESK-TREENAV (plan 285): the note path row caches its ancestor lookup and
# drops it when the items are re-projected, not when the tree is only
# expanded, collapsed or selected.
describe "RaylibWidgets::TreeView#revision" do
  it "changes when the items are re-projected and not when the view moves" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    start = tree.revision
    tree.expand(1_i64)
    tree.collapse(1_i64)
    tree.select_item(5_i64)
    tree.move_selection(1)
    tree.revision.should eq(start)
    tree.replace_items(fixture_tree)
    tree.revision.should_not eq(start)
    after_replace = tree.revision
    tree.replace_item(item(2_i64, 1_i64, 1.0, "Renamed")).should be_true
    tree.revision.should_not eq(after_replace)
  end

  it "does not change when replace_item declines the swap" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    before = tree.revision
    tree.replace_item(item(99_i64, nil, 9.0, "Stranger")).should be_false
    tree.revision.should eq(before)
  end
end

describe "RaylibWidgets::TreeView#reveal to an ancestor" do
  it "moves the selection up to a root from a note below it" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    tree.reveal(4_i64) # Grandchild, under Root > Child A
    tree.selected_row.not_nil!.item.id.should eq(4_i64)
    tree.reveal(1_i64) # Root
    tree.selected_row.not_nil!.item.id.should eq(1_i64)
    tree.reveal(2_i64) # Child A, still open
    tree.selected_row.not_nil!.item.id.should eq(2_i64)
  end
end

describe RaylibWidgets::TreeView, "filter" do
  it "shows each match under its ancestors, open, and selects the first match" do
    tree = RaylibWidgets::TreeView.new(fixture_tree) # nothing expanded
    count = tree.filter_by { |i| i.label.downcase.includes?("grand") }
    count.should eq 1
    rows = tree.visible_rows
    rows.map(&.item.id).should eq([1_i64, 2_i64, 4_i64])
    rows.map(&.depth).should eq([0, 1, 2])
    rows.map(&.expanded).should eq([true, true, false])
    tree.selected_row.not_nil!.item.id.should eq(4_i64)
  end

  it "matches any part of a title, in any case" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    tree.filter_by { |i| i.label.downcase.includes?("child") }.should eq 3 # Child A, Grandchild, Child B
    tree.visible_rows.map(&.item.id).should eq([1_i64, 2_i64, 4_i64, 3_i64])
  end

  it "has no rows when nothing matches, and says so by the count" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    tree.filter_by { |_| false }.should eq 0
    tree.visible_rows.should be_empty
    tree.filtering?.should be_true
  end

  it "puts the tree back as it was when cleared, keeping what the user had open" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    tree.expand(5_i64)
    before = tree.visible_rows.map(&.item.id)
    tree.filter_by { |i| i.label == "Grandchild" }
    tree.clear_filter
    tree.filtering?.should be_false
    tree.visible_rows.map(&.item.id).should eq before
    tree.expanded?(1_i64).should be_false # the filter did not open Root for good
  end

  it "keeps a match's own children hidden unless they match too" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    tree.filter_by { |i| i.label == "Root" }
    tree.visible_rows.map(&.item.id).should eq([1_i64])
  end
end

describe "RaylibWidgets::TreeView#hide_while_empty" do
  it "leaves a childless row it names out of the rows, and keeps the item" do
    tree = RaylibWidgets::TreeView.new(fixture_tree + [item(7_i64, nil, 3.0, "Bin")])
    tree.visible_rows.map(&.item.id).should eq([1_i64, 5_i64, 7_i64])
    tree.hide_while_empty { |i| i.label == "Bin" }
    tree.visible_rows.map(&.item.id).should eq([1_i64, 5_i64])
    tree.items.map(&.id).should contain(7_i64)
  end

  it "shows the row again once it has a child" do
    bin = [item(7_i64, nil, 3.0, "Bin")]
    tree = RaylibWidgets::TreeView.new(fixture_tree + bin)
    tree.hide_while_empty { |i| i.label == "Bin" }
    tree.replace_items(fixture_tree + bin + [item(8_i64, 7_i64, 1.0, "gone")])
    tree.visible_rows.map(&.item.id).should eq([1_i64, 5_i64, 7_i64])
  end

  it "never hides a row with children, nor one the block does not name" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    tree.hide_while_empty { |i| i.label == "Tags" || i.label == "Grandchild" }
    tree.expand(1_i64)
    tree.expand(2_i64)
    tree.visible_rows.map(&.item.id).should eq([1_i64, 2_i64, 3_i64, 5_i64])
  end
end

describe "RaylibWidgets::TreeView#descendant_count" do
  it "counts every item under a parent, at every depth, not the parent" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    tree.descendant_count(1_i64).should eq(3)
    tree.descendant_count(2_i64).should eq(1)
    tree.descendant_count(4_i64).should eq(0)
    tree.child_count(1_i64).should eq(2)
  end

  it "counts again after replace_items, not the remembered number" do
    tree = RaylibWidgets::TreeView.new(fixture_tree)
    tree.descendant_count(1_i64).should eq(3)
    tree.replace_items(fixture_tree + [item(7_i64, 4_i64, 1.0, "Great-grandchild")])
    tree.descendant_count(1_i64).should eq(4)
  end

  it "ends on a parent cycle, counting each item once" do
    tree = RaylibWidgets::TreeView.new([
      item(1_i64, nil, 1.0, "Root"),
      item(2_i64, 3_i64, 1.0, "A"),
      item(3_i64, 2_i64, 1.0, "B"),
    ])
    tree.descendant_count(2_i64).should eq(1)
  end
end
