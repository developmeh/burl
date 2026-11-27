require "./spec_helper"
require "../src/burl_ui/stamp_page"

alias SPage = Burl::UI::StampPage

describe Burl::UI::StampPage do
  it "turns eighths of a 22 px cell into pixels and back" do
    SPage.px(8, 22).should eq(22)
    SPage.px(4, 22).should eq(11)
    SPage.px(0, 22).should eq(0)
    SPage.eighths(22, 22).should eq(8)
    SPage.eighths(11, 22).should eq(4)
    SPage.eighths(3, 22).should eq(1) # 1.09 eighths, to the nearest
  end

  it "never answers a negative spot" do
    SPage.eighths(-40, 22).should eq(0)
    SPage.spot(380, 10, 400, 30, 0, 22).should eq({0, 0})
  end

  it "places a stamp on screen from the pane's left and the text's top, less the scroll" do
    # 2 cells across, 3 down, no scroll, a tall page.
    SPage.screen(16, 24, 44, 400, 30, 0, 2000, 22).should eq({444, 96})
    # Scrolled down two rows: it moves up with the text.
    SPage.screen(16, 24, 44, 400, 30, 44, 2000, 22).should eq({444, 52})
  end

  it "round-trips a drop to within a pixel (an eighth of a cell is 2.75 px)" do
    [{512, 300}, {401, 31}, {777, 1234}, {450, 77}].each do |(sx, sy)|
      x8, y8 = SPage.spot(sx, sy, 400, 30, 66, 22)
      dx, dy = SPage.screen(x8, y8, 44, 400, 30, 66, 5000, 22)
      ((dx - sx).abs <= 1 && (dy - sy).abs <= 1).should be_true
    end
  end

  # Paul's item 4 A: a stamp below the end of shortened text is drawn at the
  # page's bottom. A draw position only: the inputs are the stored spot, and
  # nothing here hands back a spot to store.
  describe "below the page" do
    it "draws a stamp whose spot is below the page with its bottom on the page's bottom" do
      # Its spot is 40 cells down (880 px); the page is 500 px tall.
      SPage.screen(0, 320, 66, 400, 30, 0, 500, 22).should eq({400, 30 + 500 - 66})
    end

    it "draws a stamp on a page shorter than itself at the page's top, not above it" do
      SPage.screen(0, 320, 66, 400, 30, 0, 40, 22).should eq({400, 30})
    end

    it "leaves a stamp that fits where it is" do
      SPage.screen(0, 80, 66, 400, 30, 0, 500, 22).should eq({400, 30 + 220})
    end

    it "keeps the stored spot: the draw's answer, dropped again, is not the stored spot" do
      stored = {0, 320}
      sx, sy = SPage.screen(stored[0], stored[1], 66, 400, 30, 0, 500, 22)
      SPage.spot(sx, sy, 400, 30, 0, 22).should_not eq(stored)
      # ...which is why the app never stores the draw's answer: the stored
      # spot is read from the row every frame and only a drop or a move writes.
      stored.should eq({0, 320})
    end
  end
end
