require "./spec_helper"
require "../src/burl_ui/*"

# Plan 186, REVIEW 1532: Animation fps and Animation stops (Q1 "Approved as
# drawn"; Q5 "settings.json, per machine, like Idle fps") and the cost line
# under them (RV2's five states).
private alias Cost = Burl::UI::AnimationCost
private alias Stop = Burl::UI::AnimationGate::Stop
private alias Entry = Burl::UI::FrameRing::Entry

private def entry(interval : Float64, drawn : Bool, forced : Bool, draw : Float64, comp : Float64) : Entry
  Entry.new(1_i64, 0_i64, interval, drawn, forced, draw, comp, 0.0, nil, nil)
end

private def settings_from(json : String) : Burl::UI::Settings
  path = File.tempname("burl-anim-settings", ".json")
  File.write(path, json)
  begin
    Burl::UI::Settings.load(path)
  ensure
    File.delete(path)
  end
end

describe "Animation fps and Animation stops in settings.json" do
  it "default to 15 fps and one minute" do
    s = settings_from("{}")
    s.animation_fps.should eq(15)
    s.animation_stop_seconds.should eq(60)
    s.animation_stop_after.should eq(60.0)
  end

  it "store 0 as never, which the gate takes as nil" do
    settings_from(%({"animation_stop_seconds":0})).animation_stop_after.should be_nil
  end

  # burl-support's note on the gate: a garbled stop must read as the
  # default, never as never.
  it "read a garbled or unknown stop as the default, never as never" do
    settings_from(%({"animation_stop_seconds":"soon"})).animation_stop_seconds.should eq(60)
    settings_from(%({"animation_stop_seconds":42})).animation_stop_seconds.should eq(60)
    settings_from(%({"animation_stop_seconds":null})).animation_stop_seconds.should eq(60)
    settings_from(%({"animation_stop_seconds":-5})).animation_stop_after.should_not be_nil
  end

  it "clamp the rate to 1-60, and read a garbled one as 15" do
    settings_from(%({"animation_fps":500})).animation_fps.should eq(60)
    settings_from(%({"animation_fps":0})).animation_fps.should eq(1)
    settings_from(%({"animation_fps":"fast"})).animation_fps.should eq(15)
  end

  it "round-trip under their own keys" do
    s = settings_from(%({"animation_fps":30,"animation_stop_seconds":300}))
    json = JSON.parse(s.to_json)
    json["animation_fps"].as_i.should eq(30)
    json["animation_stop_seconds"].as_i.should eq(300)
  end
end

describe "Burl::UI::AnimationCost.line (RV2)" do
  steady = (1..200).map { entry(66.7, true, true, 4.1, 0.0) }

  it "a. measured, once the rate has run 10 s: the forced redraws' share of the window" do
    Cost.line(true, nil, "after 1 min", 15, steady, 12.0)
      .should eq("CPU ~6% of a core at 15 fps (measured)") # 4.1 / 66.7 = 6.1%
  end

  it "b. estimated, for a rate changed less than 10 s ago: ms a redraw times the rate" do
    Cost.line(true, nil, "after 1 min", 30, steady, 3.0)
      .should eq("CPU ~12% at 30 fps (estimated)") # 4.1 x 30 / 10 = 12.3
  end

  it "b. says so when nothing has been redrawn to estimate from" do
    idle = (1..200).map { entry(66.7, false, false, 0.0, 0.0) }
    Cost.line(true, nil, "after 1 min", 30, idle, 3.0).should eq("CPU at 30 fps: not measured yet")
  end

  it "c. nothing animates" do
    Cost.line(true, Stop::Nothing, "after 1 min", 15, steady, 12.0).should eq("Nothing here animates: no cost")
  end

  it "d. stopped, saying which: past the idle stop, or unfocused" do
    Cost.line(true, Stop::Idle, "after 1 min", 15, steady, 12.0).should eq("Stopped after 1 min idle: no cost")
    Cost.line(true, Stop::Unfocused, "after 1 min", 15, steady, 12.0).should eq("Stopped while unfocused: no cost")
  end

  it "e. compositing off, where the rate does not apply" do
    Cost.line(false, nil, "after 1 min", 15, steady, 12.0).should eq("Slow when idle is off: always 60 fps")
  end
end

describe "Burl::UI::AnimationGate#stop_reason" do
  it "says why nothing animates, and nil when something does" do
    gate = Burl::UI::AnimationGate.new
    gate.stop_reason(1.0, focused: true).should eq(Stop::Nothing)
    gate.begin_draw!
    gate.record!("diamond", "tree", 0.1, true)
    gate.end_draw!(1.0)
    gate.input!(1.0)
    gate.stop_reason(2.0, focused: true).should be_nil
    gate.stop_reason(2.0, focused: false).should eq(Stop::Unfocused)
    gate.stop_reason(1.0 + 61, focused: true).should eq(Stop::Idle)
    gate.animating?(2.0, focused: true).should be_true
  end
end

class Burl::UI::App
  def as_settings : Burl::UI::Settings
    @settings
  end

  def as_open_all_dropdowns! : Nil
    @wrap_dropdown_open = true
    @theme_dropdown_open = true
    @animation_stop_dropdown_open = true
  end

  def as_dropdown_open? : Bool
    settings_dropdown_open?
  end

  def as_close_dropdowns! : Nil
    close_settings_dropdowns!
  end

  def as_set_elapsed!(seconds : Float64) : Nil
    @elapsed = seconds
  end
end

private def with_as_app(&)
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

