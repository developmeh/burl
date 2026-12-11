module Burl
  module UI
    # How much time one pass of the loop took, by the wall clock (plan
    # 1509 IDLECPU).
    #
    # Not `Raylib.get_frame_time`. raylib measures that inside
    # `BeginDrawing` and `EndDrawing`, so a pass that skips the frame (a
    # quiet window, a minimized one) leaves it at the last drawn frame's
    # value, and the next drawn frame then reports the whole gap. Summed
    # into `App#elapsed`, twenty quiet seconds would count once per pass
    # at the old frame's length and then again in full. Footer notices,
    # the animation idle stop and every `App#redraw_by` deadline read that
    # clock (`idle_redraw_spec.cr`, "counts a long quiet gap once").
    #
    # `BURL_UI_FRAME_TIME` still pins the step for scripted runs
    # (`App::FRAME_TIME_OVERRIDE`).
    class FrameClock
      @last : Time::Instant? = nil

      def initialize(@now : -> Time::Instant = -> { Time.instant })
      end

      # Seconds since the previous call, or 0 on the first.
      def tick : Float64
        now = @now.call
        last = @last
        @last = now
        return 0.0 if last.nil?
        (now - last).total_seconds
      end
    end
  end
end
