require "./spec_helper"
require "../src/burl_ui/tree_tooltip"

# The tree row tooltip's timing, wrap and placement (plan 285, BUG TOOLTIP;
# the rulings are on burl.burl note 813). Text is measured at 10 px a
# character so every width below is its character count times ten.
private def ten(text : String) : Int32
  text.size * 10
end

private def frames(hover : Burl::UI::TreeTooltip::Hover(Int64), row : Int64?, seconds : Float64, n : Int32) : Nil
  n.times { hover.tick(row, seconds, false) }
end

describe Burl::UI::TreeTooltip::Hover do
  it "shows nothing until the pointer has rested on a row for the delay" do
    hover = Burl::UI::TreeTooltip::Hover(Int64).new
    hover.tick(7_i64, 0.0, false)
    frames(hover, 7_i64, 0.25, 3)
    hover.shown.should be_nil
    hover.tick(7_i64, 0.25, false).should be_true
    hover.shown.should eq(7_i64)
  end

  it "keeps counting while the pointer moves along the same row" do
    hover = Burl::UI::TreeTooltip::Hover(Int64).new
    hover.tick(7_i64, 0.0, false)
    frames(hover, 7_i64, 0.5, 2)
    hover.shown.should eq(7_i64)
  end

  it "restarts the wait on another row while nothing is showing" do
    hover = Burl::UI::TreeTooltip::Hover(Int64).new
    hover.tick(7_i64, 0.0, false)
    frames(hover, 7_i64, 0.3, 3)
    hover.tick(8_i64, 0.3, false)
    frames(hover, 8_i64, 0.3, 3)
    hover.shown.should be_nil
    frames(hover, 8_i64, 0.3, 1)
    hover.shown.should eq(8_i64)
  end

  it "shows another row's at once while one is showing" do
    hover = Burl::UI::TreeTooltip::Hover(Int64).new
    hover.tick(7_i64, 0.0, false)
    frames(hover, 7_i64, 0.5, 2)
    hover.tick(8_i64, 0.0, false).should be_true
    hover.shown.should eq(8_i64)
  end

  it "hides when the pointer leaves the rows, and waits again on return" do
    hover = Burl::UI::TreeTooltip::Hover(Int64).new
    hover.tick(7_i64, 0.0, false)
    frames(hover, 7_i64, 0.5, 2)
    hover.tick(nil, 0.0, false).should be_true
    hover.shown.should be_nil
    hover.tick(7_i64, 0.0, false)
    hover.shown.should be_nil
    frames(hover, 7_i64, 0.5, 2)
    hover.shown.should eq(7_i64)
  end

  it "hides on a key, click or wheel turn, and stays hidden on that row" do
    hover = Burl::UI::TreeTooltip::Hover(Int64).new
    hover.tick(7_i64, 0.0, false)
    frames(hover, 7_i64, 0.5, 2)
    hover.tick(7_i64, 0.0, true).should be_true
    hover.shown.should be_nil
    frames(hover, 7_i64, 0.5, 6)
    hover.shown.should be_nil
  end

  it "after a dismissal, waits the full delay on the next row" do
    hover = Burl::UI::TreeTooltip::Hover(Int64).new
    hover.tick(7_i64, 0.0, false)
    frames(hover, 7_i64, 0.5, 2)
    hover.tick(7_i64, 0.0, true)
    hover.tick(8_i64, 0.0, false)
    hover.shown.should be_nil
    frames(hover, 8_i64, 0.5, 2)
    hover.shown.should eq(8_i64)
  end

  it "answers false on a frame where nothing it shows changed" do
    hover = Burl::UI::TreeTooltip::Hover(Int64).new
    hover.tick(7_i64, 0.0, false).should be_false
    hover.tick(7_i64, 0.5, false).should be_false
    hover.tick(7_i64, 0.5, false).should be_true
    hover.tick(7_i64, 0.5, false).should be_false
  end
end

describe "Burl::UI::TreeTooltip.wrap" do
  it "keeps a title that fits on one line whole" do
    Burl::UI::TreeTooltip.wrap("Second root note", 476, 12) { |s| ten(s) }.should eq(["Second root note"])
  end

  it "breaks at spaces, each line no wider than the limit" do
    lines = Burl::UI::TreeTooltip.wrap("aaa bbb ccc ddd", 70, 12) { |s| ten(s) }
    lines.should eq(["aaa bbb", "ccc ddd"])
    lines.each { |l| ten(l).should be <= 70 }
  end

  it "breaks a word wider than a line where the line ends" do
    Burl::UI::TreeTooltip.wrap("ab abcdefghij", 40, 12) { |s| ten(s) }.should eq(["ab", "abcd", "efgh", "ij"])
  end

  it "ends the last line that fits in an ellipsis when the lines run out" do
    lines = Burl::UI::TreeTooltip.wrap("aaaa bbbb cccc dddd", 70, 2) { |s| ten(s) }
    lines.should eq(["aaaa", "bbbb..."])
    ten(lines[-1]).should be <= 70
  end

  it "loses no word when nothing runs out" do
    title = "2026-10-17 -- burl-44: lane-disckey abb8998e green, waits to be rebased"
    Burl::UI::TreeTooltip.wrap(title, 200, 12) { |s| ten(s) }.join(" ").should eq(title)
  end
end

describe "Burl::UI::TreeTooltip.place" do
  # The frames' own geometry (note 813, Revision 1), as a row draws it:
  # 22 px lines, an 18 px font, text 4 px below the box's top.
  it "sits over the row, its text on the row's title, when it fits" do
    Burl::UI::TreeTooltip.place(63, 98, 1057, 1, 22, 18, 1280, 780).should eq({55, 94, 1073, 26})
  end

  it "moves left to stay 4 px inside the window's right edge" do
    Burl::UI::TreeTooltip.place(63, 98, 464, 3, 22, 18, 500, 280).should eq({16, 94, 480, 70})
  end

  it "moves up to stay 4 px above the footer on the last row" do
    Burl::UI::TreeTooltip.place(27, 252, 464, 3, 22, 18, 500, 280).should eq({16, 206, 480, 70})
    Burl::UI::TreeTooltip.place(27, 758, 589, 1, 22, 18, 1280, 780).should eq({19, 750, 605, 26})
  end

  it "never moves past the window's top-left margin" do
    x, y, _, _ = Burl::UI::TreeTooltip.place(2, 2, 2000, 40, 22, 18, 500, 280)
    x.should eq(4)
    y.should eq(4)
  end
end

describe "Burl::UI::TreeTooltip limits" do
  it "allows the window's width less 24 px of text" do
    Burl::UI::TreeTooltip.max_text_width(500).should eq(476)
    Burl::UI::TreeTooltip.max_text_width(1280).should eq(1256)
  end

  it "fits 12 lines above a 280 px floor" do
    Burl::UI::TreeTooltip.max_lines(280, 22).should eq(12)
  end
end