describe "Burl::UI::App and the animation settings" do
  it "hands both settings to the gate, and dates a rate change for the cost line" do
    with_as_app do |app|
      app.as_settings.set_animation_fps!(30)
      app.as_settings.set_animation_stop_seconds!(0)
      app.as_set_elapsed!(42.0)
      app.apply_animation_settings!(true)
      app.animation_gate.fps.should eq(30)
      app.animation_gate.idle_stop_seconds.should be_nil
      app.animation_rate_since.should eq(42.0)
      app.as_set_elapsed!(50.0)
      app.apply_animation_settings!(true) # unchanged: the date stays
      app.animation_rate_since.should eq(42.0)
    end
  end

  it "closes all three settings dropdowns in one call" do
    with_as_app do |app|
      app.as_open_all_dropdowns!
      app.as_dropdown_open?.should be_true
      app.as_close_dropdowns!
      app.as_dropdown_open?.should be_false
    end
  end
end

class Burl::UI::App
  def as_size_window!(w : Int32, h : Int32) : Nil
    @window_w = w
    @window_h = h
  end

  def as_run(action : String) : Nil
    @actions[action].call
  end

  def as_content_h : Int32
    content_h
  end

  def as_row_visible?(row : Int32) : Bool
    settings_row_visible?(row)
  end

  def as_reset_to!(notes : Burl::Notes, db : Burl::Database) : Nil
    reset_to!(notes, db)
  end
end

# The rows were hidden until the flip (burl-release, 2026-11-19): with nothing
# animating, the two controls would change nothing. They show now, and
# `.settings_animation_rows` stays the seam a spec can still flip.
describe "Burl::UI::App's animation rows" do
  it "are three rows after Idle fps when shaders are on, and no rows when off" do
    idle = Burl::UI::App::SETTINGS_ROW_IDLE_FPS
    Burl::UI::App.settings_animation_rows(true, idle).should eq({idle + 1, idle + 2, idle + 3, 3})
    Burl::UI::App.settings_animation_rows(false, idle).should eq({-1, -1, -1, 0})
  end

  it "are in this build's panel, three rows after Idle fps and ahead of Text contrast" do
    idle = Burl::UI::App::SETTINGS_ROW_IDLE_FPS
    {Burl::UI::App::SETTINGS_ROW_ANIMATION_FPS, Burl::UI::App::SETTINGS_ROW_ANIMATION_STOP,
     Burl::UI::App::SETTINGS_ROW_ANIMATION_COST, Burl::UI::App::SETTINGS_ANIMATION_ROWS}.should eq({idle + 1, idle + 2, idle + 3, 3})
    # Plan 1857 G4: Text contrast follows them, then Image scale.
    Burl::UI::App::SETTINGS_ROW_GROUND_CONTRAST.should eq(idle + 4)
    Burl::UI::App::SETTINGS_ROW_IMAGE_SCALE.should eq(idle + 5)
  end
end

describe "Burl::UI::App's Animation stops dropdown" do
  # Found by the render before the rows were hidden (settings-animation-stop-
  # open): raygui 4.0's list only opens downward, and open at the top of the
  # scroll it carried the panel to 484 px over 430 of content, past the footer.
  it "scrolls the panel when it opens, so its list ends above the footer" do
    with_as_app do |app|
      app.as_size_window!(640, 450)
      app.as_run("settings")
      # The row is below the first screen at this size (measured at the
      # flip: it shows once the panel is scrolled two rows), so a person
      # scrolls to it before they can click it. Opening it from the top of
      # the scroll is a state only the script action reaches, which is why
      # this example no longer starts there.
      while !app.as_row_visible?(Burl::UI::App::SETTINGS_ROW_ANIMATION_STOP)
        app.scroll_settings!(1)
      end
      before = app.settings_scroll.offset
      app.as_run("animation-stop-dropdown-toggle")
      app.as_dropdown_open?.should be_true
      app.settings_scroll.offset.should be > before
      _, y, _, h = app.settings_panel_bounds
      (y + h).should be <= app.as_content_h
    end
  end
end

# burl-support2's break pass, F1: "measured" must measure the window as it
# runs now, not the minutes it spent stopped.
describe "Burl::UI::App's measured cost line, dated from what it measures" do
  it "dates a new measurement when a stop ends, as on refocusing the window" do
    with_as_app do |app|
      app.animation_gate.record!("diamond", "tree", 0.3, true) # something animates
      app.animation_gate.end_draw!(0.0)
      app.as_set_elapsed!(5.0)
      app.apply_animation_settings!(false) # unfocused: stopped
      app.animation_rate_since.should eq(5.0)
      app.as_set_elapsed!(300.0)
      app.apply_animation_settings!(false) # still stopped: the date stays
      app.animation_rate_since.should eq(5.0)
      app.as_set_elapsed!(301.0)
      app.animation_gate.input!(301.0)    # back, and opening Settings is input
      app.apply_animation_settings!(true) # refocused: running again
      app.animation_rate_since.should eq(301.0)
    end
  end

  it "dates one when Slow when idle is switched, and when another file opens" do
    with_as_app do |app|
      app.as_set_elapsed!(1.0)
      app.apply_animation_settings!(true)
      app.as_settings.composite_frames = !app.as_settings.composite_frames
      app.as_set_elapsed!(7.0)
      app.apply_animation_settings!(true)
      app.animation_rate_since.should eq(7.0)
      with_test_db do |other|
        app.as_reset_to!(Burl::Notes.new(other.db), other)
        app.as_set_elapsed!(9.0)
        app.apply_animation_settings!(true)
        app.animation_rate_since.should eq(9.0)
      end
    end
  end
end
