require "./spec_helper"
require "../src/burl_ui/fence_window"

# Which code lines a fence card shows (plan note 188, Q6b-2's budget;
# note 254, L11). Every case is asserted as the rows a person would see:
# `[from, to)` of the block, and so how many lines each `⋯` row reports.
describe Burl::UI::FenceWindow do
  max = Burl::UI::FenceWindow::MAX_ROWS

  it "is the image row budget, as Q6b-2 draws it" do
    max.should eq Burl::UI::InlineImages::MAX_ROWS
    max.should eq 8
  end

  it "shows every line of a block that fits, whatever is cited" do
    Burl::UI::FenceWindow.window(4, 1).should eq({0, 4})
    Burl::UI::FenceWindow.window(max, max - 1).should eq({0, max})
    Burl::UI::FenceWindow.window(max, -1).should eq({0, max})
    Burl::UI::FenceWindow.window(max, max).should eq({0, max})
  end

  it "cuts only the bottom while the cited line is in the first seven (Q6b-2)" do
    # Fourteen lines, line 4 cited: rows 0-6 and `⋯ 7 more lines`.
    Burl::UI::FenceWindow.window(14, 3).should eq({0, 7})
    Burl::UI::FenceWindow.window(14, 6).should eq({0, 7})
  end

  it "cuts only the top while the cited line is in the last seven" do
    Burl::UI::FenceWindow.window(14, 13).should eq({7, 14})
    Burl::UI::FenceWindow.window(14, 7).should eq({7, 14})
  end

  it "cuts both sides around a cited line in the middle, each cut costing a row" do
    from, to = Burl::UI::FenceWindow.window(30, 15)
    (to - from).should eq max - 2
    (from <= 15 && 15 < to).should be_true
    from.should be > 0
    to.should be < 30
    Burl::UI::FenceWindow.window(30, 15).should eq({12, 18})
  end

  it "keeps a cut on both sides at the edges of the middle range" do
    # The first line that is not in the top window, and the last that is
    # not in the bottom one: both still leave one line on each side.
    Burl::UI::FenceWindow.window(30, 7).should eq({4, 10})
    Burl::UI::FenceWindow.window(30, 22).should eq({19, 25})
  end

  it "reads a fence line as the end it stands at" do
    # The opening fence (-1) is the top, the closing fence (n) the bottom.
    Burl::UI::FenceWindow.window(14, -1).should eq({0, 7})
    Burl::UI::FenceWindow.window(14, 14).should eq({7, 14})
  end
end
