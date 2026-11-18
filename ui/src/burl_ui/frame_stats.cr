require "./frame_ring"

module Burl
  module UI
    # What the frame view says, computed from the frame ring (plan 186,
    # REVIEW 1532, RV3; Paul: "As drawn, shipped before the flip").
    #
    # Pure arithmetic over `FrameRing` entries, so every number on the
    # view can be specced without a window. The window is the most recent
    # frames whose intervals add up to `WINDOW_MS`, which is "the last
    # 2 s" in RV3, counted by intervals rather than by the wall clock so a
    # recorded history reads the same in a render scenario as it did
    # live.
    #
    # Every time here is UI-thread time. GPU time is not measured, so no
    # line calls a number a total.
    struct FrameStats
      WINDOW_MS = 2000.0
      # A frame this long is a stall, as `FrameTrace::SLOW_MS` says.
      STALL_MS = 250.0
      # Bars in the strip under the four lines.
      BARS = 120

      getter frames : Int32
      getter window_s : Float64
      getter fps : Float64
      getter median_ms : Float64
      getter p95_ms : Float64
      getter stalls : Int32
      getter span_s : Float64
      getter drawn_per_s : Float64
      getter reused_per_s : Float64
      getter forced_per_s : Float64
      # Mean draw and decoration time over the window's redrawn frames, so
      # decoration's share is one mean over another, as RV4 sums it.
      getter draw_ms : Float64?
      getter decoration_ms : Float64?
      # Oldest first: true for a redrawn frame, false for a re-presented one.
      getter bars : Array(Bool)

      def initialize(@frames, @window_s, @fps, @median_ms, @p95_ms, @stalls, @span_s,
                     @drawn_per_s, @reused_per_s, @forced_per_s, @draw_ms,
                     @decoration_ms, @bars)
      end

      # Nil when the ring holds no frame yet.
      def self.from(ring : FrameRing) : FrameStats?
        all = [] of FrameRing::Entry
        ring.each { |entry| all << entry }
        return nil if all.empty?

        window = [] of FrameRing::Entry
        total = 0.0
        all.reverse_each do |entry|
          break if total >= WINDOW_MS && !window.empty?
          window << entry
          total += entry.interval_ms
        end
        window_s = total / 1000.0
        # A window with no length (only a recorded history can make one: a
        # real clock always moves) has no rate, and dividing by it would
        # raise inside the draw (burl-support's break pass).
        return nil unless window_s > 0
        intervals = window.map(&.interval_ms).sort!
        drawn = window.select(&.drawn)
        draw_total = drawn.sum(&.draw_ms)
        decoration = drawn.sum(&.decoration_ms)

        new(
          frames: window.size,
          window_s: window_s,
          fps: window.size / window_s,
          median_ms: percentile(intervals, 0.5),
          p95_ms: percentile(intervals, 0.95),
          stalls: all.count(&.interval_ms.>(STALL_MS)),
          span_s: all.sum(&.interval_ms) / 1000.0,
          drawn_per_s: drawn.size / window_s,
          reused_per_s: (window.size - drawn.size) / window_s,
          forced_per_s: window.count(&.forced) / window_s,
          draw_ms: drawn.empty? ? nil : draw_total / drawn.size,
          decoration_ms: drawn.empty? || decoration.zero? ? nil : decoration / drawn.size,
          bars: all.last(BARS).map(&.drawn))
      end

      # Nearest rank on a sorted, non-empty list.
      def self.percentile(sorted : Array(Float64), q : Float64) : Float64
        rank = (q * sorted.size).ceil.to_i.clamp(1, sorted.size)
        sorted[rank - 1]
      end

      # The four lines RV3 draws, in order.
      def lines : Array(String)
        third = if @forced_per_s > 0
                  "drawn #{rate(@drawn_per_s)}/s - forced by animation #{rate(@forced_per_s)}/s"
                else
                  "drawn #{rate(@drawn_per_s)}/s - reused #{rate(@reused_per_s)}/s"
                end
        fourth = if (draw = @draw_ms).nil?
                   "nothing redrawn"
                 elsif (deco = @decoration_ms).nil?
                   "draw #{ms(draw)} ms - no decoration"
                 else
                   "draw #{ms(draw)} ms - decoration #{ms(deco)} ms (#{(deco * 100 / draw).round.to_i}%)"
                 end
        [
          "#{rate(@fps)} fps - frame #{ms(@median_ms)} ms",
          "p95 #{ms(@p95_ms)} ms - stalls #{@stalls} in #{@span_s.round.to_i} s",
          third,
          fourth,
        ]
      end

      private def rate(per_s : Float64) : String
        per_s.round.to_i.to_s
      end

      private def ms(value : Float64) : String
        value < 10 ? value.round(2).to_s : value.round(1).to_s
      end
    end
  end
end
