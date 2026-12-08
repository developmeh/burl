require "./spec_helper"

# Plan 411, SENDSPEED: a transfer's progress hook yields once a time
# budget has passed, not on every chunk, so a frame loop that blocks the
# thread a whole frame per turn (as burl-ui's does) costs a few frames,
# not one frame per chunk. Helpers are prefixed `ybd_`, since every
# backend spec shares one binary.

lib LibC
  fun usleep(usec : UInt32) : Int32
end

# Runs a "frame loop" fiber that blocks the thread 16 ms a turn, as
# raylib's frame wait does, while the block runs; answers how many turns
# it took.
private def ybd_with_frames(& : ->) : Int32
  frames = 0
  stop = false
  spawn do
    until stop
      LibC.usleep(16_000_u32)
      frames += 1
      Fiber.yield
    end
  end
  Fiber.yield
  yield
  stop = true
  frames
end

describe Burl::YieldBudget do
  it "lets 200 chunks through in a few frames, where a yield per chunk takes 200" do
    budget = Burl::YieldBudget.new
    started = Time.instant
    frames = ybd_with_frames { 200.times { budget.tick } }
    elapsed = Time.instant - started
    frames.should be <= 5
    elapsed.should be < 200.milliseconds
  end

  it "still gives the frame a turn every budget while the work keeps going" do
    budget = Burl::YieldBudget.new
    frames = ybd_with_frames do
      until_at = Time.instant + 200.milliseconds
      while Time.instant < until_at
        budget.tick
      end
    end
    # 200 ms of work at an 8 ms budget and a 16 ms frame: several turns.
    frames.should be >= 5
  end

  it "yields on every call with no budget, the old behavior, one frame per chunk" do
    budget = Burl::YieldBudget.new(Time::Span.zero)
    frames = ybd_with_frames { 20.times { budget.tick } }
    frames.should be >= 19
  end
end
