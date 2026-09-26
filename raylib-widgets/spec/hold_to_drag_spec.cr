require "./spec_helper"
require "../src/raylib-widgets/hold_to_drag"

# The gesture on its own, on a clock the test sets, so "held long
# enough" is a number rather than a race.
describe RaylibWidgets::HoldToDrag do
  it "is a click when released before the hold, without moving" do
    hold = RaylibWidgets::HoldToDrag.new(0.3, 4)
    hold.press(100, 103, 10.0)
    hold.update(100, 103, 10.1).should eq RaylibWidgets::HoldToDrag::Phase::Pressed
    hold.release(10.15).should eq RaylibWidgets::HoldToDrag::Phase::Pressed
    hold.phase.should eq RaylibWidgets::HoldToDrag::Phase::Idle
  end

  it "lifts once held still for the hold, and not a frame before" do
    hold = RaylibWidgets::HoldToDrag.new(0.3, 4)
    hold.press(100, 103, 10.0)
    hold.update(100, 103, 10.29).should eq RaylibWidgets::HoldToDrag::Phase::Pressed
    hold.update(100, 103, 10.3).should eq RaylibWidgets::HoldToDrag::Phase::Lifted
  end

  it "lifts with the pointer inside the slop" do
    hold = RaylibWidgets::HoldToDrag.new(0.3, 4)
    hold.press(100, 103, 10.0)
    hold.update(104, 99, 10.35).should eq RaylibWidgets::HoldToDrag::Phase::Lifted
  end

  it "drags only after the lift, once the pointer leaves the slop" do
    hold = RaylibWidgets::HoldToDrag.new(0.3, 4)
    hold.press(100, 103, 10.0)
    hold.update(100, 103, 10.35)
    hold.update(104, 103, 10.4).should eq RaylibWidgets::HoldToDrag::Phase::Lifted
    hold.update(45, 52, 10.5).should eq RaylibWidgets::HoldToDrag::Phase::Dragging
    hold.release(10.6).should eq RaylibWidgets::HoldToDrag::Phase::Dragging
  end

  it "never lifts a press that moved first, however long it is then held" do
    hold = RaylibWidgets::HoldToDrag.new(0.3, 4)
    hold.press(100, 103, 10.0)
    hold.update(45, 52, 10.1).should eq RaylibWidgets::HoldToDrag::Phase::Moved
    # Back to rest on the press point, and held far past the hold.
    hold.update(100, 103, 12.0).should eq RaylibWidgets::HoldToDrag::Phase::Moved
    hold.release(12.1).should eq RaylibWidgets::HoldToDrag::Phase::Moved
  end

  it "calls a late frame that also moved a move, not a lift" do
    hold = RaylibWidgets::HoldToDrag.new(0.3, 4)
    hold.press(100, 103, 10.0)
    hold.update(45, 52, 10.5).should eq RaylibWidgets::HoldToDrag::Phase::Moved
  end

  it "ends a lift released without moving as a lift" do
    hold = RaylibWidgets::HoldToDrag.new(0.3, 4)
    hold.press(100, 103, 10.0)
    hold.update(100, 103, 10.35)
    hold.release(10.5).should eq RaylibWidgets::HoldToDrag::Phase::Lifted
  end

  it "applies the clock on release, so a still hold with no frame between still lifted" do
    hold = RaylibWidgets::HoldToDrag.new(0.3, 4)
    hold.press(100, 103, 10.0)
    hold.release(10.4).should eq RaylibWidgets::HoldToDrag::Phase::Lifted
  end

  it "ignores where the pointer is at release" do
    # A click that arrives 10px away with no frame in between is still
    # a click: only frames seen with the button down can move or drag.
    hold = RaylibWidgets::HoldToDrag.new(0.3, 4)
    hold.press(100, 103, 10.0)
    hold.release(10.05).should eq RaylibWidgets::HoldToDrag::Phase::Pressed
  end

  it "goes idle on cancel, so the held button cannot drag" do
    hold = RaylibWidgets::HoldToDrag.new(0.3, 4)
    hold.press(100, 103, 10.0)
    hold.update(100, 103, 10.35)
    hold.cancel
    hold.update(45, 52, 10.5).should eq RaylibWidgets::HoldToDrag::Phase::Idle
    hold.release(10.6).should eq RaylibWidgets::HoldToDrag::Phase::Idle
  end

  it "remembers where the press landed" do
    hold = RaylibWidgets::HoldToDrag.new(0.3, 4)
    hold.press(100, 103, 10.0)
    hold.update(45, 52, 10.1)
    {hold.press_x, hold.press_y}.should eq({100, 103})
  end
end
