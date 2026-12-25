require "./app"
require "./app_recipe_due"

module Burl
  module UI
    # Plan 430, slice 6 (ADR-0061): a recipe's `Schedule:` line, run while burl
    # is open. The due-check runs when the window opens and then once a
    # minute: it asks `Recipe::Schedule.run_due` what is due, runs it and
    # records each run in `recipe_runs`, and the RUN bar says where the
    # schedule stands. The closed-app route is `burl-backend recipes
    # run-due`, which is the same function.
    class App
      # The minute the due-check last ran for, as a stamp. Unset until it
      # has run, so the first frame runs it.
      @schedule_checked : String? = nil

      # The wall-clock now, as the fields `Schedule` takes a clock in,
      # pinned under the harness as every dated label is (`BURL_UI_TODAY`,
      # `BURL_UI_CLOCK`).
      # To the nanosecond: a triggered recipe waits milliseconds.
      def schedule_now : Time
        local = Time.local
        day = TODAY_OVERRIDE.try { |d| Time.parse(d, "%F", Time::Location::UTC) }
        clock = CLOCK_OVERRIDE.try { |c| Time.parse(c, "%H:%M", Time::Location::UTC) }
        Time.utc(day.try(&.year) || local.year, day.try(&.month) || local.month, day.try(&.day) || local.day,
          clock.try(&.hour) || local.hour, clock.try(&.minute) || local.minute,
          clock ? 0 : local.second, nanosecond: clock ? 0 : local.nanosecond)
      end

      # The due-check's work, kept between frames: a run the write lock
      # stopped part way is finished from here (plan 2623 slice 5b, R7).
      @due_pass = Burl::Recipe::Schedule::Pass.new
      # After a held lock, when to look again, on `#elapsed`'s clock.
      @due_retry_at = 0.0
      # A person pressed a line's run: the next list is theirs (frame due-2).
      @due_by_hand = false

      # From `#attach_queue!`: the pass is of the notebook being closed.
      private def reset_due_pass! : Nil
        @due_pass = Burl::Recipe::Schedule::Pass.new
        @due_retry_at = 0.0
        @due_by_hand = false
        forget_due_list!
      end

      # Once a frame: run what is due, at most once a minute. It waits for a
      # frame with nothing half done: not while the notebook cannot be
      # written, and not while a note is being typed in, so a run never
      # writes under an open editor. A frame that waits tries again next
      # frame.
      #
      # It waits too, and says nothing, while changes wait for the lock or
      # another process holds it (plan 2623 slice 5b, R7): nobody clicked
      # it, and what is due is found again. A lock taken after a run began
      # stops that run before its next step, and none of its steps goes to
      # the queue; the run finishes once the lock frees.
      private def run_due_recipes! : Nil
        return if read_only? || held_elsewhere? || damaged? || recipe_editor_open? || @body_autosaver.dirty?
        return if queue_waiting? || elapsed < @due_retry_at
        # A list being worked out, a person's or a due one, is waited for: its
        # writes are queued meanwhile, and a due run would be refused.
        return unless @recipe_kept.working.empty? && @recipe_kept.starting.nil?
        # A run the lock or a list stopped is finished first, whether or not a
        # read is out.
        return dispatch_guarded("run due recipes", -> { resume_due!; nil }) if @due_pass.started
        now = schedule_now
        @due_list.try { |list| return land_due!(list, now) }
        return if @jobs.busy?(DUE_JOB)
        stamp = Burl::Recipe::Schedule.stamp(now)
        return if stamp == @schedule_checked
        @schedule_checked = stamp
        # An error in the check is a failed action's (`#dispatch_guarded`):
        # said in the footer and on stderr, and the window goes on.
        dispatch_guarded("run due recipes", -> { ask_due!(now); nil })
      end

      # Finishes the run the pass holds, and no other: what else is due is
      # read again, so it lands one run a frame.
      private def resume_due! : Nil
        @due_pass.off_window = lists_shown_first? && @db.path != ":memory:"
        refusing("run due recipes") do
          run = -> { record_given_up! }
          (queue = @write_queue) ? queue.refusing { run.call } : run.call
          next recipe_work_due! if @due_pass.suspended?
          recipe_due_recheck!
          # A line's run is told after its line is ticked, by the next list; a
          # triggered run has no line, and what it wrote is taken as seen now.
          next unless @due_pass.done.all?(&.scheduled_for.starts_with?(Burl::Recipe::Schedule::TRIGGERED))
          say_due!(@due_pass.take_done!.reject(&.held), false)
        rescue ex
          unless Burl::WriteQueue.lock?(ex)
            @due_pass.started = nil
            raise ex
          end
          due_after_lock!
        end
      end

      # The due-check at once, for a todo.txt line a person pressed run on
      # (app_todo_waits.cr).
      private def run_pressed_due! : Nil
        @due_by_hand = true
        forget_due_list!
        @schedule_checked = nil
        async_changed!
      end

      # `by_hand` after a press: the footer leaves out the time (frame
      # due-2), and the pane is read again even when nothing ran, since the
      # line may be ticked for a run made before.
      private def check_due!(now : Time, by_hand : Bool = false) : Nil
        @due_pass.off_window = lists_shown_first? && @db.path != ":memory:"
        refusing("run due recipes") do
          done = run_due_unqueued(now).try(&.reject(&.held)) || next
          say_due!(done, by_hand)
        end
        recipe_work_due! if @due_pass.suspended?
      end

      private def say_due!(done : Array(Burl::Recipe::Schedule::Done), by_hand : Bool) : Nil
        settle_triggered!(done)
        # A triggered run finished here says nothing when it wrote nothing.
        done = done.reject { |ran| triggered_silent?(ran) }
        return if done.empty? && !by_hand
        reload_from_disk!
        return if done.empty?
        message = recipe_timer_ran_message(done) || Burl::RecipeTimer::Notice.due_check_text(done, timed: !by_hand)
        done.any?(&.outcome.==("failed")) ? say_refusal!(message) : say_status!(message)
      end

      # The lock is held: this minute is looked at again on the probe's cadence.
      private def due_after_lock! : Nil
        recipe_due_recheck!
        @due_retry_at = elapsed + HELD_PROBE_SECONDS
      end

      private def take_due_by_hand! : Bool
        by_hand, @due_by_hand = @due_by_hand, false
        by_hand
      end

      # A due run that ended is recorded by looking again, this frame's next.
      private def recipe_due_recheck! : Nil
        @schedule_checked = nil
      end

      private def record_given_up! : Nil
        log = Burl::Recipe::Schedule::TableRunLog.new(@db.db)
        @due_pass.resume!(@notes, Burl::Recipe::Acceptance.new(@db.db, @notes), log)
      end

      # What ran, or nil when the lock is held: then this minute is looked at
      # again on the probe's cadence.
      private def run_due_unqueued(now : Time) : Array(Burl::Recipe::Schedule::Done)?
        acceptance = Burl::Recipe::Acceptance.new(@db.db, @notes)
        log = Burl::Recipe::Schedule::TableRunLog.new(@db.db)
        run = -> { Burl::Recipe::TodoSchedule.run_all!(@notes, acceptance, log, now, pass: @due_pass) }
        (queue = @write_queue) ? queue.refusing { run.call } : run.call
      rescue ex
        raise ex unless Burl::WriteQueue.lock?(ex)
        due_after_lock!
        nil
      end

      # The run log as a person is shown it: a run this window keeps waiting
      # with nothing written has not run yet, so its claim, which would read
      # as failed, is left out.
      private def shown_run_log : Burl::Recipe::Schedule::TableRunLog
        log = Burl::Recipe::Schedule::TableRunLog.new(@db.db)
        log.waiting = @due_pass.started.try(&.waiting_key)
        log
      end

      # What the RUN bar says for the open recipe's schedule, or nil when it
      # has no `Schedule:` line (the bar then says only that it is accepted).
      def recipe_schedule_status : String?
        id = @body_note_id || return nil
        note = @notes.find(id) || return nil
        rule = BurlRecipe::Schedule.rule_of(BurlRecipe::Parser.note(@body_editor.text)) || return nil
        # Plan 1509 IDLECPU: an occurrence falls due on its minute, so the
        # line can change with nothing else moving.
        redraw_next_wall_minute
        acceptance = Burl::Recipe::Acceptance.new(@db.db, @notes)
        Burl::Recipe::Schedule.status(rule, shown_run_log, note.stable_id,
          Burl::DeviceId.current, schedule_now, acceptance.accepted_at(id))
      end

      # --- the history panel (frame sched-5-history) ---------------------

      # What the panel drew, for the manifest: the `Schedule:` line, the
      # caption, one `occurrence | outcome | whose | note` line per record,
      # then the sentences under them.
      @drawn_run_schedule = [] of String

      # Opens the schedule's history over the recipe, or closes it. The bar's
      # status is what a person clicks; this is the action behind it.
      def recipe_schedule! : Nil
        @body_note_id || return
        return unless recipe_run_bar?
        return say_status!("This recipe has no schedule.") unless recipe_auto_status
        state = recipe_state!
        return say_status!("A run is paused: continue or stop it first.") if recipe_paused?(state)
        state.panel = state.panel.schedule? ? RecipePanel::None : RecipePanel::Schedule
      end

      # A click on the bar's status words opens the history. True when that
      # was the click.
      def recipe_schedule_status_clicked!(px : Int32, py : Int32, top : Int32) : Bool
        _, _, right = recipe_run_bar_parts
        return false if right.empty? || right != recipe_auto_status
        return false unless py >= top && py < top + RUN_BAR_H
        left = @body_pane_x + @body_pane_width - RUN_PAD - measure_text(right, MENU_FONT_SIZE)
        return false unless px >= left
        recipe_schedule!
        true
      end

      # The records of the open recipe, newest occurrence first.
      def recipe_history_rows : Array(Burl::Recipe::Schedule::HistoryRow)
        id = @body_note_id || return [] of Burl::Recipe::Schedule::HistoryRow
        note = @notes.find(id) || return [] of Burl::Recipe::Schedule::HistoryRow
        open = Burl::Recipe::Trigger.open_records(trigger_seen, note.stable_id, Burl::DeviceId.current)
        Burl::Recipe::Schedule.history(shown_run_log, note.stable_id, Burl::DeviceId.current, open)
      end

      # The line that makes the open recipe run by itself: its `Schedule:`
      # line, else its `Trigger:` line.
      def recipe_history_heading : String
        lines = @body_editor.text.split('\n')
        lines.compact_map { |l| Burl::Recipe::Schedule.line_text?(l) }.first? ||
          lines.map(&.strip).find(&.starts_with?(BurlRecipe::Trigger::WORD)) || ""
      end

      private def draw_recipe_history(top : Int32) : Nil
        x = @body_pane_x + RUN_PAD
        rows = recipe_history_rows
        schedule = recipe_history_heading
        caption = "Runs on this notebook, newest first. Times are each machine's own; nothing is ordered by them."
        drawn = [schedule, caption] of String
        y = top
        draw_text(schedule, x, y, MENU_FONT_SIZE, Chrome.ink, Fonts::Face::Bold)
        y += RUN_DOC_ROW
        recipe_run_wrap(caption, @body_pane_width - 2 * RUN_PAD).each do |piece|
          draw_text(piece, x, y, MENU_FONT_SIZE, link_picker_detail_color)
          y += RUN_DOC_ROW
        end
        y += RUN_DOC_ROW // 2
        cells = rows.map { |r| [r.occurrence, r.outcome, r.who, r.note] }
        widths = (0..3).map { |c| (cells.max_of? { |row| measure_text(row[c], MENU_FONT_SIZE) } || 0) + 28 }
        cells.each_with_index do |row, i|
          break if y > content_h - 3 * RUN_DOC_ROW
          cx = x
          ink = rows[i].failed ? LINT_INK : (rows[i].outcome == "skipped" ? link_picker_detail_color : Chrome.ink)
          row.each_with_index do |text, c|
            draw_text(text, cx, y, MENU_FONT_SIZE, c == 1 ? ink : Chrome.ink)
            cx += widths[c]
          end
          drawn << row.join(" | ")
          y += RUN_DOC_ROW
          recipe_because_lines(rows[i]).each do |line|
            draw_text(line, x + 20, y, MENU_FONT_SIZE, link_picker_detail_color)
            drawn << line
            y += RUN_DOC_ROW
          end
        end
        notes = Burl::Recipe::Schedule.history_notes(rows, held: recipe_trigger_waits_for_person?)
        drawn.concat(notes)
        draw_recipe_lines(notes.map { |t| {0, t, :hint} }, x, y + RUN_DOC_ROW // 2)
        @drawn_run_schedule = drawn
      end
    end
  end
end
