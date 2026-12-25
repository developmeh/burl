module Burl
  module UI
    class App
      @trigger_seen : Burl::Recipe::Trigger::Seen? = nil
      @trigger_seen_of : String? = nil
      # The notebook as it was at the last look.
      @trigger_looked : {Int64, Int64}? = nil
      @trigger_minute : Int64? = nil
      # When a change that waits may start a run, on `#schedule_now`'s clock.
      @trigger_wake : Int64? = nil
      # No run starts before this, on `#elapsed`'s clock: the window is left
      # at least as long between two runs as the last one took.
      @trigger_free_at = 0.0

      private def trigger_seen : Burl::Recipe::Trigger::Seen
        kept = @trigger_seen
        return kept if kept && @trigger_seen_of == @db.path
        @trigger_seen_of = @db.path
        @trigger_looked = @trigger_minute = @trigger_wake = nil
        @trigger_seen = Burl::Recipe::Trigger::Seen.new(@db.path)
      end

      # Once a frame: looks after each change, when a recipe's wait or spacing
      # ends, and once a minute, and starts at most one run. It waits
      # wherever a scheduled run waits (`#run_due_recipes!`),
      # and a long list is worked out off the window by the same pass.
      def run_triggered_recipes! : Nil
        seen = trigger_seen
        state = {@db_data_version, @db.commits}
        now = schedule_now
        minute = now.to_unix // 60
        wake = @trigger_wake
        due = wake && now.to_unix_ms >= wake
        if @trigger_looked == state && @trigger_minute == minute && !due
          wake.try { |at| redraw_by(@elapsed + (at - now.to_unix_ms) / 1000.0) }
          return
        end
        return redraw_by(@trigger_free_at) if @elapsed < @trigger_free_at
        return if trigger_held?
        @trigger_looked = state
        @trigger_minute = minute
        started = Time.instant
        if run_triggered!(seen, now)
          @trigger_free_at = @elapsed + (Time.instant - started).total_seconds
        end
        # Never at once again: another program may hold the seen file.
        soonest = (now + BurlRecipe::Trigger::DEFAULT_WAIT).to_unix_ms
        @trigger_wake = Burl::Recipe::Trigger.next_ms(seen).try { |at| {at, soonest}.max }
        @trigger_wake.try { |at| redraw_by(@elapsed + (at - now.to_unix_ms) / 1000.0) }
      end

      # The note the open recipe's `Trigger:` line names, as the editor
      # reads.
      private def recipe_trigger_parent : Burl::Note?
        ref = BurlRecipe::Trigger.ref_of(BurlRecipe::Parser.note(recipe_subject_text)) || return nil
        @notes.resolve_ref(ref).try { |id| @notes.find(id) }
      end

      # Why the open recipe is held, as the bar says it, or nil.
      private def recipe_held_words : String?
        return nil unless recipe_trigger_parent
        note = @body_note_id.try { |id| @notes.find(id) } || return nil
        return Burl::Recipe::Trigger::Words::STOPPED if Burl::Recipe::Trigger.stopped?(trigger_seen, note.stable_id)
        day, ran = Burl::Recipe::Trigger.held(trigger_seen, note.stable_id) || return nil
        failed = Burl::Recipe::Trigger.failures(trigger_seen, note.stable_id)
        return Burl::Recipe::Trigger::Words.failing(failed) if failed >= Burl::Recipe::Trigger::FAILURES_HELD
        redraw_at_midnight
        Burl::Recipe::Trigger::Words.held(day, ran, schedule_now.to_s("%F"))
      end

      # What the bar says of a recipe that runs by itself: that it is held,
      # else its schedule, else what it runs on. Nil for one that does
      # neither.
      private def recipe_auto_status : String?
        recipe_held_words || recipe_schedule_status || recipe_runs_words
      end

      private def recipe_runs_words : String?
        parent = recipe_trigger_parent || return nil
        return Burl::Recipe::Trigger::Words.put_away(parent.title, parent.read_only_word) if parent.read_only?
        Burl::Recipe::Trigger::Words.runs(parent.title)
      end

      # Whether the open recipe is held or stopped, so no change starts it.
      private def recipe_trigger_waits_for_person? : Bool
        note = @body_note_id.try { |id| @notes.find(id) } || return false
        !Burl::Recipe::Trigger.held(trigger_seen, note.stable_id).nil? ||
          Burl::Recipe::Trigger.stopped?(trigger_seen, note.stable_id)
      end

      # Whether the bar offers stop to a recipe that is running by itself.
      private def recipe_trigger_active? : Bool
        return false unless recipe_trigger_parent
        note = @body_note_id.try { |id| @notes.find(id) } || return false
        Burl::Recipe::Trigger.active?(trigger_seen, note.stable_id, schedule_now)
      end

      # Stop on a recipe with a `Trigger:` line also holds it until go on.
      def recipe_trigger_stop! : Nil
        return unless recipe_trigger_parent
        note = @body_note_id.try { |id| @notes.find(id) } || return
        refusing("stop") do
          say_status!("The recipe is busy; press stop again.") unless Burl::Recipe::Trigger.stop!(trigger_seen, note)
        end
        async_changed!
      end

      # The bar's stop.
      def recipe_stop_pressed! : Nil
        recipe_stop!
        recipe_trigger_stop!
      end

      # A person's "go on" on a held or stopped recipe: what waited runs next.
      def recipe_trigger_go_on! : Nil
        note = @body_note_id.try { |id| @notes.find(id) } || return
        refusing("go on") { Burl::Recipe::Trigger.go_on!(trigger_seen, note) }
        @trigger_looked = nil
        async_changed!
      end

      # The lines under a history row: what its run was started for.
      private def recipe_because_lines(row : Burl::Recipe::Schedule::HistoryRow) : Array(String)
        return recipe_group_lines(row) if row.count > 1
        row.because.try { |because| recipe_change_lines(row, because) } || [] of String
      end

      # Under a group: what started its newest runs, then how many runs more.
      private def recipe_group_lines(row : Burl::Recipe::Schedule::HistoryRow) : Array(String)
        lines = row.recent.reverse.flat_map { |because| recipe_change_lines(row, because) }
        more = row.count - row.recent.size
        lines << Burl::Recipe::Trigger::Words.more(more) if more > 0 && !row.recent.empty?
        lines
      end

      private def recipe_change_lines(row : Burl::Recipe::Schedule::HistoryRow,
                                      because : Burl::Recipe::Trigger::Seen::Because) : Array(String)
        own = row.device == Burl::DeviceId.current
        lines = because.changes.map do |change|
          title = @notes.resolve_stable_id(change.note).try { |id| @notes.find(id).try(&.title) }
          Burl::Recipe::Trigger::Words.change_line(title, change, own)
        end
        lines << Burl::Recipe::Trigger::Words.more(because.more) if because.more > 0
        lines
      end

      def recipe_history_lines : Array(String)
        recipe_history_rows.flat_map { |row| recipe_because_lines(row) }
      end

      # The editor is open until the window is back at the tree: a menu, a
      # search or a panel over it is not the person leaving the note.
      @editor_open = false

      private def recipe_editor_open? : Bool
        return @editor_open = true if editing_body?
        @editor_open = false if @mode == Mode::Tree
        @editor_open
      end

      private def trigger_held? : Bool
        read_only? || held_elsewhere? || damaged? || queue_waiting? || recipe_editor_open? || @body_autosaver.dirty? ||
          !@recipe_kept.working.empty? || !@recipe_kept.starting.nil? || !@due_pass.started.nil? || !@due_list.nil?
      end

      # True when a run started.
      private def run_triggered!(seen : Burl::Recipe::Trigger::Seen, now : Time) : Bool
        done = [] of Burl::Recipe::Schedule::Done
        refusing("run triggered recipes") do
          log = Burl::Recipe::Trigger::RunLog.new(@db.db, while_closed: false)
          @due_pass.off_window = lists_shown_first? && @db.path != ":memory:"
          acceptance = Burl::Recipe::Acceptance.new(@db.db, @notes)
          run = -> { Burl::Recipe::Trigger.run_due!(@notes, acceptance, log, seen, now, pass: @due_pass, one: true) }
          done = (queue = @write_queue) ? queue.refusing { run.call } : run.call
        rescue ex
          raise ex unless Burl::WriteQueue.lock?(ex)
          # The due-check finishes the run the pass holds once the lock frees.
          recipe_due_recheck!
        end
        say_triggered!(done)
        recipe_work_due! if @due_pass.suspended?
        !done.empty?
      end

      private def triggered_silent?(ran : Burl::Recipe::Schedule::Done) : Bool
        ran.scheduled_for.starts_with?(Burl::Recipe::Schedule::TRIGGERED) && ran.outcome != "failed" && ran.wrote.empty?
      end

      # A typed save can accept the recipe, so what is under its watched note
      # by then starts nothing either.
      private def recipe_saved_triggered!(id : Int64) : Nil
        return unless @body_format == Burl::Recipe::FORMAT
        refusing("accept the recipe") do
          @notes.find(id).try { |recipe| Burl::Recipe::Trigger.saved!(@notes, trigger_seen, recipe) }
        end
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
