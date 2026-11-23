require "./spec_helper"
require "../src/burl_ui/path_row"

# DESK-TREENAV (plan 285, note 1675; Paul, 2026-11-22: "Every note, as
# ticked"): the row above the open note that names its whole path, root
# first, the note itself last. This is the part with no raylib in it: which
# pieces show, where each sits, and which one a click lands on.
#
# A measurer of 7 px a character, so every width here is arithmetic.
private MEASURE = ->(s : String) { s.size * 7 }

private def parts(*titles : String) : Array(Burl::UI::PathRow::Part)
  titles.to_a.map_with_index { |t, i| Burl::UI::PathRow::Part.new((i + 1).to_i64, t) }
end

describe Burl::UI::PathRow do
  it "lays the whole path out, root first, with the note itself last and not a link" do
    segs = Burl::UI::PathRow.layout(parts("Work", "Plans", "Active"), 1000, MEASURE)
    segs.map(&.text).should eq ["Work", "Plans", "Active"]
    segs.map(&.id).should eq [1_i64, 2_i64, 3_i64]
    segs.map(&.link).should eq [true, true, false]
    # " > " is three characters, so each piece starts 21 px after the last ends.
    segs.map(&.x).should eq [0, 49, 105]
    segs.map(&.w).should eq [28, 35, 42]
  end

  it "names a root note as just itself" do
    segs = Burl::UI::PathRow.layout(parts("Work"), 1000, MEASURE)
    segs.map(&.text).should eq ["Work"]
    segs.map(&.link).should eq [false]
  end

  it "drops leading ancestors for '...' when the path is too wide, keeping the note" do
    segs = Burl::UI::PathRow.layout(parts("Work", "Plans", "Active", "PLAN"), 100, MEASURE)
    segs.last.text.should eq "PLAN"
    segs.first.text.should eq "..."
    segs.first.link.should be_false
    segs.sum(&.w).should be <= 100
    # The dropped ones are the leading ones, and the kept ones keep their ids.
    segs.map(&.id).last.should eq 4_i64
    segs.map(&.text).should_not contain("Work")
  end

  it "keeps as many ancestors as fit, nearest first" do
    # "... > Active > PLAN" is 3 + 3 + 6 + 3 + 4 = 19 chars, 133 px: fits in 140
    # where "... > Plans > Active > PLAN" (26 chars, 182 px) does not.
    segs = Burl::UI::PathRow.layout(parts("Work", "Plans", "Active", "PLAN"), 140, MEASURE)
    segs.map(&.text).should eq ["...", "Active", "PLAN"]
  end

  it "cuts the note's own title with '...' when even it alone is too wide" do
    segs = Burl::UI::PathRow.layout(parts("A very long title indeed"), 70, MEASURE)
    segs.size.should eq 1
    segs.first.text.should end_with "..."
    segs.first.w.should be <= 70
  end

  it "is empty for no path" do
    Burl::UI::PathRow.layout([] of Burl::UI::PathRow::Part, 100, MEASURE).should be_empty
  end

  it "answers a click with the ancestor under it, and nothing for the note, the dots or a gap" do
    segs = Burl::UI::PathRow.layout(parts("Work", "Plans", "Active"), 1000, MEASURE)
    # Work is 0..28, the gap 28..49, Plans 49..84, the gap 84..105, Active 105..147.
    Burl::UI::PathRow.hit(segs, 10).should eq 1_i64
    Burl::UI::PathRow.hit(segs, 49).should eq 2_i64
    Burl::UI::PathRow.hit(segs, 83).should eq 2_i64
    Burl::UI::PathRow.hit(segs, 30).should be_nil   # the separator
    Burl::UI::PathRow.hit(segs, 110).should be_nil  # the note itself
    Burl::UI::PathRow.hit(segs, 500).should be_nil  # past the end
    Burl::UI::PathRow.hit(segs, -1).should be_nil
    dots = Burl::UI::PathRow.layout(parts("Work", "Plans", "Active", "PLAN"), 100, MEASURE)
    Burl::UI::PathRow.hit(dots, 2).should be_nil
  end
end
