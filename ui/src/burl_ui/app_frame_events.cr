require "./app"
require "./frame_log"
require "./composite"
require "./frame_ring"
require "./app_frame_view"
require "./app_composition"
require "./decoration_trace"
require "./animation_cost"
require "./app_animation_settings"

module Burl
  module UI
    # The frame ring, and the two events a frame can carry into it
    # (plan 186, REVIEW 1532; asked for by plan 1509's harness).
    #
    # The events are data only. Nothing draws them. They let a driver
    # match a frame by identity rather than by a time window:
    #
    # - **an external change adopted**: the frame on which another
    #   writer's change reached this window, carrying the `data_version`
    #   adopted. It is marked where `@external_change_frame` is set, which
    #   happens only when the change moved a note or a shader, so a
    #   commit that changed nothing on screen marks nothing.
    # - **a note opened through the hand-off**: the frame on which a
    #   `burl://` link handed over by a second launch changed the note the
    #   body shows, carrying that note. Only the hand-off's `note` verb
    #   marks it (`ui.cr`, through `#follow_handoff_link!`); a link
    #   clicked inside the window is not a hand-off. A followed link that
    #   opened nothing marks nothing: one to the note already shown, or
    #   one the guidance editor refused to leave for (burl-support's
    #   break pass). Otherwise plan 1509's hand-off timings would mix in
    #   near-zero samples of opens that did no work.
    #
    # Each is taken once, by the loop's close of the frame, and cleared.
    @[Part("window")]
    class App
      # The last `FrameRing::CAPACITY` frames. `ui.cr` fills it; the
      # frame and composition views read it.
      getter frame_ring : FrameRing = FrameRing.new

      @frame_adopted_version : Int64? = nil
      # When Animation fps last changed, for the cost line: measured once a
      # rate has run `AnimationCost::MEASURE_S`, estimated before.
      getter animation_rate_since : Float64 = 0.0
      # What the measured cost line measures: the rate, Slow when idle, and
      # whether anything is animating now. A change to any of them dates a
      # new measurement (burl-support2's F1: a window refocused after minutes
      # unfocused read its stopped frames as the running cost). Nil after a
      # file switch, so the first frame of the new file dates one too.
      @animation_regime : {Int32, Bool, Bool}? = nil
      @frame_handoff_note : Int64? = nil

      # This frame adopted another writer's change at `version`.
      def mark_external_adoption!(version : Int64) : Nil
        @frame_adopted_version = version
      end

      # Follows a `burl://` link the hand-off delivered, as
      # `#follow_burl_link!` does and answering what it answers, and marks
      # this frame only if the body now shows a different note.
      #
      # Timed as `Update` (plan 1509, the dirty switch). ui.cr calls this
      # before `#update`, outside every phase, so a switch made with the
      # editor dirty used to log its commit, about 100 ms on the 3,000-line
      # note, as the frame's unaccounted time, not as update.
      def follow_handoff_link!(url : String) : Bool
        @frame_trace.time(:update) do
          before = @body_note_id
          if url.ends_with?(NoteRef::UNHELD_SUFFIX)
            arrive_unheld_note_link!(url.rchop(NoteRef::UNHELD_SUFFIX))
            followed = true
          else
            link = url.rchop(NoteRef::HOME_SUFFIX)
            followed = follow_burl_link!(link)
            arrive_missing_note_link!(link) if !followed && link != url
          end
          after = @body_note_id
          @frame_handoff_note = after if followed && after && after != before
          # Plan 1509 IDLECPU: the link came from another process, not a
          # key, so an idle window would not draw what it opened.
          async_changed!
          followed
        end
      end

      # Called once, first thing in each pass of `ui.cr`'s loop. It
      # closes the frame that just ended into the ring, then times it, then
      # hands `FrameLog` that same entry, from the same two clock readings,
      # so the file and the ring cannot disagree.
      #
      # Closing at the top of the next pass rather than at the end of this
      # one, because everything a frame did is still intact here: the
      # phase times (`FrameTrace#begin_frame!` resets them just after),
      # `Composite`'s redraw (its next verdict has not been asked), the
      # gate's forced flag and the frame's events. And it keeps the loop's
      # change to one line, which `ui.cr`'s 500-line shape limit needs.
      # Decoration's telemetry (`DecorationTrace`): one span per 10 s window
      # in which decoration drew, naming shaders by `.identify` from the open
      # file's sources.
      getter decoration_trace : DecorationTrace { DecorationTrace.new(->(name : String) { @shader_sources[name]? }) }
      private NO_DRAWS = [] of AnimationGate::Draw

      def frame_ring_tick!(frame_log : FrameLog?, composite : Composite) : Nil
        apply_animation_settings!(Raylib.window_focused?)
        drawn = composite.drew_last_frame?
        adopted, handed = take_frame_events
        forced = @animation_gate.take_forced_frame?
        draw_ms = @frame_trace.ms_of(FrameTrace::Phase::Draw)
        decoration_trace.observe!(Time.instant, drawn, forced, draw_ms, drawn ? @animation_gate.last_draws : NO_DRAWS)
        @frame_ring.close!(FrameRing::Facts.new(
          drawn: drawn,
          forced: forced,
          draw_ms: draw_ms,
          composite_ms: @frame_trace.ms_of(FrameTrace::Phase::Composite),
          decoration_ms: drawn ? @animation_gate.last_draws.sum(&.cpu_ms) : 0.0,
          adopted_version: adopted,
          handoff_note: handed,
          # Plan 1509: where a frame's time went when it was not drawing.
          # `FrameTrace` times these every frame already; this copies the
          # Float64s it holds, reading no clock and allocating nothing. The
          # log's string is built only when `BURL_UI_FRAME_LOG` is set.
          update_ms: @frame_trace.ms_of(FrameTrace::Phase::Update),
          refresh_ms: @frame_trace.ms_of(FrameTrace::Phase::RefreshFromDatabase),
          write_ms: @frame_trace.ms_of(FrameTrace::Phase::WriteToDatabase),
          yield_ms: @frame_trace.ms_of(FrameTrace::Phase::Yield),
          jobs_ms: @frame_trace.ms_of(FrameTrace::Phase::Jobs),
          flush_ms: @frame_trace.ms_of(FrameTrace::Phase::Flush),
          save_ms: @frame_trace.ms_of(FrameTrace::Phase::Save),
          compact_ms: @frame_trace.ms_of(FrameTrace::Phase::Compact)))
        now = Time.instant
        wall = Time.utc
        finished = @frame_ring.tick(now, wall)
        frame_log.try(&.tick(wall, now, extra: finished.try { |entry| FrameRing.columns(entry) }))
      end

      # The two animation settings (plan 186, REVIEW 1532 Q1 and Q5), handed
      # to `AnimationGate` once a frame, so a spinner step or a dropdown pick
      # takes effect on the next frame with nothing else to notify.
      def apply_animation_settings!(focused : Bool) : Nil
        @animation_gate.fps = @settings.animation_fps
        @animation_gate.idle_stop_seconds = @settings.animation_stop_after
        running = @animation_gate.stop_reason(@elapsed, focused).nil?
        regime = {@settings.animation_fps, @settings.composite_frames, running}
        @animation_rate_since = @elapsed if regime != @animation_regime
        @animation_regime = regime
      end

      # Another file's frames are not this one's cost (`App#reset_to!`).
      def restart_animation_measure! : Nil
        @animation_regime = nil
      end

      # The settings panel's cost line (`AnimationCost`), from this window's
      # focus, the gate, the ring and the two settings.
      def animation_cost_line : String
        entries = [] of FrameRing::Entry
        @frame_ring.each { |entry| entries << entry }
        label = Settings::ANIMATION_STOP_LABELS.split(';')[@settings.animation_stop_index]
        AnimationCost.line(@settings.composite_frames,
          @animation_gate.stop_reason(@elapsed, Raylib.window_focused?),
          label, @settings.animation_fps, entries, @elapsed - @animation_rate_since)
      end

      # This frame's events, cleared as they are read.
      def take_frame_events : {Int64?, Int64?}
        events = {@frame_adopted_version, @frame_handoff_note}
        @frame_adopted_version = nil
        @frame_handoff_note = nil
        events
      end
    end
  end
end
