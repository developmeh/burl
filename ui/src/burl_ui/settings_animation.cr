require "./settings"

module Burl
  module UI
    # Animation fps and Animation stops (plan 186, REVIEW 1532; Paul: Q1
    # "Approved as drawn", Q5 "settings.json, per machine, like Idle fps"):
    # their bounds, their clamps, and the reading `AnimationGate` takes. The
    # two properties stay in settings.cr with the others.
    class Settings
      # Animation fps: the same range as Idle fps. 15 is `AnimationGate`'s
      # default and burl's idle rate, so by default an animation paces no
      # faster than idle already does.
      DEFAULT_ANIMATION_FPS = 15
      MIN_ANIMATION_FPS     =  1
      MAX_ANIMATION_FPS     = 60

      # Animation stops: seconds without input, 0 for never (RV1). Only these
      # values; anything else in the file, a hand edit or a value written
      # by a newer burl, reads as the default, never as "never" (burl-
      # support's note on the gate: a garbled stop must not mean never).
      ANIMATION_STOP_OPTIONS         = [15, 60, 300, 900, 0]
      ANIMATION_STOP_LABELS          = "after 15 s;after 1 min;after 5 min;after 15 min;never"
      DEFAULT_ANIMATION_STOP_SECONDS = 60

      def set_animation_fps!(fps : Int32) : Nil
        @animation_fps = fps.clamp(MIN_ANIMATION_FPS, MAX_ANIMATION_FPS)
      end

      def set_animation_stop_seconds!(seconds : Int32) : Nil
        @animation_stop_seconds = ANIMATION_STOP_OPTIONS.includes?(seconds) ? seconds : DEFAULT_ANIMATION_STOP_SECONDS
      end

      def animation_stop_index : Int32
        ANIMATION_STOP_OPTIONS.index(@animation_stop_seconds) || ANIMATION_STOP_OPTIONS.index!(DEFAULT_ANIMATION_STOP_SECONDS)
      end

      # Nil means never stop, which is what `AnimationGate#idle_stop_seconds` takes.
      def animation_stop_after : Float64?
        @animation_stop_seconds.zero? ? nil : @animation_stop_seconds.to_f
      end
    end
  end
end
