module Burl
  module UI
    # The clock a stamp's shader reads (plan 1857, ADR-0062; Paul, 2026-11-26).
    #
    # **Pure, with no raylib in it**, so its rules are specced on the host:
    # `App` hands it `#elapsed` (the one clock a render scenario controls,
    # ADR-0024 D3) and a stamp's lineage, and gets back the `time` to push
    # and whether the stamp is still moving.
    #
    # - **A once-stamp plays when it first scrolls into view in a session**
    #   (the stamps review, item 2 B), and rests on its last frame after
    #   `duration`. The start is an in-memory value and is never stored, so
    #   nothing about one device's history reaches the file.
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

      # A database swap: the ids in the file being closed mean something
      # else in the one being opened.
      def clear : Nil
        @started.clear
      end

      def started?(lineage : String) : Bool
        @started.has_key?(lineage)
      end
    end
  end
end
