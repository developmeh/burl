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
    s.update(200, true)
    s.dragging?.should be_false
    s.position.should eq(100)
  end

  it "starts a drag on a press near the divider and tracks the pointer" do
    s = RaylibWidgets::Splitter.new(position: 100, min: 50, max: 300)
    s.update(102, true) # press near the divider
    s.dragging?.should be_true
    s.position.should eq(102)

    s.update(150, true) # still held, moved
    s.dragging?.should be_true
    s.position.should eq(150)
  end

  it "stops dragging on release, keeping the last position" do
    s = RaylibWidgets::Splitter.new(position: 100, min: 50, max: 300)
    s.update(102, true)
    s.update(150, true)
    s.update(150, false) # released
    s.dragging?.should be_false
    s.position.should eq(150)

    s.update(999, false) # not held, should not move even far from position
    s.position.should eq(150)
  end

  it "clamps the position to min/max while dragging" do
    s = RaylibWidgets::Splitter.new(position: 100, min: 50, max: 300)
    s.update(100, true)
    s.update(10, true)
    s.position.should eq(50)
    s.update(9999, true)
    s.position.should eq(300)
  end
end
