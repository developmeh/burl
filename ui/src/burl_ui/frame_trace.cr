require "burl-backend/burl/trace"

module Burl
  module UI
    # A frame slower than `SLOW_MS` reports itself as one span,
    # `burl.ui.slow_frame`, with how long each phase of it took (plan 285,
    # BUG FRAMETRACE). Paul's freeze of 2026-10-17 left no span over 251 ms
    # in his telemetry, so the stall was in work nothing traced. This
    # times the whole frame, so the next one names its phase.
    #
    # **A frame that is not slow costs timestamps and nothing else.** Each
    # phase reads the monotonic clock twice and adds into a fixed array;
    # nothing is allocated, and nothing reaches the tracer. The span, and
    # its attributes, are built only for a frame already over the
    # threshold. It follows the tracing settings like every other span:
    # with tracing off, `Burl::Trace.tracer` is the disabled one and the
    # span is never built (`Span#recording?`).
    #
    # A frame is measured start to start, from one `#begin_frame!` to the
    # next, as `FrameLog` measures it. So the time between phases (the
    # loop's own condition, the frame log's write) is in the frame too,
    # and is reported as `unaccounted_ms` rather than lost.
    class FrameTrace
      # Paul's freeze was a frame of seconds; a frame at 60 fps is 16 ms.
      # 250 ms is long enough that ordinary contention never reaches it,
      # and short enough that his telemetry's longest span, 251 ms, would.
      SLOW_MS = 250

      # The phases a frame is timed in. Some run inside others: the three
      # `update` parts inside `Update`, `Draw` inside `Composite`. Each is
      # reported with its own whole time, so a parent includes its parts.
      enum Phase
        # `App#update`, all of it, and a hand-off's follow
        # (`App#follow_handoff_link!`), which ui.cr runs just before it.
        Update
        # `#refresh_from_database!`, the frame's reads.
        RefreshFromDatabase
        # `#detect_external_change!`, inside the refresh.
        DetectExternalChange
        # `#reload_from_disk!`, inside the detect, when another program wrote.
        Reload
        # `#write_to_database!`, the autosave's flush and save.
        WriteToDatabase
        # The loop's one `Fiber.yield`, where another fiber can hold the thread.
        Yield
        # `App#apply_finished_jobs!`.
        Jobs
        # `Composite#frame`: the draw and the present around it.
        Composite
        # `App#draw_guarded`, inside the composite.
        Draw
        # Inside `WriteToDatabase` (plan 1509): the body flush (`#flush_body!`),
        # and the tail autosave as `save_or_compact!` runs it, a save or a
        # compaction. A slow write frame then says which of the three it was.
        Flush
        Save
        Compact
      end

      # For the span's `slowest_phase`: each phase's parent, so its own
      # time is its whole time less its parts'.
      PARENT = {
        Phase::RefreshFromDatabase  => Phase::Update,
        Phase::DetectExternalChange => Phase::RefreshFromDatabase,
        Phase::Reload               => Phase::DetectExternalChange,
        Phase::WriteToDatabase      => Phase::Update,
        Phase::Draw                 => Phase::Composite,
        Phase::Flush                => Phase::WriteToDatabase,
        Phase::Save                 => Phase::WriteToDatabase,
        Phase::Compact              => Phase::WriteToDatabase,
      }

      @nanos = StaticArray(Int64, 12).new(0_i64)
      @runs = StaticArray(Int32, 12).new(0)

      # How long a phase has run so far this frame, in ms. Read by
      # `FrameRing`'s close at the end of the loop body, before the next
      # `#begin_frame!` resets it (plan 186).
      def ms_of(phase : Phase) : Float64
        @nanos[phase.value] / 1_000_000.0
      end

      @started : Time::Instant? = nil
      @frame = 0_i64

      def initialize(@slow_ms : Int32 = SLOW_MS)
      end

      # Phase names as the span spells them, one string each, made once.
      ATTRIBUTE_NAMES = Phase.values.map { |phase| phase.to_s.underscore }

      # At the top of every frame. Ends the frame before it, which emits
      # its span when it was slow, and starts this one.
      def begin_frame!(frame : Int64, now : Time::Instant = Time.instant) : Nil
        if started = @started
          took = now - started
          emit(started, took) if took.total_milliseconds > @slow_ms
        end
        @nanos.fill(0_i64)
        @runs.fill(0)
        @started = now
        @frame = frame
      end

      # Times one phase. `yield`, so the block is inlined and nothing is
      # allocated for it. A phase that raises is still timed.
      def time(phase : Phase, &)
        from = Time.instant
        begin
          yield
        ensure
          add(phase, Time.instant - from)
        end
      end

      # The time a phase took, added to this frame's.
      def add(phase : Phase, took : Time::Span) : Nil
        @nanos[phase.value] += took.total_nanoseconds.to_i64
        @runs[phase.value] += 1
      end

      private def emit(started : Time::Instant, took : Time::Span) : Nil
        Burl::Trace.tracer.span("burl.ui.slow_frame", started: started) do |span|
          next unless span.recording?
          describe(span.attributes, took)
        end
      end

      # The span's attributes: the frame, its length, and each phase that
      # ran, by whole time and by count. Public for the spec, which reads
      # them without a tracer.
      def describe(attributes : Burl::OTel::Attributes, took : Time::Span) : Nil
        total = took.total_nanoseconds.to_i64
        attributes["burl.ui.frame"] = @frame
        attributes["burl.ui.frame.duration_ms"] = ms(total)
        attributes["burl.ui.frame.threshold_ms"] = @slow_ms
        ran = [] of Burl::OTel::AttributeValue
        outer = 0_i64
        slowest = nil.as(Phase?)
        slowest_own = -1_i64
        Phase.each do |phase|
          next if @runs[phase.value].zero?
          name = ATTRIBUTE_NAMES[phase.value]
          ran << name
          attributes["burl.ui.frame.#{name}_ms"] = ms(@nanos[phase.value])
          attributes["burl.ui.frame.#{name}_runs"] = @runs[phase.value]
          outer += @nanos[phase.value] unless ancestor_ran?(phase)
          own = own_nanos(phase)
          if own > slowest_own
            slowest = phase
            slowest_own = own
          end
        end
        attributes["burl.ui.frame.phases"] = ran
        # The present: the composite less the draw inside it.
        unless @runs[Phase::Composite.value].zero?
          attributes["burl.ui.frame.present_ms"] = ms(own_nanos(Phase::Composite))
        end
        unaccounted = {total - outer, 0_i64}.max
        attributes["burl.ui.frame.unaccounted_ms"] = ms(unaccounted)
        # The phase whose own time was longest (`present` for the
        # composite's own), or `unaccounted` when the time between phases
        # was longer than any of them.
        attributes["burl.ui.frame.slowest_phase"] =
          if slowest && slowest_own >= unaccounted
            slowest.composite? ? "present" : ATTRIBUTE_NAMES[slowest.value]
          else
            "unaccounted"
          end
      end

      # Whether a phase ran inside another this frame, so its time is
      # already in that one's. A reload outside a timed detect is not.
      private def ancestor_ran?(phase : Phase) : Bool
        while parent = PARENT[phase]?
          return true unless @runs[parent.value].zero?
          phase = parent
        end
        false
      end

      # A phase's time less its parts'. The present is `composite` less
      # `draw`.
      private def own_nanos(phase : Phase) : Int64
        own = @nanos[phase.value]
        PARENT.each { |child, parent| own -= @nanos[child.value] if parent == phase }
        own
      end

      private def ms(nanos : Int64) : Float64
        (nanos / 1_000_000.0).round(3)
      end
    end
  end
end
