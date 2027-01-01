require "./app"

module Burl
  module UI
    # When the picture next changes without anyone touching the window
    # (plan 1509 IDLECPU).
    #
    # An idle window draws nothing, so a picture that changes on a clock
    # has to say when. Each such draw site names the moment its picture
    # next differs: the serve countdown names the next second, a footer
    # notice names the frame it expires on, a "today" names midnight.
    # `Composite` redraws once the earliest of them is reached.
    #
    # The deadlines are cleared when a redraw starts and re-stated by the
    # sites that draw in it. A site that stops drawing stops asking, so
    # nothing has to be withdrawn.
    #
    # A change that arrives from off the frame is a different shape: there
    # is no moment to name, only "something landed". Fibers and finished
    # jobs call `#async_changed!`, and `#repaint_hint?` asks
    # `#async_repaint_hint?` until a redraw has shown it.
    @[Part("window")]
    class App
      @redraw_due_at : Float64? = nil
      @redraw_due_frame : Int32? = nil
      @async_changes = 0_i64
      @async_drawn = 0_i64

      # The picture changes at `at`, on the `#elapsed` clock.
      def redraw_by(at : Float64) : Nil
        due = @redraw_due_at
        @redraw_due_at = at if due.nil? || at < due
      end

      # The picture changes on loop pass `frame` (a notice counted in
      # frames, such as `LINK_STATUS_FRAMES`).
      def redraw_at_frame(frame : Int32) : Nil
        due = @redraw_due_frame
        @redraw_due_frame = frame if due.nil? || frame < due
      end

      # Whether a stated deadline has been reached.
      def redraw_due? : Bool
        if (at = @redraw_due_at) && @elapsed >= at
          return true
        end
        if (frame = @redraw_due_frame) && @frame >= frame
          return true
        end
        false
      end

      # The earliest deadline on the `#elapsed` clock, for the manifest
      # and the specs.
      def redraw_due_at : Float64?
        @redraw_due_at
      end

      def redraw_due_frame : Int32?
        @redraw_due_frame
      end

      # Called by `#draw_guarded` before a redraw. The sites that draw in
      # it state their deadlines again.
      # The pass that last drew a frame. Anything whose answer is a
      # question about what is on screen (the hover hit test) can key on
      # it: every edit, undo, resize, font change or reload that changes
      # the layout also draws (plan 1509 IDLEUPDATE).
      getter drawn_frame : Int32 = -1

      def begin_redraw_due! : Nil
        @drawn_frame = @frame
        @redraw_due_at = nil
        @redraw_due_frame = nil
        @async_drawn = @async_changes
        standing_deadlines!
      end

      # How often a picture with no moment of its own is redrawn while it
      # changes: today's 0.5 s floor, kept for exactly these.
      STANDING_REDRAW_SECONDS = 0.5

      # Pictures that change continually rather than at a moment:
      #
      # - A fetch or send in progress. Its fiber moves the byte count many
      #   times a second; the panel shows it twice a second, as it did
      #   under the old floor, and the frame after it ends.
      # - The frame view, once a second while it shows. It is an
      #   instrument, so this is a known, deliberate cost: an open frame
      #   view draws one frame a second, and the view counts that frame.
      private def standing_deadlines! : Nil
        redraw_by(@elapsed + STANDING_REDRAW_SECONDS) if transfer_running?
        redraw_by(@elapsed + 1.0) if frame_view_drawn?
      end

      # A result landed from off the frame: a fiber's answer or a job.
      def async_changed! : Nil
        @async_changes += 1
      end

      # True until a redraw has started since the last `#async_changed!`.
      def async_repaint_hint? : Bool
        @async_changes != @async_drawn
      end

      # The next local midnight on the `#elapsed` clock, for a picture that
      # says "today" or "yesterday" (the pair list's last synced, the
      # history pane's days).
      def redraw_at_midnight(now : Time = Time.local) : Nil
        redraw_by(@elapsed + App.seconds_to_midnight(now))
      end

      def self.seconds_to_midnight(now : Time) : Float64
        midnight = now.at_beginning_of_day.shift(days: 1)
        {(midnight - now).total_seconds, 0.0}.max
      end

      # The next whole second of the wall clock, for a countdown drawn in
      # seconds. The serve code's countdown turns on the wall clock's
      # second (`Serve::Gate#seconds_remaining`), not on `#elapsed`'s,
      # so this aims at that edge rather than a second from now.
      def redraw_next_wall_second(now : Time = Time.utc) : Nil
        redraw_by(@elapsed + App.seconds_to_next(now, 1))
      end

      # The next whole minute, for a clock drawn as `%H:%M` or a schedule
      # checked by the minute.
      def redraw_next_wall_minute(now : Time = Time.utc) : Nil
        redraw_by(@elapsed + App.seconds_to_next(now, 60))
      end

      # Seconds from `now` to the next multiple of `step` seconds since the
      # epoch. Always above zero, so a site drawn exactly on the edge
      # still names the following one rather than the current instant.
      def self.seconds_to_next(now : Time, step : Int32) : Float64
        into = now.to_unix_f % step
        step - into
      end
    end
  end
end
