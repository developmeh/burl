require "./composition"

module Burl
  module UI
    # When a shader that moves on its own may force a repaint (plan 186,
    # the pre-flip checklist in `shader_feature.cr`).
    #
    # A shader that reads `time` or `frame` changes its pixels with no
    # input. Under `Composite` a frame is redrawn only on input, on
    # `App#repaint_hint?` or on the floor, so such a shader would move
    # twice a second. The obvious fix, a `#repaint_hint?` that is true
    # while anything animates, is the most expensive one: the hint makes
    # `Composite#input_active?` true, which redraws the whole window on
    # every frame *and* sends `Pacer` to its 60 fps active rate. Measured
    # on llvmpipe on 2026-11-18 (plan 186): about 52% of a core, against
    # 12% at today's idle. The shader's own draw was about 0.27 ms of
    # that frame (the slice 11 bench). What costs is the whole-window
    # redraw it forces.
    #
    # So this is a separate verdict with its own rate. It answers `#due?`
    # at most `#fps` times a second, and only while all of these hold:
    #
    # - **Something that animates was drawn in the last redraw.** A
    #   shader records itself here from the draw that paints it, so a
    #   region that was not drawn, such as a panel that is closed, a row
    #   scrolled away or a minimised window, has no record. So does a
    #   shader that does not read `time` or `frame`, and a shader that
    #   never ran: untrusted, failed to compile, or `ShaderFeature`
    #   switched off. Each of those is a condition nothing here has to
    #   test, because the draw path already decided it.
    # - **The window is focused**, while `FREEZE_UNFOCUSED` holds.
    # - **There was input in the last `#idle_stop_seconds`**, unless it
    #   is nil, which means never. After that the animation holds its
    #   last frame, which `Composite` keeps presenting, until the next key
    #   or pointer movement.
    #
    # Paul ruled all three on plan 186 (2026-11-18). The rate is
    # *"variable and configurable but should show perf impacts"*, and the
    # idle stop is *"a configuration like a screensaver but the
    # opposite"*, so both are properties here rather than constants. The
    # settings that will set them, and how the rate's cost is shown, are
    # UI still waiting on frames; until then they hold the defaults
    # below. Unfocused freezes, as recommended.
    #
    # The records are also what decoration telemetry and the in-app frame
    # view read: per redraw, each animated or static shader with its
    # region and its CPU time, and the count of redraws this gate forced.
    # One place measures, so the span and the readout cannot disagree.
    class AnimationGate
      # Redraws per second while something animates, by default. 15 is
      # burl's idle frame rate (`Settings::DEFAULT_IDLE_FPS`), so by
      # default the pacer runs no faster than it already does when idle.
      DEFAULT_FPS = 15

      # Seconds without input after which animation stops, by default.
      DEFAULT_IDLE_STOP_SECONDS = 60.0

      # Whether an unfocused window holds its animation still (Paul,
      # 2026-11-18: *"No, freeze until focused again"*).
      FREEZE_UNFOCUSED = true

      # Redraws per second while something animates. At least 1.
      getter fps : Int32 = DEFAULT_FPS

      # Seconds without input before animation stops; nil never stops.
      property idle_stop_seconds : Float64? = DEFAULT_IDLE_STOP_SECONDS

      def fps=(value : Int32) : Int32
        @fps = {value, 1}.max
      end

      # The uniforms whose value moves with no input. A shader that
      # declares neither, or that GLSL optimised them out of (location
      # -1), draws the same pixels every frame and never needs a
      # repaint.
      ANIMATED_UNIFORMS = {"time", "frame"}

      # The pacer's frame times jitter around `1 / #fps`, so a redraw due
      # "every 66.7 ms" would miss whenever a frame arrived at 66.5. Due
      # at 90% of the period means one redraw per paced frame at `#fps`,
      # and never two per period.
      PERIOD_SLACK = 0.9

      # One shader painted in one redraw. `cpu_ms` is the CPU time of its
      # draw calls, which excludes the GPU work they queue. `rects` are the
      # cells it painted, for the composition view's outlines (RV4); nil
      # unless that view is open, so the frame path builds no array.
      # `painted` is the whole area it painted when what it painted can
      # animate, running or at rest: a tuple and so free to keep on every
      # frame, for the render manifest's `animated_rects` (plan 1509
      # NOTARGET); nil for a still, or where a site does not say.
      alias Rect = {Int32, Int32, Int32, Int32}
      record Draw, shader : String, region : String, cpu_ms : Float64, animated : Bool,
        rects : Array(Rect)? = nil, painted : Rect? = nil

      # What the last completed redraw painted.
      getter last_draws : Array(Draw) = [] of Draw
      # Redraws that happened only because this gate answered `#due?`.
      getter forced_repaints : Int64 = 0_i64

      @current = [] of Draw
      @last_redraw_at : Float64? = nil
      @last_input_at : Float64 = 0.0

      # A redraw is starting. What it records replaces the last one's.
      def begin_draw! : Nil
        @current.clear
      end

      def record!(shader : String, region : String, cpu_ms : Float64, animated : Bool,
                  rects : Array(Rect)? = nil, painted : Rect? = nil) : Nil
        @current << Draw.new(shader, region, cpu_ms, animated, rects, painted)
      end

      # A redraw finished at `elapsed` (`App#elapsed`).
      def end_draw!(elapsed : Float64) : Nil
        @last_draws, @current = @current, @last_draws
        @current.clear
        @last_redraw_at = elapsed
        @composition.observe!(elapsed, @last_draws)
      end

      # Each (region, shader) pair's recent cost and its on/off switch, for
      # the composition view (`composition.cr`).
      getter composition : CompositionLog = CompositionLog.new

      # A person did something: a key, the pointer, a resize. Not
      # `#repaint_hint?`, which an external write or an autosave also
      # raises; only a person can be idle.
      def input!(elapsed : Float64) : Nil
        @last_input_at = elapsed
      end

      # Whether a person did anything in the last `span` seconds.
      def input_within?(elapsed : Float64, span : Float64) : Bool
        elapsed - @last_input_at < span
      end

      def animating?(elapsed : Float64, focused : Bool) : Bool
        stop_reason(elapsed, focused).nil?
      end

      # Why nothing animates, or nil when something does. The settings'
      # cost line says which (REVIEW 1532, RV2 states c and d).
      enum Stop
        Nothing
        Unfocused
        Idle
      end

      def stop_reason(elapsed : Float64, focused : Bool) : Stop?
        return Stop::Nothing unless @last_draws.any?(&.animated)
        return Stop::Unfocused if FREEZE_UNFOCUSED && !focused
        stop = @idle_stop_seconds
        return Stop::Idle if stop && elapsed - @last_input_at >= stop
        nil
      end

      # Whether this frame should be redrawn so that an animation moves.
      def due?(elapsed : Float64, focused : Bool) : Bool
        return false unless animating?(elapsed, focused)
        last = @last_redraw_at
        return true if last.nil?
        elapsed - last >= PERIOD_SLACK / @fps
      end

      # Seconds from `elapsed` until the frame an animation wants next, a
      # whole period after the last redraw; 0 when it is already due, nil
      # when nothing animates. A quiet pass naps no further than this
      # (`Pacer#quiet_nap`, plan 1509 IDLEPACE).
      def due_in(elapsed : Float64, focused : Bool) : Float64?
        return nil unless animating?(elapsed, focused)
        last = @last_redraw_at || return 0.0
        {last + 1.0 / @fps - elapsed, 0.0}.max
      end

      # `Composite` redrew a frame it would otherwise have reused.
      def forced! : Nil
        @forced_repaints += 1
        @forced_this_frame = true
      end

      @forced_this_frame = false

      # Whether `#forced!` ran since this was last asked, cleared as it is
      # read. The frame ring asks once a frame (plan 186).
      def take_forced_frame? : Bool
        forced = @forced_this_frame
        @forced_this_frame = false
        forced
      end
    end
  end
end
