module Burl
  module UI
    # The last `CAPACITY` frames, one entry each: the one place frame
    # numbers come from (plan 186, REVIEW 1532).
    #
    # Three readers want frame numbers: the in-app frame and composition
    # views, plan 1509's harness (through `FrameLog`'s file), and the
    # burl-otel telemetry. If each took its own, they would disagree
    # about the same frame. So `ui.cr`'s loop fills this once per frame
    # and every reader reads it. `FrameLog` writes the entry it is handed
    # rather than timing anything itself.
    #
    # A frame is closed in two steps, because what is known about it
    # arrives at two different times:
    #
    # - `#close!`, at the end of the loop body, records what the frame
    #   did: whether it redrew, whether the animation gate forced that
    #   redraw, the draw and composite phase times, decoration's time,
    #   and the frame's events.
    # - `#tick`, at the top of the next pass, knows how long it took,
    #   start to start, as `FrameLog` has always measured it. It pushes
    #   the finished entry.
    #
    # So an entry's interval and its facts describe the same frame, and
    # the interval includes the pacer's wait inside `EndDrawing`.
    #
    # Times are UI-thread time, read with the monotonic clock. GPU time
    # is not here, and nothing that reads this should call it a total.
    class FrameRing
      # 40 s at the idle rate of 15 fps, 10 s at 60. Every entry is a
      # struct, so the ring's memory is fixed: about 120 bytes an entry.
      CAPACITY = 600

      # One finished frame. `wall_ms` is when the next frame began, which
      # is the second column `FrameLog` has always written.
      record Entry,
        frame : Int64,
        wall_ms : Int64,
        interval_ms : Float64,
        drawn : Bool,
        forced : Bool,
        draw_ms : Float64,
        composite_ms : Float64,
        decoration_ms : Float64,
        adopted_version : Int64?,
        handoff_note : Int64?,
        update_ms : Float64 = 0.0,
        refresh_ms : Float64 = 0.0,
        write_ms : Float64 = 0.0,
        yield_ms : Float64 = 0.0,
        jobs_ms : Float64 = 0.0,
        flush_ms : Float64 = 0.0,
        save_ms : Float64 = 0.0,
        compact_ms : Float64 = 0.0

      # What `#close!` learned about the frame that is running, waiting
      # for `#tick` to time it.
      record Facts,
        drawn : Bool = false,
        forced : Bool = false,
        draw_ms : Float64 = 0.0,
        composite_ms : Float64 = 0.0,
        decoration_ms : Float64 = 0.0,
        adopted_version : Int64? = nil,
        handoff_note : Int64? = nil,
        update_ms : Float64 = 0.0,
        refresh_ms : Float64 = 0.0,
        write_ms : Float64 = 0.0,
        yield_ms : Float64 = 0.0,
        jobs_ms : Float64 = 0.0,
        flush_ms : Float64 = 0.0,
        save_ms : Float64 = 0.0,
        compact_ms : Float64 = 0.0

      getter capacity : Int32

      @entries : Array(Entry)
      # Where the next entry goes once the ring is full; the oldest.
      @next = 0
      @previous : Time::Instant? = nil
      @facts = Facts.new
      @frame = 0_i64

      def initialize(@capacity : Int32 = CAPACITY)
        raise ArgumentError.new("a ring needs room for one frame") if @capacity < 1
        @entries = Array(Entry).new(@capacity)
      end

      # Ends the frame that just ran and starts timing the next. Answers
      # the finished entry, or nil on the very first pass, which has no
      # frame behind it to time.
      def tick(now : Time::Instant = Time.instant, wall : Time = Time.utc) : Entry?
        entry = nil
        if @frozen
          @facts = Facts.new
          return nil
        end
        if previous = @previous
          @frame += 1
          f = @facts
          entry = Entry.new(@frame, wall.to_unix_ms, (now - previous).total_milliseconds,
            f.drawn, f.forced, f.draw_ms, f.composite_ms, f.decoration_ms,
            f.adopted_version, f.handoff_note,
            f.update_ms, f.refresh_ms, f.write_ms, f.yield_ms, f.jobs_ms,
            f.flush_ms, f.save_ms, f.compact_ms)
          push(entry)
        end
        @previous = now
        @facts = Facts.new
        entry
      end

      @frozen = false

      # Replaces the ring's contents with `entries` and stops it taking
      # more, so a render scenario can photograph the frame view over a
      # known history (`frame-view-fixture:<name>`). Live intervals and
      # phase times are read off the real clock, which a golden cannot
      # hold still; nothing outside a script calls this.
      def load_fixture!(entries : Enumerable(Entry)) : Nil
        @entries.clear
        @next = 0
        entries.each { |entry| push(entry) }
        @frozen = true
      end

      # What the running frame did. Called once, after it has drawn or
      # stayed quiet.
      def close!(facts : Facts) : Nil
        @facts = facts
      end

      def size : Int32
        @entries.size
      end

      # Oldest first.
      def each(& : Entry ->) : Nil
        if @entries.size < @capacity
          @entries.each { |entry| yield entry }
        else
          @capacity.times { |i| yield @entries[(@next + i) % @capacity] }
        end
      end

      def last? : Entry?
        return nil if @entries.empty?
        @entries.size < @capacity ? @entries.last : @entries[(@next - 1) % @capacity]
      end

      private def push(entry : Entry) : Nil
        if @entries.size < @capacity
          @entries << entry
        else
          @entries[@next] = entry
          @next = (@next + 1) % @capacity
        end
      end

      # The columns `FrameLog` appends after its four, tab-separated and
      # without a leading tab: drawn and forced as 0 or 1, the three
      # times in ms to 3 places, then the adopted data_version and the
      # handed-off note id, each "-" when the frame had none; then, since
      # plan 1509, five more phase times from `FrameTrace` in ms: update
      # (all of `App#update`), the database refresh and the database
      # write inside it, the loop's `Fiber.yield`, and the finished jobs;
      # then the write's three parts: the body flush, the save and the
      # compaction (`FrameTrace`'s Flush, Save and Compact).
      # Appended, so every reader of the first eleven columns is
      # unchanged. A frame's present is its composite less its draw.
      #
      # The write is the autosave path's (`#write_to_database!`) only. A
      # database write made elsewhere -- following a link with the editor
      # dirty saves the body before the target loads -- is in no phase:
      # it is in what the interval holds beyond update, yield, jobs and
      # composite, which `FrameTrace` calls unaccounted. That is untimed
      # work (the link hand-off, the frame ring's own close, the loop's
      # hooks), not idle time between phases (burl-support2).
      def self.columns(entry : Entry) : String
        String.build do |io|
          io << (entry.drawn ? 1 : 0) << '\t' << (entry.forced ? 1 : 0) << '\t'
          io << entry.draw_ms.round(3) << '\t' << entry.composite_ms.round(3) << '\t'
          io << entry.decoration_ms.round(3) << '\t'
          io << (entry.adopted_version || '-') << '\t' << (entry.handoff_note || '-') << '\t'
          io << entry.update_ms.round(3) << '\t' << entry.refresh_ms.round(3) << '\t'
          io << entry.write_ms.round(3) << '\t' << entry.yield_ms.round(3) << '\t'
          io << entry.jobs_ms.round(3) << '\t'
          io << entry.flush_ms.round(3) << '\t' << entry.save_ms.round(3) << '\t'
          io << entry.compact_ms.round(3)
        end
      end
    end
  end
end
