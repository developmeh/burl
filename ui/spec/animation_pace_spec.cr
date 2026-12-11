require "./spec_helper"
require "../src/burl_ui/*"

# Plan 1509 IDLEPACE: an animation keeps its rate when quiet passes sit
# between its frames. The loop is modelled here, because a window cannot
# run in a spec:
#
# - A pass starts at `t`, which is also `App#elapsed`, and spends UPDATE
#   seconds before deciding.
# - A due pass draws (DRAW more seconds) and ends in `EndDrawing`, which
#   waits until one frame at the pacer's rate after the previous
#   `EndDrawing`. A quiet pass does not call it, so after a quiet pass the
#   wait counts from the swap two passes back and is usually nothing.
#   That is raylib's `WaitTime` as ui.cr reaches it.
# - A quiet pass naps `Pacer.quiet_nap`, as ui.cr does.
private alias PaceGate = Burl::UI::AnimationGate

private UPDATE = 0.005
private DRAW   = 0.010

# Frames an animation at the default rate draws in `seconds` of quiet.
private def pace_frames(seconds : Float64) : Int32
  gate = PaceGate.new
  gate.input!(0.0)
  frame = (1.0 / PaceGate::DEFAULT_FPS).seconds
  # The first frame drew the shader, which is what makes the gate animate.
  gate.begin_draw!
  gate.record!("drift", "divider", 0.1, true)
  gate.end_draw!(0.0)
  t = UPDATE + DRAW
  last_swap = t
  drawn = 0
  while t < seconds
    if gate.due?(t, focused: true)
      gate.begin_draw!
      gate.record!("drift", "divider", 0.1, true)
      gate.end_draw!(t)
      drawn += 1
      done = t + UPDATE + DRAW
      t = {done, last_swap + frame.total_seconds}.max
      last_swap = t
    else
      nap = Burl::UI::Pacer.quiet_nap(frame, UPDATE.seconds, gate.due_in(t, focused: true))
      t += UPDATE + nap.total_seconds
    end
  end
  drawn
end

describe "an animation between quiet passes (plan 1509 IDLEPACE)" do
  # Red with `due_in` ignored, which is how master 2e2260e3 napped: about
  # 10 frames a second, as the drift shader measured on the laptop.
  it "draws at its own rate, 15 a second, not every other frame" do
    frames = pace_frames(20.0)
    frames.should be >= 295
    frames.should be <= 305
  end

  it "naps no further than the animation's next frame, and a whole frame when nothing animates" do
    frame = (1.0 / 15).seconds
    Burl::UI::Pacer.quiet_nap(frame, 5.milliseconds, 0.030).should eq(25.milliseconds)
    Burl::UI::Pacer.quiet_nap(frame, 5.milliseconds, nil).should eq(frame - 5.milliseconds)
    Burl::UI::Pacer.quiet_nap(frame, 5.milliseconds, 0.0).should eq(Time::Span.zero)
  end

  it "says when the next frame is due, and nothing when nothing animates" do
    gate = PaceGate.new
    gate.input!(0.0)
    gate.due_in(1.0, focused: true).should be_nil
    gate.begin_draw!
    gate.record!("drift", "divider", 0.1, true)
    gate.end_draw!(1.0)
    gate.due_in(1.02, focused: true).not_nil!.should be_close(1.0 / 15 - 0.02, 1e-9)
    gate.due_in(1.5, focused: true).should eq(0.0)
    gate.due_in(1.02, focused: false).should be_nil
  end
end
