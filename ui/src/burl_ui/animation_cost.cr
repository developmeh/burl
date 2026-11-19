require "./frame_ring"
require "./animation_gate"

module Burl
  module UI
    # The settings panel's cost line under Animation fps and Animation
    # stops (plan 186, REVIEW 1532, RV1 and RV2; Paul: "Approved as
    # drawn"). It is how the rate "shows perf impacts".
    #
    # Pure, so each of RV2's five states is specced without a window:
    #
    # - a. animating, at a rate that has run `MEASURE_S`: **measured**,
    #   the forced redraws' draw and composite time over the last
    #   `MEASURE_S` of frames, as a share of that time;
    # - b. animating, at a rate changed less than `MEASURE_S` ago:
    #   **estimated**, the mean draw and composite time of the redraws in
    #   the window times the new rate;
    # - c. nothing on screen animates;
    # - d. stopped, past the idle stop or unfocused (it says which);
    # - e. compositing off ("Slow when idle"), where the rate does not
    #   apply.
    #
    # "CPU", because these are UI-thread times from the frame ring. GPU
    # time is not measured, so this never claims to be the whole cost.
    module AnimationCost
      MEASURE_S = 10.0

      def self.line(composite_on : Bool, stop : AnimationGate::Stop?, stop_label : String,
                    fps : Int32, entries : Array(FrameRing::Entry),
                    seconds_at_rate : Float64) : String
        return "Slow when idle is off: always 60 fps" unless composite_on
        case stop
        when AnimationGate::Stop::Nothing   then return "Nothing here animates: no cost"
        when AnimationGate::Stop::Unfocused then return "Stopped while unfocused: no cost"
        when AnimationGate::Stop::Idle      then return "Stopped #{stop_label} idle: no cost"
        end

        window = recent(entries)
        if seconds_at_rate >= MEASURE_S && !window.empty?
          span = window.sum(&.interval_ms)
          forced = window.select(&.forced).sum { |e| e.draw_ms + e.composite_ms }
          "CPU ~#{percent(forced * 100 / span)}% of a core at #{fps} fps (measured)"
        else
          drawn = window.select(&.drawn)
          return "CPU at #{fps} fps: not measured yet" if drawn.empty?
          per_redraw = drawn.sum { |e| e.draw_ms + e.composite_ms } / drawn.size
          # ms a redraw x redraws a second = ms a second; / 1000 * 100 = %.
          "CPU ~#{percent(per_redraw * fps / 10)}% at #{fps} fps (estimated)"
        end
      end

      # The newest entries whose intervals add up to `MEASURE_S`.
      def self.recent(entries : Array(FrameRing::Entry)) : Array(FrameRing::Entry)
        window = [] of FrameRing::Entry
        total = 0.0
        entries.reverse_each do |entry|
          break if total >= MEASURE_S * 1000
          window << entry
          total += entry.interval_ms
        end
        window
      end

      private def self.percent(value : Float64) : String
        value < 1 ? "<1" : value.round.to_i.to_s
      end
    end
  end
end
