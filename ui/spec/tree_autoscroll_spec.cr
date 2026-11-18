require "./spec_helper"
require "../src/burl_ui/tree_autoscroll"

# Autoscroll while a tree row is carried (plan 285, SLICE TREEBAR (c); Paul,
# 2026-11-18): a one-row band at the top and bottom of the rows, the speed
# rising from 0 where the pointer enters it to 12 rows a second at the
# pane's edge. The rows are 22 px, the pane's rows run from y 8 to y 780.
private TOP    =   8
private BOTTOM = 780
private BAND   =  22

private def rate(y)
  Burl::UI::TreeAutoscroll.new.rows_per_second(y, TOP, BOTTOM, BAND)
end

describe Burl::UI::TreeAutoscroll do
  it "does not scroll outside the bands" do
    rate(TOP + BAND).should eq(0.0)
    rate(400).should eq(0.0)
    rate(BOTTOM - BAND).should eq(0.0)
  end

  it "starts from nothing where the pointer enters the band and rises in a line" do
    rate(BOTTOM - BAND + 1).should be_close(12.0 / 22, 1e-9)
    rate(BOTTOM - BAND + 11).should be_close(6.0, 1e-9)
    rate(TOP + BAND - 1).should be_close(-12.0 / 22, 1e-9)
    rate(TOP + BAND - 11).should be_close(-6.0, 1e-9)
  end

  it "is 12 rows a second at the pane's edge, up as negative and down as positive" do
    rate(BOTTOM).should eq(12.0)
    rate(TOP).should eq(-12.0)
  end

  it "stays at 12 for a pointer beyond the edge" do
    rate(BOTTOM + 200).should eq(12.0)
    rate(-50).should eq(-12.0)
  end

  it "carries fractions of a row between frames and pays whole rows" do
    scroll = Burl::UI::TreeAutoscroll.new
    # At the bottom edge 12 rows a second is 0.2 of a row in a 1/60 s frame.
    rows = (1..10).map { scroll.step(1.0 / 60, BOTTOM, TOP, BOTTOM, BAND) }
    rows.sum.should eq(2)
    rows[0..3].should eq([0, 0, 0, 0])
    rows[4].should eq(1)
  end

  it "scrolls up with a negative count at the top edge" do
    scroll = Burl::UI::TreeAutoscroll.new
    (1..10).map { scroll.step(1.0 / 60, TOP, TOP, BOTTOM, BAND) }.sum.should eq(-2)
  end

  it "drops the carry when the pointer leaves the band" do
    scroll = Burl::UI::TreeAutoscroll.new
    3.times { scroll.step(1.0 / 60, BOTTOM, TOP, BOTTOM, BAND).should eq(0) }
    # Out of the band: nothing, and the 0.6 of a row held so far is gone.
    scroll.step(1.0 / 60, 400, TOP, BOTTOM, BAND).should eq(0)
    # Back in: it starts again from nothing, so the next frame is not the
    # fifth and pays nothing.
    scroll.step(1.0 / 60, BOTTOM, TOP, BOTTOM, BAND).should eq(0)
    scroll.step(1.0 / 60, BOTTOM, TOP, BOTTOM, BAND).should eq(0)
    scroll.step(1.0 / 60, BOTTOM, TOP, BOTTOM, BAND).should eq(0)
  end

  it "can be reset by the caller" do
    scroll = Burl::UI::TreeAutoscroll.new
    4.times { scroll.step(1.0 / 60, BOTTOM, TOP, BOTTOM, BAND) }
    scroll.reset!
    scroll.step(1.0 / 60, BOTTOM, TOP, BOTTOM, BAND).should eq(0)
  end
end
