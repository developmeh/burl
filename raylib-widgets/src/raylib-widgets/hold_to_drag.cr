module RaylibWidgets
  # Press and hold before a drag (burl's Open 365, "A tree drag needs
  # intent"; frames and Paul's rulings on burl note 271).
  #
  # A press used to become a drag after `slop_px` of movement and nothing
  # else, so a click whose hand drifted 5px moved a note. Here movement
  # only drags something that has been *lifted*, and lifting takes a
  # hold: `hold_seconds` down without leaving `slop_px` of the press.
  #
  # ## The phases, and what a release means in each
  #
  # - `Pressed`: down, deciding. A release here is a click.
  # - `Moved`: left the slop before the hold elapsed. Never lifts and
  #   never drags, however long it is then held; a release is a click
  #   *at the press point*, because that is what it was a click on.
  # - `Lifted`: held long enough. A release here does nothing -- the row
  #   settles back (Paul, 2026-09-26: "nothing happens").
  # - `Dragging`: lifted, then moved past the slop. A release drops.
  #
  # `Moved` is its own phase rather than a return to `Pressed` so that
  # a hand which wanders and then comes back to rest cannot lift late.
  #
  # ## The slop is measured from the press, both times
  #
  # One point, one radius: leaving it before the hold is `Moved`, leaving
  # it after is `Dragging`. A lifted row therefore starts dragging
  # exactly where a drag used to start, `slop_px` from the press.
  #
  # ## A release does not read the pointer
  #
  # `#release` applies the clock and ignores position. A pointer can
  # arrive somewhere between two polls with nothing in between -- the
  # same way xdotool outruns raylib's input poll -- and a click that
  # lands 10px from its press, in one frame, is still a click. Only
  # frames the button was seen down in can make a drag.
  #
  # ## No raylib here
  #
  # `now` is a clock the host owns, in seconds; only differences are
  # read, so its offset cancels. burl passes `App#@elapsed`, which
  # `BURL_UI_FRAME_TIME` can hold still -- the same clock `KeyRepeat`
  # takes, for the same reason.
  class HoldToDrag
    # Paul's words, not a measurement: "about 300 ms".
    DEFAULT_HOLD_SECONDS = 0.3
    # burl's `DRAG_THRESHOLD_PX`, the "few px" a click is allowed to
    # wander before it means something else.
    DEFAULT_SLOP_PX = 4

    enum Phase
      Idle
      Pressed
      Moved
      Lifted
      Dragging
    end

    getter phase : Phase = Phase::Idle
    getter press_x : Int32 = 0
    getter press_y : Int32 = 0

    def initialize(@hold_seconds : Float64 = DEFAULT_HOLD_SECONDS,
                   @slop_px : Int32 = DEFAULT_SLOP_PX)
      @pressed_at = 0.0
    end

    def press(x : Int32, y : Int32, now : Float64) : Nil
      @phase = Phase::Pressed
      @press_x = x
      @press_y = y
      @pressed_at = now
    end

    # One frame with the button still down, the pointer at `x`,`y`.
    # Returns the phase after it.
    #
    # Movement is tested before the hold, so a frame that arrives late
    # AND moved is `Moved`, not lifted: nothing says the pointer was
    # still when the hold elapsed, and a lift has to be earned by frames
    # that saw it still. At 60 fps a real hold is seen still well before
    # it moves; only a stalled frame lands here.
    def update(x : Int32, y : Int32, now : Float64) : Phase
      outside = (x - @press_x).abs > @slop_px || (y - @press_y).abs > @slop_px
      case @phase
      when .pressed?
        if outside
          @phase = Phase::Moved
        else
          apply_clock(now)
        end
      when .lifted?
        @phase = Phase::Dragging if outside
      end
      @phase
    end

    # The button went up. Returns the phase the gesture ended in, which
    # is what the caller acts on, and goes back to `Idle`.
    def release(now : Float64) : Phase
      apply_clock(now)
      ended = @phase
      @phase = Phase::Idle
      ended
    end

    def cancel : Nil
      @phase = Phase::Idle
    end

    private def apply_clock(now : Float64) : Nil
      @phase = Phase::Lifted if @phase.pressed? && now - @pressed_at >= @hold_seconds
    end
  end
end
