require "./spec_helper"
require "../src/burl_ui/*"

# Plan 186, the repaint gate: a shader that moves with no input gets
# capped, separate redraws, rather than the hint that sends the window
# to 60 fps.
private alias Gate = Burl::UI::AnimationGate

# One redraw at `at` that painted `draws`.
private def redraw(gate : Gate, at : Float64, *draws) : Nil
  gate.begin_draw!
  draws.each { |(name, animated)| gate.record!(name, "tree", 0.1, animated) }
  gate.end_draw!(at)
end

private PERIOD = 1.0 / Gate::DEFAULT_FPS

describe Burl::UI::AnimationGate do
  it "is due one period after a redraw that painted an animated shader" do
    gate = Gate.new
    redraw(gate, 1.0, {"diamond", true})
    gate.due?(1.0 + PERIOD, focused: true).should be_true
  end

  it "is not due before the period has passed, so the rate is capped" do
    gate = Gate.new
    redraw(gate, 1.0, {"diamond", true})
    gate.due?(1.0 + PERIOD * 0.5, focused: true).should be_false
  end

  it "is never due when the last redraw painted only static shaders" do
    gate = Gate.new
    redraw(gate, 1.0, {"grain", false})
    gate.due?(5.0, focused: true).should be_false
  end

  it "is never due when the last redraw painted nothing (a region not on screen)" do
    gate = Gate.new
    redraw(gate, 1.0, {"diamond", true})
    redraw(gate, 2.0)
    gate.due?(5.0, focused: true).should be_false
  end

  it "is due again once a later redraw paints the animated shader" do
    gate = Gate.new
    redraw(gate, 1.0)
    redraw(gate, 2.0, {"grain", false}, {"diamond", true})
    gate.due?(2.0 + PERIOD, focused: true).should be_true
  end

  it "holds still while unfocused, and moves again on focus" do
    gate = Gate.new
    redraw(gate, 1.0, {"diamond", true})
    gate.due?(2.0, focused: false).should eq(!Gate::FREEZE_UNFOCUSED)
    gate.due?(2.0, focused: true).should be_true
  end

  it "stops after idle_stop_seconds without input, and input resumes it" do
    gate = Gate.new
    gate.input!(0.0)
    redraw(gate, 1.0, {"diamond", true})
    late = Gate::DEFAULT_IDLE_STOP_SECONDS + 1.0
    gate.due?(Gate::DEFAULT_IDLE_STOP_SECONDS - 0.5, focused: true).should be_true
    gate.due?(late, focused: true).should be_false
    gate.input!(late)
    gate.due?(late, focused: true).should be_true
  end

  it "never stops when idle_stop_seconds is nil (Paul: a setting, like a screensaver)" do
    gate = Gate.new
    gate.idle_stop_seconds = nil
    gate.input!(0.0)
    redraw(gate, 1.0, {"diamond", true})
    gate.due?(10_000.0, focused: true).should be_true
  end

  it "honours a configured idle stop" do
    gate = Gate.new
    gate.idle_stop_seconds = 5.0
    gate.input!(0.0)
    redraw(gate, 1.0, {"diamond", true})
    gate.due?(4.0, focused: true).should be_true
    gate.due?(6.0, focused: true).should be_false
  end

  it "caps at a configured rate (Paul: variable and configurable)" do
    gate = Gate.new
    gate.fps = 30
    redraw(gate, 1.0, {"diamond", true})
    gate.due?(1.0 + 1.0 / 30, focused: true).should be_true
    gate.due?(1.0 + 1.0 / 60, focused: true).should be_false
  end

  it "never takes a rate below 1" do
    gate = Gate.new
    gate.fps = 0
    gate.fps.should eq(1)
  end

  it "keeps the last redraw's records, so telemetry can read each shader's cost" do
    gate = Gate.new
    redraw(gate, 1.0, {"grain", false}, {"diamond", true})
    gate.last_draws.map(&.shader).should eq(["grain", "diamond"])
    gate.last_draws.map(&.region).uniq.should eq(["tree"])
  end

  it "counts the redraws it forced" do
    gate = Gate.new
    3.times { gate.forced! }
    gate.forced_repaints.should eq(3)
  end
