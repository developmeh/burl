require "./spec_helper"
require "../src/burl_ui/*"

# Plan 186, REVIEW 1532 RV3: the frame view, approved by Paul "As drawn,
# shipped before the flip". Its numbers are FrameStats', from the ring.
private alias Ring = Burl::UI::FrameRing
private alias Stats = Burl::UI::FrameStats

private def entry(i : Int, interval : Float64, drawn : Bool, forced = false,
                  draw = 0.0, deco = 0.0) : Ring::Entry
  Ring::Entry.new(i.to_i64, i.to_i64, interval, drawn, forced, draw, 0.0, deco, nil, nil)
end

private def ring_of(entries : Array(Ring::Entry)) : Ring
  ring = Ring.new
  ring.load_fixture!(entries)
  ring
end

describe Burl::UI::FrameStats do
  it "has nothing to say about an empty ring" do
    Stats.from(Ring.new).should be_nil
  end

  it "reads the last 2 s by summed intervals: 15 frames of 66.7 ms is 15 fps" do
    ring = ring_of((1..60).map { |i| entry(i, 66.7, true, draw: 4.0) })
    stats = Stats.from(ring).not_nil!
    stats.frames.should eq(30) # 30 x 66.7 = 2001 ms, the first total past 2000
    stats.fps.round.should eq(15)
    stats.median_ms.should eq(66.7)
  end

  it "takes p95 by nearest rank, and counts every frame over 250 ms in the ring as a stall" do
    intervals = [16.7] * 95 + [40.0] * 4 + [300.0]
    ring = ring_of(intervals.map_with_index { |iv, i| entry(i, iv, true) })
    stats = Stats.from(ring).not_nil!
    stats.stalls.should eq(1)
    window = [] of Float64
    total = 0.0
    intervals.reverse_each do |iv|
      break if total >= 2000.0 && !window.empty?
      window << iv
      total += iv
    end
    stats.p95_ms.should eq(Stats.percentile(window.sort, 0.95))
  end

  it "says redrawn and re-presented per second when nothing is forced (today's idle)" do
    ring = ring_of((1..150).map { |i| entry(i, 66.7, i % 15 == 0 || i % 15 == 8, draw: 3.9) })
    lines = Stats.from(ring).not_nil!.lines
    lines[2].should eq("drawn 2/s - reused 13/s")
    lines[3].should eq("draw 3.9 ms - no decoration")
  end

  it "says forced by animation, and decoration's share as one mean over another" do
    ring = ring_of((1..150).map { |i| entry(i, 66.7, true, forced: true, draw: 4.1, deco: 0.66) })
    lines = Stats.from(ring).not_nil!.lines
    lines[0].should eq("15 fps - frame 66.7 ms")
    lines[2].should eq("drawn 15/s - forced by animation 15/s")
    lines[3].should eq("draw 4.1 ms - decoration 0.66 ms (16%)")
  end

  it "says nothing was redrawn when the window holds no redraw" do
    ring = ring_of((1..40).map { |i| entry(i, 66.7, false) })
    Stats.from(ring).not_nil!.lines[3].should eq("nothing redrawn")
  end

  it "keeps the newest BARS frames for the strip, oldest first" do
    ring = ring_of((1..200).map { |i| entry(i, 16.7, i.even?) })
    bars = Stats.from(ring).not_nil!.bars
    bars.size.should eq(Stats::BARS)
    bars.should eq((81..200).map(&.even?)) # frames 81-200, oldest first
  end
end

describe "Burl::UI::FrameRing#load_fixture!" do
  it "replaces the ring and stops it taking frames, so a scenario holds still" do
    ring = Ring.new
    start = Time.instant
    ring.tick(start, Time.unix_ms(0))
    ring.tick(start + 16.milliseconds, Time.unix_ms(16))
    ring.size.should eq(1) # the fixture: the ring was live
    ring.load_fixture!([entry(1, 66.7, true), entry(2, 66.7, false)])
    ring.size.should eq(2)
    ring.tick(start + 32.milliseconds, Time.unix_ms(32)).should be_nil
    ring.size.should eq(2)
  end
end

class Burl::UI::App
  def fv_menu_labels : Array(String)
    file_menu_entries.map(&.label)
  end

  def fv_show_labels : Array(String)
    show_menu_entries.map(&.label)
  end

  def fv_region_names : Array(String)
    layout_regions.map(&.name)
  end

  def fv_run(action : String) : Nil
    @actions[action].call
  end
end

private def with_fv_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        yield Burl::UI::App.new(Burl::Notes.new(db.db), db)
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "Burl::UI::App's frame view" do
  # Under "Show >" (Paul, REVIEW 1532 Q6): the File menu does not grow.
  it "is off at launch, and Show > offers to show it, after the note-ids row" do
    with_fv_app do |app|
      app.frame_view_shown?.should be_false
      app.fv_menu_labels.should_not contain("Show frame view")
      app.fv_menu_labels.should contain("Show >")
      app.fv_show_labels.should eq(["Show note ids", "Show frame view", "Collapse all"])
      app.fv_region_names.should_not contain("frame_view")
    end
  end

  it "is shown and hidden by the frame-view-toggle action, and the row says which" do
    with_fv_app do |app|
      app.fv_set_body_width!(640) # a laid-out body, as at 1280x800 (a spec app never lays out)
      app.fv_run("frame-view-toggle")
      app.frame_view_shown?.should be_true
      app.fv_show_labels.should contain("Hide frame view")
      app.fv_region_names.should contain("frame_view")
      app.fv_run("frame-view-toggle")
      app.frame_view_shown?.should be_false
      app.fv_region_names.should_not contain("frame_view")
    end
  end

  it "saves nothing: a toggle leaves settings.json as it was (session only)" do
    with_fv_app do |app|
      path = ENV["BURL_UI_SETTINGS"]
      before = File.exists?(path) ? File.read(path) : nil
      app.fv_run("frame-view-toggle")
      (File.exists?(path) ? File.read(path) : nil).should eq(before)
    end
  end

  it "sits inside the body pane's right edge, at the top" do
    with_fv_app do |app|
      x, y, w, _ = app.frame_view_rect
      (x + w).should be <= app.spec_body_pane_right
      y.should be < 20
    end
  end
end

class Burl::UI::App
  def spec_body_pane_right : Int32
    @body_pane_x + @body_pane_width
  end
end

# burl-support's break pass on the frame view.
describe "the frame view's edges" do
  it "has nothing to say about a window whose intervals sum to zero (no division by it)" do
    ring = ring_of((1..20).map { |i| entry(i, 0.0, true, draw: 1.0) })
    Stats.from(ring).should be_nil
  end

  it "is not drawn, and has no region, while the body is narrower than the box" do
    with_fv_app do |app|
      app.fv_set_body_width!(640) # a laid-out body, as at 1280x800
      app.fv_run("frame-view-toggle")
      app.frame_view_drawn?.should be_true # the fixture: shown, and room for it
      app.fv_set_body_width!(Burl::UI::App::FRAME_VIEW_W)
      app.frame_view_shown?.should be_true
      app.frame_view_drawn?.should be_false
      app.fv_region_names.should_not contain("frame_view")
    end
  end
end

class Burl::UI::App
  def fv_set_body_width!(width : Int32) : Nil
    @body_pane_width = width
  end
end
