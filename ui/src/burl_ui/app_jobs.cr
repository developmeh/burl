require "./app"
require "./jobs"

module Burl
  module UI
    # The app's one `Jobs` (plan 196 S3, ADR-0051), and the frame's one
    # place for their results.
    @[Part("window")]
    class App
      # Owned here for the reason `@textures` is: its lifetime is the
      # app's. Nothing submits to it yet; export is its first consumer,
      # and moves behind frames Paul approves (plan 196, S3 (c)).
      @jobs = Jobs.new

      getter jobs : Jobs

      # Called once per frame from `ui.cr`'s loop, beside its one
      # `Fiber.yield`, and nowhere else: the one point at which results
      # from off the frame change the app. In a scripted run (`drain`),
      # it first waits for every job that is not held (ADR-0051 D2), so
      # the frame that follows shows whatever a finished job would show,
      # on the same frame every run.
      #
      # A result that landed changed what the window shows without anyone
      # touching it, so it asks for a redraw (plan 1509 IDLECPU).
      def apply_finished_jobs!(drain : Bool) : Nil
        applied = drain ? @jobs.drain : @jobs.apply_finished
        async_changed! if applied > 0
        recipe_counts_follow!
        recipe_turn_frame!
      end
    end
  end
end