end

describe "Burl::UI::Pacer.idle_target" do
  it "raises the idle rate to the animation rate while animating" do
    Burl::UI::Pacer.idle_target(2, animating: true, animation_fps: 15).should eq(15)
  end

  it "never lowers a person's idle rate, and never reaches ACTIVE_FPS on its own" do
    Burl::UI::Pacer.idle_target(30, animating: true, animation_fps: 15).should eq(30)
    target = Burl::UI::Pacer.idle_target(2, animating: true, animation_fps: 15)
    target.should be < Burl::UI::Pacer::ACTIVE_FPS
  end

  it "leaves the idle rate alone with nothing animating" do
    Burl::UI::Pacer.idle_target(2, animating: false, animation_fps: 15).should eq(2)
  end
end

# For the composite spec below: `#elapsed` is a getter, and only the
# frame loop advances it.
class Burl::UI::App
  def ag_set_elapsed!(seconds : Float64) : Nil
    @elapsed = seconds
  end
end

describe "Burl::UI::Composite with compositing off" do
  # burl-support's break pass, A1: input made while compositing is off
  # must reach the gate, or turning it back on past the idle stop leaves
  # a visible animation still until the next key.
  it "tells AnimationGate input happened, so re-enabling it does not freeze an animation" do
    previous = ENV["BURL_UI_SETTINGS"]?
    with_test_dir do |dir|
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      begin
        with_test_db do |db|
          app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
          gate = app.animation_gate
          redraw(gate, 1.0, {"diamond", true})
          late = Gate::DEFAULT_IDLE_STOP_SECONDS + 40.0
          app.ag_set_elapsed!(late)
          # The fixture: with no input recorded since launch, the gate is
          # past its idle stop.
          gate.animating?(late, focused: true).should be_false
          Burl::UI::Composite.new(false).idle?(app).should be_false
          gate.animating?(late, focused: true).should be_true
        end
      ensure
        previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end
end

# Plan 1857 G2 (REVIEW 2047 item 2 A): a ground moves as edges and
# stickers do. An animated ground, cloud-meadow on the tree and the page,
# is held to the animation rate and stops when Animation stops says so; a
# still one, dusk-wash, forces nothing. Whether a given ground's program
# reads `time` is the GPU's answer (`IconUniforms`); the render scenarios
# ground-cloud-meadow-tree and ground-dusk-wash-tree assert it for the two
# starters, as `forced_repaints`.
private def ground_redraw(gate : Gate, at : Float64, *grounds) : Nil
  gate.begin_draw!
  grounds.each { |(shader, region, animated)| gate.record!(shader, region, 0.4, animated) }
  gate.end_draw!(at)
end

describe "Burl::UI::AnimationGate with a ground (plan 1857 G2)" do
  it "holds an animated ground to the animation rate" do
    gate = Gate.new
    ground_redraw(gate, 1.0, {"cloud-meadow", "tree", true}, {"cloud-meadow", "body", true})
    gate.due?(1.0 + PERIOD * 0.5, focused: true).should be_false
    gate.due?(1.0 + PERIOD, focused: true).should be_true
  end

  it "holds it to a configured rate, not the idle or active rate" do
    gate = Gate.new
    gate.fps = 5
    ground_redraw(gate, 1.0, {"cloud-meadow", "tree", true})
    gate.due?(1.0 + 0.17, focused: true).should be_false
    gate.due?(1.0 + 0.2, focused: true).should be_true
  end

  it "stops an animated ground when Animation stops says so, and input resumes it" do
    gate = Gate.new
    gate.input!(0.0)
    ground_redraw(gate, 1.0, {"cloud-meadow", "tree", true})
    late = Gate::DEFAULT_IDLE_STOP_SECONDS + 1.0
    gate.due?(late, focused: true).should be_false
    gate.input!(late)
    gate.due?(late, focused: true).should be_true
  end

  it "forces no redraw for a still ground, which is drawn once" do
    gate = Gate.new
    ground_redraw(gate, 1.0, {"dusk-wash", "tree", false}, {"dusk-wash", "panel.help", false})
    gate.due?(60.0, focused: true).should be_false
  end
end
