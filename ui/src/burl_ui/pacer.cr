require "./app"
require "./animation_gate"

module Burl
  module UI
    # Runs the window slower while nothing is happening (#324).
    #
    # ## Why this and not more compositing
    #
    # `Composite` made a clean frame cheap; it did not make it free,
    # and it could not, because the cost that survives it is the
    # vsync'd buffer swap rather than anything burl computes. The
    # measurement that settled it -- baseline against composited, at
    # three target frame rates, three sweeps agreeing:
    #
    #     fps   baseline   composited
    #      60     ~4.4%       ~2.6%
    #      30     ~2.7%       ~1.8%
    #      15     ~1.6%       ~1.05%
    #
    # **Frame rate moves it further than compositing does, and the two
    # multiply**: 4.4% to 1.05% is a little over four to one. Two other
    # things that were measured first and are worth less than either --
    # memoising the per-frame SQL, and gating `App#update` -- are about
    # 0.2 points each, which is why neither is the headline.
    #
    # There is a second benefit that is not about CPU. `App#update`'s
    # `observed_version` poll (a `PRAGMA data_version` plus a counter)
    # is ~120 file-header reads a second at 60fps,
    # and `Database#save`'s comment is explicit that a reader holding
    # neither the `flock` nor a SQLite lock is exposed to ADR-0011's
    # checkpoint-truncate-append window -- which is how a racing
    # `burl-mcp` save produces `database disk image is malformed`
    # rather than `database is locked`. Idling at 15fps makes that ~30
    # reads a second. The same change that saves the CPU narrows a race
    # this project has already been bitten by.
    #
    # ## The cost, stated plainly
    #
    # The first event after a pause waits out whatever remains of the
    # current slow frame -- up to 1/`#idle_fps` of a second, so ~66ms at
    # 15fps. Snapping back to `ACTIVE_FPS` cannot undo that, because by
    # the time the event is visible the wait has already happened; it
    # only makes the *second* event fast. Nothing here can fix that
    # without an event-driven loop, and `composite.cr` explains at
    # length why burl may not have one.
    #
    # That is why `IDLE_AFTER_SECONDS` is generous rather than eager. A
    # window only slows down after half a second of genuinely nothing,
    # so no gesture anybody is in the middle of ever pays the penalty --
    # the penalty is only ever paid by the first keystroke of a session
    # resumed after a pause, where 66ms is at the edge of noticing.
    # Somebody who would rather not pay it at all can set
    # an `idle_fps` of 30 and keep about half the saving -- in the
    # settings panel since #330, where it is a spinner beside the switch
    # that turns the whole of this off, rather than in settings.json
    # where nobody was ever going to find it.
    class Pacer
      ACTIVE_FPS = 60

      # Long enough that no gesture in progress is ever slowed: a pause
      # this long inside typing or a drag does not happen.
      IDLE_AFTER_SECONDS = 0.5

      getter current : Int32 = ACTIVE_FPS
      getter idle_fps : Int32

      @idle_since : Float64? = nil

      # The `Settings` this was built from, kept so `#apply` can re-ask
      # it (#330): `idle_fps` has a settings
      # panel row now, and a number that only took effect on the next
      # launch would be a spinner wired to nothing -- which is the exact
      # symptom this class was born measuring, a knob that moved and
      # changed no CPU.
      #
      # Here rather than pushed from `App` for `Composite`'s reason:
      # `ui.cr` owns this object, `App` has no reference to it, and a
      # push would need one plus a second copy of the value.
      @settings : Settings

      def initialize(@settings : Settings)
        @idle_fps = Pacer.idle_fps_for(@settings)
      end

      # The number `SetTargetFPS` may be given, from the file or from
      # the benchmark harness's override.
      #
      # Clamped at 1 rather than trusted, and the clamp stays here even
      # though `Settings#set_idle_fps!` clamps what the panel writes:
      # this value reaches raylib's frame pacing, a zero or negative
      # target is a division by zero inside it, and the file between the
      # two is hand-editable. `Settings` validates what its panel
      # writes; it cannot validate what somebody types into the file.
      def self.idle_fps_for(settings : Settings) : Int32
        raw = ENV["BURL_UI_IDLE_FPS"]?.try(&.to_i?) || settings.idle_fps
        {raw, 1}.max
      end

      # Takes `Composite#input_active?`: real input this frame, which is
      # deliberately **not** the same question as `Composite#idle?`.
      #
      # A redraw forced by the floor, a deadline (`App#redraw_by`) or an
      # animation is not the user doing anything. Keyed on `#idle?`, this
      # timer is reset by each of them: with `FLOOR_SECONDS` and
      # `IDLE_AFTER_SECONDS` both half a second (the floor before plan 1509
      # IDLECPU), the window qualified as idle and was disqualified in the
      # same breath, forever. It measured as `BURL_UI_IDLE_FPS=15`
      # and `=30` producing identical CPU, both equal to no pacer at
      # all: the shape of a knob wired to nothing.
      #
      # Needs no enabled-flag of its own, and the reason moved under it
      # in #326 without changing the conclusion. It used to be that
      # `BURL_UI_COMPOSITE` unset meant compositing off, and a disabled
      # `Composite` reports the window permanently *active* -- so this
      # never left `ACTIVE_FPS`. Unset now means "read the file", whose
      # default (`Settings::DEFAULT_COMPOSITE_FRAMES`) is on, so the
      # ordinary window does leave it. What still holds is the
      # dependency: this class paces nothing that `Composite` is not
      # already gating, because `#input_active?` is stuck true whenever
      # `Composite.enabled?` answers false, whether that came from the
      # variable or from the settings panel.
      def apply(active : Bool, elapsed : Float64, animating : Bool = false,
                animation_fps : Int32 = AnimationGate::DEFAULT_FPS) : Nil
        # Re-read every frame (#330), so the settings panel's spinner is
        # a live control. `#target` only calls `SetTargetFPS` when the
        # number actually changes, so a window already idling at 15 that
        # is asked for 30 moves on the next frame and one that is not
        # idle pays nothing.
        @idle_fps = Pacer.idle_fps_for(@settings)
        if active
          @idle_since = nil
          target(ACTIVE_FPS)
          return
        end

        since = (@idle_since ||= elapsed)
        if elapsed - since >= IDLE_AFTER_SECONDS
          target(Pacer.idle_target(@idle_fps, animating, animation_fps))
        end
      end

      # The idle frame rate, raised to `animation_fps` (`AnimationGate#fps`) while an
      # animation runs. Never lowered: a person who set idle to 30 keeps
      # 30. An animation does not count as input, so it never reaches
      # `ACTIVE_FPS` either (plan 186; `animation_gate.cr` has the cost).
      def self.idle_target(idle_fps : Int32, animating : Bool, animation_fps : Int32) : Int32
        animating ? {idle_fps, animation_fps}.max : idle_fps
      end

      # One frame at the current rate.
      def frame_time : Time::Span
        (1.0 / @current).seconds
      end

      # How long a quiet pass naps in place of the `EndDrawing` it skips
      # (plan 1509 IDLECPU): what is left of one frame since the pass
      # started at `started`, as raylib's own wait counts it, and never
      # less than zero. A whole frame on top of the pass's own update made
      # every quiet pass at 60 fps take update + 16.7 ms, and typing's
      # frames.type rose from about 17 ms to 28 ms (perf gate, desk,
      # 2026-12-11).
      #
      # `due_in`, when an animation runs, is the seconds from the pass's
      # start to the frame it wants next (`AnimationGate#due_in`), and the
      # nap ends there if that is sooner (plan 1509 IDLEPACE). Without it,
      # an animation lost every other frame: the drawn pass after a quiet
      # one returns from `EndDrawing` at once (raylib's own clock counts
      # from the swap two passes back), the next pass arrives early and
      # not yet due, and its nap ran a whole frame past the due time. The
      # drift edge shader drew about 10 frames a second at an Animation
      # fps of 15 (laptop, 2026-12-11).
      def quiet_nap(started : Time::Instant, now : Time::Instant = Time.instant,
                    due_in : Float64? = nil) : Time::Span
        Pacer.quiet_nap(frame_time, now - started, due_in)
      end

      # `#quiet_nap` without the clock, for the specs: `spent` is how long
      # the pass has run so far.
      def self.quiet_nap(frame : Time::Span, spent : Time::Span, due_in : Float64?) : Time::Span
        left = frame - spent
        if due_in
          until_due = due_in.seconds - spent
          left = until_due if until_due < left
        end
        left > Time::Span.zero ? left : Time::Span.zero
      end

      # `SetTargetFPS` only when the number actually changes. raylib
      # recomputes its target frame time on every call, and a frame
      # that reset it 60 times a second would be a strange way to save
      # work.
      private def target(fps : Int32) : Nil
        return if @current == fps
        @current = fps
        Raylib.set_target_fps(fps)
      end
    end
  end
end
