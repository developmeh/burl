require "./spec_helper"
require "../src/raylib-widgets/double_click"

# The gesture on its own, with the clock held still, so "soon enough" is
# a number a test sets rather than a race it hopes to win.
describe RaylibWidgets::DoubleClick do
  it "does not count the first click on a token" do
    now = Time.instant
    clicks = RaylibWidgets::DoubleClick.new(0.4.seconds, -> { now })
    clicks.click("row:1").should be_false
  end

  it "counts a second click on the same token inside the window" do
    now = Time.instant
    clicks = RaylibWidgets::DoubleClick.new(0.4.seconds, -> { now })
    clicks.click("row:1")
    now += 0.1.seconds
    clicks.click("row:1").should be_true
  end

  it "counts a second click exactly at the window's edge" do
    now = Time.instant
    clicks = RaylibWidgets::DoubleClick.new(0.4.seconds, -> { now })
    clicks.click("row:1")
    now += 0.4.seconds
    clicks.click("row:1").should be_true
  end

  it "does not count a second click after the window" do
    now = Time.instant
    clicks = RaylibWidgets::DoubleClick.new(0.4.seconds, -> { now })
    clicks.click("row:1")
    now += 0.41.seconds
    clicks.click("row:1").should be_false
  end

  it "does not pair two different tokens, however close" do
    now = Time.instant
    clicks = RaylibWidgets::DoubleClick.new(0.4.seconds, -> { now })
    clicks.click("row:1")
    clicks.click("browse:1").should be_false
  end

  it "does not count a triple click as a second double-click" do
    now = Time.instant
    clicks = RaylibWidgets::DoubleClick.new(0.4.seconds, -> { now })
    clicks.click("row:1")
    clicks.click("row:1").should be_true
    clicks.click("row:1").should be_false
  end

  it "does not pair across a forget" do
    now = Time.instant
    clicks = RaylibWidgets::DoubleClick.new(0.4.seconds, -> { now })
    clicks.click("row:1")
    clicks.forget
    clicks.click("row:1").should be_false
  end

  it "pairs two clicks on the real clock, as scripted clicks land" do
    clicks = RaylibWidgets::DoubleClick.new
    clicks.click("row:1")
    clicks.click("row:1").should be_true
  end
end
