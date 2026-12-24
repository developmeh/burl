module Burl
  module UI
    class App
      # How long after the last change the window looks for a triggered
      # recipe to run, so a burst of edits starts one run.
      TRIGGER_QUIET = 2.0

      @trigger_seen : Burl::Recipe::Trigger::Seen? = nil
      @trigger_seen_of : String? = nil
      # The notebook as it was at the last change and at the last look.
      @trigger_changed : {Int64, Int64}? = nil
      @trigger_looked : {Int64, Int64}? = nil
      @trigger_minute : Int64? = nil
      # When to look, on `#elapsed`'s clock.
      @trigger_at = 0.0

      private def trigger_seen : Burl::Recipe::Trigger::Seen
        kept = @trigger_seen
        return kept if kept && @trigger_seen_of == @db.path
        @trigger_seen_of = @db.path
        @trigger_changed = @trigger_looked = @trigger_minute = nil
        @trigger_seen = Burl::Recipe::Trigger::Seen.new(@db.path)
      end

      # Once a frame: runs the triggered recipes a change is waiting for, two
      # seconds after the last one, and once a minute for what the floor
      # held. It waits wherever a scheduled run waits (`#run_due_recipes!`),
      # and a long list is worked out off the window by the same pass.
      def run_triggered_recipes! : Nil
        seen = trigger_seen
        state = {@db_data_version, @db.commits}
        if state != @trigger_changed
          @trigger_changed = state
          @trigger_at = @elapsed + TRIGGER_QUIET
        end
        now = schedule_now
        minute = now.to_unix // 60
        return if @trigger_looked == state && @trigger_minute == minute
        return redraw_by(@trigger_at) if @elapsed < @trigger_at
        return if trigger_held?
        @trigger_looked = state
        @trigger_minute = minute
        run_triggered!(seen, now)
      end

      private def trigger_held? : Bool
        read_only? || held_elsewhere? || damaged? || queue_waiting? || editing_body? || @body_autosaver.dirty? ||
          !@recipe_kept.working.empty? || !@recipe_kept.starting.nil? || !@due_pass.started.nil?
      end

      private def run_triggered!(seen : Burl::Recipe::Trigger::Seen, now : Time) : Nil
        done = [] of Burl::Recipe::Schedule::Done
        refusing("run triggered recipes") do
          log = Burl::Recipe::Trigger::RunLog.new(@db.db, while_closed: false)
          @due_pass.off_window = lists_shown_first? && @db.path != ":memory:"
          acceptance = Burl::Recipe::Acceptance.new(@db.db, @notes)
          run = -> { Burl::Recipe::Trigger.run_due!(@notes, acceptance, log, seen, now, pass: @due_pass) }
          done = (queue = @write_queue) ? queue.refusing { run.call } : run.call
        rescue ex
          raise ex unless Burl::WriteQueue.lock?(ex)
          # The due-check finishes the run the pass holds once the lock frees.
          recipe_due_recheck!
        end
        say_triggered!(done)
        recipe_work_due! if @due_pass.suspended?
      end

      private def triggered_silent?(ran : Burl::Recipe::Schedule::Done) : Bool
        ran.scheduled_for.starts_with?(Burl::Recipe::Schedule::TRIGGERED) && ran.outcome != "failed" && ran.wrote.empty?
      end

      # What is under the watched note at the accept starts nothing.
      private def recipe_accept_triggered!(id : Int64) : Nil
        @notes.find(id).try { |recipe| Burl::Recipe::Trigger.accepted!(@notes, trigger_seen, recipe) }
      end

      # A run with nothing to change says nothing: it leaves no row either.
      private def say_triggered!(done : Array(Burl::Recipe::Schedule::Done)) : Nil
        said = done.reject { |ran| triggered_silent?(ran) }
        return if said.empty?
        reload_from_disk!
        message = Burl::RecipeTimer::Notice.due_check_text(said, timed: false)
        said.any?(&.outcome.==("failed")) ? say_refusal!(message) : say_status!(message)
      end

      # A run `@due_pass` finished later, off the window, that a trigger had
      # started: what it wrote is taken as seen.
      private def settle_triggered!(done : Array(Burl::Recipe::Schedule::Done)) : Nil
        triggered = done.select(&.scheduled_for.starts_with?(Burl::Recipe::Schedule::TRIGGERED))
        return if triggered.empty?
        refusing("run triggered recipes") do
          log = Burl::Recipe::Trigger::RunLog.new(@db.db, while_closed: false)
          Burl::Recipe::Trigger.settle(@notes, log, trigger_seen, triggered, schedule_now)
        end
      end
    end
  end
end
