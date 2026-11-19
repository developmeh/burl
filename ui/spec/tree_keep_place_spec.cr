require "./spec_helper"
require "../src/burl_ui/tree_keep_place"

# Which note the nav tree selects when another writer deletes the selected
# one (plan 285 BUG TREEJUMP, REVIEW note 1505; Paul, 2026-11-18): the next
# sibling, else the previous, else the parent.
private record KpNote, id : Int64, parent_id : Int64?, sort_key : String

private def kp(id, parent, key)
  KpNote.new(id.to_i64, parent.try(&.to_i64), key)
end

describe Burl::UI::TreeKeepPlace do
  # Root 1 holds 2, 3 and 4 in that order; root 9 stands beside it.
  before = [kp(1, nil, "a"), kp(2, 1, "a"), kp(3, 1, "b"), kp(4, 1, "c"), kp(9, nil, "b")]

  it "selects the next sibling" do
    fresh = before.reject { |n| n.id == 3 }
    Burl::UI::TreeKeepPlace.nearest_survivor(before, fresh, 3_i64).should eq(4_i64)
  end

  it "selects the previous sibling when it was the last" do
    fresh = before.reject { |n| n.id == 4 }
    Burl::UI::TreeKeepPlace.nearest_survivor(before, fresh, 4_i64).should eq(3_i64)
  end

  it "selects the next survivor when the sibling after it went too" do
    fresh = before.reject { |n| n.id == 2 || n.id == 3 }
    Burl::UI::TreeKeepPlace.nearest_survivor(before, fresh, 3_i64).should eq(4_i64)
  end

  it "selects the parent when it had no siblings left" do
    fresh = before.reject { |n| n.parent_id == 1 }
    Burl::UI::TreeKeepPlace.nearest_survivor(before, fresh, 2_i64).should eq(1_i64)
  end

  it "counts a sibling another writer added beside it" do
    fresh = before.reject { |n| n.id == 3 } + [kp(7, 1, "bb")]
    Burl::UI::TreeKeepPlace.nearest_survivor(before, fresh, 3_i64).should eq(7_i64)
  end

  it "does not look at another parent's children" do
    fresh = before.reject { |n| n.id == 9 }
    # 9 is a root; its siblings are 1 only (sort key "a" before "b"), so the previous.
    Burl::UI::TreeKeepPlace.nearest_survivor(before, fresh, 9_i64).should eq(1_i64)
  end

  it "answers nil when nothing near it survived" do
    fresh = [] of KpNote
    Burl::UI::TreeKeepPlace.nearest_survivor(before, fresh, 9_i64).should be_nil
  end

  it "answers nil for a note the tree never held" do
    Burl::UI::TreeKeepPlace.nearest_survivor(before, before, 99_i64).should be_nil
  end
end

describe Burl::UI::TreeKeepPlace do
  it "answers the surviving note itself, for a caller that selects and names it" do
    before = [kp(1, nil, "a"), kp(2, 1, "a"), kp(3, 1, "b")]
    fresh = before.reject { |n| n.id == 2 }
    note = Burl::UI::TreeKeepPlace.nearest_surviving_note(before, fresh, 2_i64)
    note.should eq(kp(3, 1, "b"))
    Burl::UI::TreeKeepPlace.nearest_surviving_note(before, [] of KpNote, 2_i64).should be_nil
  end
end
