require "./spec_helper"
require "../src/burl_ui/autosaver"

describe Burl::UI::Autosaver do
  it "is not dirty and never due before any edit" do
    a = Burl::UI::Autosaver.new(idle_seconds: 1.0, max_interval_seconds: 10.0)
    a.dirty?.should be_false
    a.tick(100.0).should be_false
  end

  it "stays not-due while still within the idle window" do
    a = Burl::UI::Autosaver.new(idle_seconds: 3.0, max_interval_seconds: 30.0)
    a.edited
    a.tick(1.0).should be_false
    a.tick(1.0).should be_false
  end

  it "becomes due once the idle window elapses since the last edit" do
    a = Burl::UI::Autosaver.new(idle_seconds: 3.0, max_interval_seconds: 30.0)
    a.edited
    a.tick(2.0).should be_false
    a.tick(1.5).should be_true # 3.5s since the edit, past the 3.0s idle window
  end

  it "resets the idle window on every new edit, delaying the save" do
    a = Burl::UI::Autosaver.new(idle_seconds: 3.0, max_interval_seconds: 30.0)
    a.edited
    a.tick(2.0).should be_false
    a.edited # more typing -- pushes the idle deadline out again
    a.tick(2.0).should be_false
    a.tick(1.5).should be_true
  end

  it "clearing dirty via saved stops it being due, until the next edit" do
    a = Burl::UI::Autosaver.new(idle_seconds: 1.0, max_interval_seconds: 30.0)
    a.edited
    a.tick(2.0).should be_true
    a.saved
    a.dirty?.should be_false
    a.tick(100.0).should be_false
  end

  it "keeps reporting due on every tick until the caller acknowledges with saved" do
    a = Burl::UI::Autosaver.new(idle_seconds: 1.0, max_interval_seconds: 30.0)
    a.edited
    a.tick(2.0).should be_true
    a.tick(0.1).should be_true # still due -- caller hasn't saved yet
    a.saved
    a.tick(0.1).should be_false
  end

  it "enforces the max-interval ceiling under continuous editing that never idles" do
    a = Burl::UI::Autosaver.new(idle_seconds: 3.0, max_interval_seconds: 10.0)
    a.edited
    # Re-edit every second -- since_since_edit never crosses the 3.0s
    # idle window, but seconds_since_save keeps accumulating regardless
    # (edited only resets the idle clock, not the ceiling clock).
    9.times do
      a.tick(1.0).should be_false
      a.edited
    end
    a.tick(1.0).should be_true # seconds_since_save now at 10.0, hits the ceiling
  end

  # `Settings#autosave_interval_seconds` is now settable from the
  # settings panel while the app is running, so the ceiling has to be
  # changeable on a live timer -- not just chosen at construction.
  it "applies a changed max interval to the timer already running" do
    a = Burl::UI::Autosaver.new(idle_seconds: 30.0, max_interval_seconds: 60.0)
    a.edited
    a.tick(20.0).should be_false # 20s in: under both the idle window and the ceiling
    # The user drags the interval down to 10s. The 20s already elapsed
    # counts -- the save comes due at once rather than the wait
    # restarting, which is what "the setting took effect" has to mean to
    # anyone watching.
    a.max_interval_seconds = 10.0
    a.tick(0.1).should be_true
  end

  it "lets a raised max interval postpone a save that was about to be due" do
    a = Burl::UI::Autosaver.new(idle_seconds: 30.0, max_interval_seconds: 10.0)
    a.edited
    a.tick(9.0).should be_false
    a.max_interval_seconds = 60.0
    a.tick(2.0).should be_false # 11s in, but the ceiling moved out
  end

  # --- what the footer's save indicator reads (this item) -------------

  it "has no last-saved time until something is actually saved" do
    a = Burl::UI::Autosaver.new
    a.last_saved_at.should be_nil
    a.edited
    a.last_saved_at.should be_nil
    a.saved
    a.last_saved_at.should_not be_nil
  end

  it "moves the last-saved time forward on every acknowledgement" do
    a = Burl::UI::Autosaver.new(idle_seconds: 1.0, max_interval_seconds: 10.0)
    a.saved
    first = a.last_saved_at.not_nil!
    a.edited
    a.saved
    a.last_saved_at.not_nil!.should be >= first
  end

  it "reports no wait at all when nothing is pending" do
    a = Burl::UI::Autosaver.new(idle_seconds: 5.0, max_interval_seconds: 60.0)
    a.seconds_until_due.should eq(0.0)
  end

  it "counts down the idle window from the last edit" do
    a = Burl::UI::Autosaver.new(idle_seconds: 5.0, max_interval_seconds: 60.0)
    a.edited
    a.seconds_until_due.should eq(5.0)
    a.tick(2.0)
    a.seconds_until_due.should eq(3.0)
    a.edited # a fresh edit pushes the deadline back out
    a.seconds_until_due.should eq(5.0)
  end

  it "counts down the ceiling instead once it is the nearer deadline" do
    a = Burl::UI::Autosaver.new(idle_seconds: 3.0, max_interval_seconds: 5.0)
    a.edited
    a.tick(2.0)
    a.edited # idle clock back to 3.0 left; ceiling clock has 3.0 left too
    a.tick(1.0)
    # idle: 3.0 - 1.0 = 2.0 left. ceiling: 5.0 - 3.0 = 2.0 left. Tie.
    a.seconds_until_due.should eq(2.0)
    a.edited
    # idle back to 3.0 left, ceiling now only 2.0 -- the ceiling wins.
    a.seconds_until_due.should eq(2.0)
  end

  it "never counts below zero once a due save has gone unacknowledged" do
    a = Burl::UI::Autosaver.new(idle_seconds: 1.0, max_interval_seconds: 10.0)
    a.edited
    a.tick(5.0).should be_true
    a.seconds_until_due.should eq(0.0)
  end

  it "does not advance its own clocks when asked how long is left" do
    a = Burl::UI::Autosaver.new(idle_seconds: 2.0, max_interval_seconds: 10.0)
    a.edited
    5.times { a.seconds_until_due.should eq(2.0) }
    a.tick(1.9).should be_false # still not due -- asking cost nothing
  end

  # A save that failed (plan SAVEKEEPS): still owed, waiting again.
  it "starts both waits again, still dirty, when told to wait again" do
    a = Burl::UI::Autosaver.new(idle_seconds: 2.0, max_interval_seconds: 10.0)
    a.edited
    a.tick(12.0).should be_true
    a.wait_again
    a.dirty?.should be_true
    a.tick(1.0).should be_false
    a.tick(1.0).should be_true
  end
end
