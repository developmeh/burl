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
end
