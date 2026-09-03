require "./app"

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
    # `data_version` poll is ~120 file-header reads a second at 60fps,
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
    # an `idle_fps` of 30 in settings.json and keep about half the saving.
    class Pacer
      ACTIVE_FPS = 60

      # Long enough that no gesture in progress is ever slowed: a pause
      # this long inside typing or a drag does not happen.
      IDLE_AFTER_SECONDS = 0.5

      getter current : Int32 = ACTIVE_FPS
      getter idle_fps : Int32

      @idle_since : Float64? = nil

      # `Settings#idle_fps` (#326), with `BURL_UI_IDLE_FPS` overriding
      # for the benchmark harness, on the same terms as
      # `Composite.enabled?`.
      #
      # Clamped at 1 rather than trusted: this number reaches
      # `SetTargetFPS`, a zero or negative target is a division by zero
      # inside raylib's frame pacing, and the value arrives from a
      # hand-editable JSON file. `Settings` validates what its panel
      # writes; it cannot validate what somebody types into the file.
      def initialize(settings : Settings)
        raw = ENV["BURL_UI_IDLE_FPS"]?.try(&.to_i?) || settings.idle_fps
        @idle_fps = {raw, 1}.max
      end

      # Takes `Composite#input_active?`: real input this frame, which is
      # deliberately **not** the same question as `Composite#idle?`.
      #
      # A redraw forced by `Composite::FLOOR_SECONDS` is not the user
      # doing anything, and the first version of this keyed on `#idle?`
      # and so had its timer reset by the floor's own redraw --
      # `IDLE_AFTER_SECONDS` and `FLOOR_SECONDS` are both half a
      # second, so the window qualified as idle and was disqualified in
      # the same breath, forever. It measured as `BURL_UI_IDLE_FPS=15`
      # and `=30` producing identical CPU, both equal to no pacer at
      # all: the shape of a knob wired to nothing.
      #
      # Needs no enabled-flag of its own. With `BURL_UI_COMPOSITE`
      # unset `Composite#idle?` reports the window permanently
      # *active*, so this never leaves `ACTIVE_FPS` and an unflagged
      # burl paces exactly as it always has.
      def apply(active : Bool, elapsed : Float64) : Nil
        if active
          @idle_since = nil
          target(ACTIVE_FPS)
          return
        end

        since = (@idle_since ||= elapsed)
        target(@idle_fps) if elapsed - since >= IDLE_AFTER_SECONDS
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
