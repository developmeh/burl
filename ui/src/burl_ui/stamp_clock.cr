module Burl
  module UI
    # The clock a stamp's shader reads (plan 1857, ADR-0062; Paul, 2026-11-26).
    #
    # **Pure, with no raylib in it**, so its rules are specced on the host:
    # `App` hands it `#elapsed` (the one clock a render scenario controls,
    # ADR-0024 D3) and a stamp's lineage, and gets back the `time` to push
    # and whether the stamp is still moving.
    #
    # - **A once-stamp plays each time it comes on screen** (Paul,
    #   2026-11-27, amending the stamps review's item 2 B): when it is
    #   placed, when its note is opened, and each time scrolling brings it
    #   back after it left (`#settle!`). It rests on its last frame after
    #   `duration`, and does not replay while it stays on screen. The start
    #   is an in-memory value and is never stored, so nothing about one
    #   device's history reaches the file.
    # - **A perpetual stamp plays again from 0 each time it finishes**, so its
    #   `time` wraps at `duration` and it is always running.
    # - **The start is keyed by lineage, not by the row's id.** Editing a
    #   stamped line gives the stamp a new row (`Stamps.follow!`) and it must
    #   not replay.
    class StampClock
      # Used when a shader names no duration of its own.
      DEFAULT_DURATION = 1.2

      # The shader declares its duration in its source, in a line of its
      # own: `// burl: duration 1.2` (seconds). A comment, so the GLSL
      # compiles whether or not burl reads it, and the shader's author, who
      # wrote the curve, decides how long it runs (stamps review, item 5 B).
      DURATION_PRAGMA = /^[ \t]*\/\/[ \t]*burl:[ \t]*duration[ \t]+(\d+(?:\.\d+)?)[ \t]*$/m

      # What a draw gets: the `time` to push for this frame, and whether the
      # stamp is still moving (the repaint gate asks only when the shader
      # reads time at all).
      record Reading, time : Float32, running : Bool

      def initialize
        @started = {} of String => Float64
        @on_screen = Set(String).new
      end

      # The first duration the source declares, in seconds, within 0.1 to
      # 60 (a typo cannot make a stamp that never finishes or never shows),
      # else `DEFAULT_DURATION`.
      def self.duration(source : String) : Float64
        if m = DURATION_PRAGMA.match(source)
          return m[1].to_f.clamp(0.1, 60.0)
        end
        DEFAULT_DURATION
      end

      # `lineage`'s reading at `elapsed` seconds. The first reading of a
      # lineage in this clock's life is its start.
      def read(lineage : String, animation : String, elapsed : Float64, duration : Float64) : Reading
        started = (@started[lineage] ||= elapsed)
        age = {elapsed - started, 0.0}.max
        if animation == "perpetual"
          Reading.new((age % duration).to_f32, true)
        elsif age >= duration
          Reading.new(duration.to_f32, false)
        else
          Reading.new(age.to_f32, true)
        end
      end

      # Which frame of an image sticker shows at `time` seconds into its
      # play (plan 1857 S1d step 5): the frame whose span of the cumulative
      # `delays` holds `time`. An image sticker's duration is `delays.sum`
      # (not a pragma), so `#read` hands a once-sticker that has finished
      # exactly that sum, and it rests on the last frame. A still has no
      # delays and is always frame 0.
      def self.frame_for(time : Float64, delays : Array(Float64)) : Int32
        return 0 if delays.empty?
        ends = 0.0
        delays.each_with_index do |delay, index|
          ends += delay
          return index if time < ends
        end
        delays.size - 1
      end

      # After a pass that drew the page's stickers: `on_screen` holds the
      # lineages that pass showed. A lineage that was on screen at the last
      # pass and is not now has left the screen, so its start is forgotten,
      # and its next reading starts it again (Paul, 2026-11-27: a play-once
      # sticker "plays once again" when you navigate away and back, and
      # scrolling replays it "when it first enters the screen"). A lineage
      # that stays on screen keeps its start, so it plays only once while it
      # stays. A pass happens on every redraw, and nothing leaves the screen
      # without one.
      def settle!(on_screen : Set(String)) : Nil
        @on_screen.each { |lineage| @started.delete(lineage) unless on_screen.includes?(lineage) }
        @on_screen = on_screen
      end

      # A database swap: the ids in the file being closed mean something
      # else in the one being opened.
      def clear : Nil
        @started.clear
        @on_screen = Set(String).new
      end

      def started?(lineage : String) : Bool
        @started.has_key?(lineage)
      end
    end
  end
end
