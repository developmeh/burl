require "./spec_helper"
require "../src/raylib-widgets/splitter"

describe RaylibWidgets::Splitter do
  it "starts not dragging, at the given position" do
    s = RaylibWidgets::Splitter.new(position: 100, min: 50, max: 300)
    s.position.should eq(100)
    s.dragging?.should be_false
  end

  it "reports near? within tolerance, not outside it" do
    s = RaylibWidgets::Splitter.new(position: 100, min: 50, max: 300, hit_tolerance: 4)
    s.near?(100).should be_true
    s.near?(104).should be_true
    s.near?(96).should be_true
    s.near?(105).should be_false
    s.near?(50).should be_false
  end

  it "does nothing on a press away from the divider" do
    s = RaylibWidgets::Splitter.new(position: 100, min: 50, max: 300)
    s.update(200, true, true)
    s.dragging?.should be_false
    s.position.should eq(100)
  end

  it "starts a drag on a press near the divider and tracks the pointer" do
    s = RaylibWidgets::Splitter.new(position: 100, min: 50, max: 300)
    s.update(102, true, true) # press near the divider
    s.dragging?.should be_true
    s.position.should eq(102)

    s.update(150, false, true) # still held, moved
    s.dragging?.should be_true
    s.position.should eq(150)
  end

  it "stops dragging on release, keeping the last position" do
    s = RaylibWidgets::Splitter.new(position: 100, min: 50, max: 300)
    s.update(102, true, true)
    s.update(150, false, true)
    s.update(150, false, false) # released
    s.dragging?.should be_false
    s.position.should eq(150)

    s.update(999, false, false) # not held, should not move even far from position
    s.position.should eq(150)
  end

  it "does not start a drag when a press made elsewhere is dragged onto the divider" do
    s = RaylibWidgets::Splitter.new(position: 100, min: 50, max: 300)
    s.update(200, true, true)  # pressed in a pane, away from the divider
    s.update(101, false, true) # still held, now over the divider
    s.update(60, false, true)
    s.dragging?.should be_false
    s.position.should eq(100)
  end

  it "does not start a drag when it first sees the button already held over the divider" do
    # The caller skipped the frames where the button went down (burl-ui
    # does in decorate mode), so this call is the widget's first sight of
    # it: held, with no press this frame.
    s = RaylibWidgets::Splitter.new(position: 100, min: 50, max: 300)
    s.update(200, false, false)
    s.update(101, false, true)
    s.update(60, false, true)
    s.dragging?.should be_false
    s.position.should eq(100)
  end

  it "starts on the next press near the divider once that held drag is released" do
    s = RaylibWidgets::Splitter.new(position: 100, min: 50, max: 300)
    s.update(200, true, true)
    s.update(101, false, true)
    s.update(101, false, false) # released over the divider
    s.update(101, true, true)   # a fresh press there
    s.dragging?.should be_true
    s.update(150, false, true)
    s.position.should eq(150)
  end

  it "clamps the position to min/max while dragging" do
    s = RaylibWidgets::Splitter.new(position: 100, min: 50, max: 300)
    s.update(100, true, true)
    s.update(10, false, true)
    s.position.should eq(50)
    s.update(9999, false, true)
    s.position.should eq(300)
  end
end
