require "./spec_helper"
require "../src/raylib-widgets/key_repeat"

# Key repeat on its own, driven the way a host drives it: one `#tick`
# per frame, then any number of `#repeated?` questions, all against a
# clock the test sets.
KEY_REPEAT_DOWN  = 264
KEY_REPEAT_RIGHT = 262

describe RaylibWidgets::KeyRepeat do
  it "fires on the press itself" do
    keys = RaylibWidgets::KeyRepeat.new
    keys.tick(0.0) { true }
    keys.repeated?(KEY_REPEAT_DOWN, pressed: true, now: 0.0).should be_true
  end

  it "does not repeat before the delay" do
    keys = RaylibWidgets::KeyRepeat.new
    keys.repeated?(KEY_REPEAT_DOWN, pressed: true, now: 0.0)
    keys.tick(0.34) { true }
    keys.repeated?(KEY_REPEAT_DOWN, pressed: false, now: 0.34).should be_false
  end

  it "repeats once the delay has passed while the key is held" do
    keys = RaylibWidgets::KeyRepeat.new
    keys.repeated?(KEY_REPEAT_DOWN, pressed: true, now: 0.0)
    keys.tick(0.35) { true }
    keys.repeated?(KEY_REPEAT_DOWN, pressed: false, now: 0.35).should be_true
  end

  it "then repeats at the interval, not every frame" do
    keys = RaylibWidgets::KeyRepeat.new
    keys.repeated?(KEY_REPEAT_DOWN, pressed: true, now: 0.0)
    keys.tick(0.35) { true }
    keys.tick(0.36) { true }
    keys.repeated?(KEY_REPEAT_DOWN, pressed: false, now: 0.36).should be_false
    keys.tick(0.39) { true }
    keys.repeated?(KEY_REPEAT_DOWN, pressed: false, now: 0.39).should be_true
  end

  it "answers the same for every question in one frame" do
    keys = RaylibWidgets::KeyRepeat.new
    keys.repeated?(KEY_REPEAT_DOWN, pressed: true, now: 0.0)
    keys.tick(0.35) { true }
    keys.repeated?(KEY_REPEAT_DOWN, pressed: false, now: 0.35).should be_true
    keys.repeated?(KEY_REPEAT_DOWN, pressed: false, now: 0.35).should be_true
  end

  it "stops when the key is released and needs a new press" do
    keys = RaylibWidgets::KeyRepeat.new
    keys.repeated?(KEY_REPEAT_DOWN, pressed: true, now: 0.0)
    keys.tick(0.2) { false }
    keys.tick(0.5) { true }
    keys.repeated?(KEY_REPEAT_DOWN, pressed: false, now: 0.5).should be_false
  end

  it "repeats only the most recently pressed key" do
    keys = RaylibWidgets::KeyRepeat.new
    keys.repeated?(KEY_REPEAT_DOWN, pressed: true, now: 0.0)
    keys.repeated?(KEY_REPEAT_RIGHT, pressed: true, now: 0.1)
    keys.tick(0.5) { true }
    keys.repeated?(KEY_REPEAT_DOWN, pressed: false, now: 0.5).should be_false
    keys.repeated?(KEY_REPEAT_RIGHT, pressed: false, now: 0.5).should be_true
  end

  it "fires once after a long frame rather than catching up" do
    keys = RaylibWidgets::KeyRepeat.new
    keys.repeated?(KEY_REPEAT_DOWN, pressed: true, now: 0.0)
    keys.tick(1.0) { true }
    keys.repeated?(KEY_REPEAT_DOWN, pressed: false, now: 1.0).should be_true
    keys.tick(1.01) { true }
    keys.repeated?(KEY_REPEAT_DOWN, pressed: false, now: 1.01).should be_false
  end

  it "stops repeating a key that is still held after a reset" do
    keys = RaylibWidgets::KeyRepeat.new
    keys.repeated?(KEY_REPEAT_DOWN, pressed: true, now: 0.0)
    keys.reset
    keys.tick(0.5) { true }
    keys.repeated?(KEY_REPEAT_DOWN, pressed: false, now: 0.5).should be_false
  end

  it "silences the rest of the frame a reset lands in" do
    keys = RaylibWidgets::KeyRepeat.new
    keys.repeated?(KEY_REPEAT_DOWN, pressed: true, now: 0.0)
    keys.tick(0.35) { true }
    keys.repeated?(KEY_REPEAT_DOWN, pressed: false, now: 0.35).should be_true
    keys.reset
    keys.repeated?(KEY_REPEAT_DOWN, pressed: false, now: 0.35).should be_false
  end

  it "repeats again after a reset once the key is pressed afresh" do
    keys = RaylibWidgets::KeyRepeat.new
    keys.repeated?(KEY_REPEAT_DOWN, pressed: true, now: 0.0)
    keys.reset
    keys.repeated?(KEY_REPEAT_DOWN, pressed: true, now: 0.6).should be_true
    keys.tick(0.95) { true }
    keys.repeated?(KEY_REPEAT_DOWN, pressed: false, now: 0.95).should be_true
  end
end
