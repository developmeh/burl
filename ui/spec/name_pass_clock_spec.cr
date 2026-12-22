require "./spec_helper"
require "../src/burl_ui/name_pass_clock"

# Plan 430, slice NAMES (note 2884): when the pass that reads a recipe's
# names may start and when it must stop. burl-coordinator, 2026-12-21: "a
# pass must never delay a preview somebody pressed, an export or sync",
# and "No pass while a run or step through is going". The clock holds no
# window and no thread, so each rule is asked of it directly.
private def clock : Burl::UI::NamePassClock(String)
  Burl::UI::NamePassClock(String).new
end

private PAUSE = Burl::UI::NamePassClock::PAUSE

describe Burl::UI::NamePassClock do
  it "starts once the recipe has been left alone for the pause" do
    c = clock
    c.tick("a", 0.0, quiet: true, running: false).should be_false
    c.tick("a", PAUSE / 2, quiet: true, running: false).should be_false
    c.tick("a", PAUSE / 2, quiet: true, running: false).should be_true
  end

  # Typing moves the key at each letter, so a pass starts once, after it.
  it "waits again after each change" do
    c = clock
    c.tick("a", 0.0, quiet: true, running: false)
    c.tick("ab", PAUSE, quiet: true, running: false).should be_false
    c.tick("abc", PAUSE, quiet: true, running: false).should be_false
    c.tick("abc", PAUSE, quiet: true, running: false).should be_true
  end

  it "starts one pass for one text, and none again once it has landed" do
    c = clock
    c.tick("a", 0.0, quiet: true, running: false)
    c.tick("a", PAUSE, quiet: true, running: false).should be_true
    c.tick("a", PAUSE, quiet: true, running: false).should be_false
    c.landed("a")
    c.tick("a", PAUSE, quiet: true, running: false).should be_false
    c.fresh?("a").should be_true
  end

  it "waits while other work is queued, and starts when it is done" do
    c = clock
    c.tick("a", 0.0, quiet: false, running: false)
    c.tick("a", PAUSE, quiet: false, running: false).should be_false
    c.tick("a", 0.0, quiet: true, running: false).should be_true
  end

  it "waits while a run or a step through is going" do
    c = clock
    c.tick("a", 0.0, quiet: true, running: true)
    c.tick("a", PAUSE, quiet: true, running: true).should be_false
    c.tick("a", 0.0, quiet: true, running: false).should be_true
  end

  # Each of the three reasons to stop a pass that has started, after a
  # control where none holds.
  it "gives way to other work, to a run and to a change" do
    { {"a", true, false, false}, {"a", false, false, true}, {"a", true, true, true}, {"b", true, false, true} }.each do |(key, quiet, running, stops)|
      c = clock
      c.tick("a", 0.0, quiet: true, running: false)
      c.tick("a", PAUSE, quiet: true, running: false).should be_true
      c.give_way?.should be_false
      c.tick(key, 0.0, quiet: quiet, running: running)
      c.give_way?.should eq stops
    end
  end

  # A pass that gave way has read nothing, so the same text is read again.
  it "starts again after giving way" do
    c = clock
    c.tick("a", 0.0, quiet: true, running: false)
    c.tick("a", PAUSE, quiet: true, running: false).should be_true
    c.tick("a", 0.0, quiet: false, running: false)
    c.gave_way
    c.tick("a", 0.0, quiet: false, running: false).should be_false
    c.tick("a", 0.0, quiet: true, running: false).should be_true
    c.give_way?.should be_false
  end

  # Another note was opened, which may hold no recipe to give a key.
  it "gives way when the recipe is left" do
    c = clock
    c.leave
    c.give_way?.should be_false
    c.tick("a", 0.0, quiet: true, running: false)
    c.tick("a", PAUSE, quiet: true, running: false).should be_true
    c.leave
    c.give_way?.should be_true
  end

  # The last values stay on the card, said to be from before.
  it "is not fresh once the text has changed" do
    c = clock
    c.tick("a", 0.0, quiet: true, running: false)
    c.tick("a", PAUSE, quiet: true, running: false)
    c.landed("a")
    c.fresh?("b").should be_false
  end
end
