require "./app"
require "./app_recipe_run_start"

module Burl
  module UI
    # A list that only changes lines is worked out off the window (note 2897
    # unit 4): a share of each frame, on a read-only handle, while the window
    # draws and takes input. What it made lands on the window when it ends.
    @[Part("window")]
    class App
      class RecipeWork
        getter note : Int64
        getter state : RecipeRunState
        # The list call, for the panel's row that reads `running`.
        getter record : Burl::Recipe::Run::Record
        getter total : Int32
        getter working : Burl::Recipe::Working
        getter reader : Burl::Database?
        getter? goes_on : Bool
        # A script's hook (`recipe-run-part`): it gets no more turns.
        property? held = false
        # When it last had a turn.
        property turned_at = Time.instant
        # A long list's line, said before its write holds the window.
        property pause_line : String? = nil
        # Worked out, waiting for that line to be drawn and shown.
        # A run that fell due, which `@due_pass` holds and no panel shows.
        property? due = false
        property? writing = false
        # A run's one write across frames (note 3044), and whether it holds
        # the queue, which a list does from its start.
        property? whole = false
        property? holding = true
        property? drawn = false
        property? shown = false
        # The panel's two columns as they read at the start, drawn until the
        # list ends: nothing of it is written till then.
        property steps = [] of {String, Symbol}
        property detail = [] of {String, Symbol}

        def initialize(@note, @state, @record, @total, @working, @reader, @goes_on)
        end
      end

      # The frame loop's nap: next to none while a list is being worked out,
      # as a minimized window would otherwise give it one turn in each long
      # nap (`MinimizedFloor::NAP`).
      def recipe_nap(nap : Time::Span) : Time::Span
        @recipe_kept.working.empty? && !due_landing? ? nap : 1.millisecond
      end

      # Where the footer's line was drawn, and what it said once a list ended.
      @recipe_line : Tuple(Int32, Int32, Int32, Int32)? = nil
      @recipe_ran : {String, Int64}? = nil

      def footer_file_drawn(rect : RaylibCompose::Rect) : Nil
        @recipe_line = rect.to_tuple
      end

      # The recipe the footer's line is about, when it is about one: a press
      # on the line opens it (REVIEW 2917 Q3, frame rq-01).
      private def footer_recipe_id : Int64?
        line = footer_file_details
        if line == recipe_running_text
          return @recipe_kept.working.each_key.first? || @recipe_kept.starting.try(&.note)
        end
        ran = @recipe_ran || return
        ran[1] if line == ran[0]
      end

      private def in_footer_recipe?(px : Int32, py : Int32) : Bool
        x, y, w, h = @recipe_line || return false
        return false unless px >= x && px < x + w && py >= y && py < y + h
        !footer_recipe_id.nil?
      end

      private def open_footer_recipe! : Nil
        id = footer_recipe_id || return
        navigate_to!(id)
        sync_body_to_selection!
        recipe_run_state.try(&.panel=(RecipePanel::Steps))
      end

      # Says once that a list's recipe ran to its end.
      private def recipe_say_ran!(work : RecipeWork, run : Burl::Recipe::Run) : Nil
        return unless run.status.done?
        note = @notes.find(work.note) || return
        line = "Ran #{note.title}"
        @recipe_ran = {line, note.id}
        say_status!(line)
      end

      # A frame's share for the lists being worked out: nearly all of it
      # while nobody is doing anything, and a little while somebody is.
      RECIPE_IDLE_SHARE  = 12.milliseconds
      RECIPE_INPUT_SHARE = 3.milliseconds
      # How long after input the share stays little, in seconds.
      RECIPE_INPUT_GRACE = 0.5

      # Starts `run`'s next step off the window. False when it runs on the
      # window: a step that changes more than lines, or a notebook with no
      # file for a second handle.
      private def recipe_work_off_window!(state : RecipeRunState, run : Burl::Recipe::Run, goes_on : Bool) : Bool
        id = recipe_subject_id || return false
        return false if @db.path == ":memory:"
        # The text the run was planned from: `#recipe_ongoing_run` has just
        # held it to the run's hash.
        body = recipe_subject_text
        record = run.frames.last.next_record || return false
        return false unless run.off_window?(id, body)
        total = run.list_size
        reader = Burl::Database.open_reader(@db.path, read_only: true)
        @write_queue.try(&.hold!)
        working = Burl::Recipe::Working.new(run, Burl::Notes.new(reader.db), id, body)
        work = RecipeWork.new(id, state, record, total, working, reader, goes_on)
        @recipe_kept.working[id] = work
        # Read before the first turn, while the run stands before its list.
        steps, detail = recipe_step_lines(run), recipe_detail_lines(state, run)
        work.steps, work.detail = steps, detail
        async_changed!
        true
      end

      # The list `run` is working out off the window, once its panel was read.
      private def recipe_work_of(run : Burl::Recipe::Run) : RecipeWork?
        @recipe_kept.working.each_value.find { |work| work.state.run.same?(run) && !work.steps.empty? }
      end

      # The row that read `running` counts the items instead.
      private def recipe_counted_steps(work : RecipeWork) : Array({String, Symbol})
        return work.steps if work.total == 0
        count = "#{work.working.done.clamp(0, work.total)} of #{work.total}"
        work.steps.map { |text, ink| {text.sub(/  running\z/, ", #{count}"), ink} }
      end

      private def recipe_working? : Bool
        recipe_subject_id.try { |id| @recipe_kept.working.has_key?(id) } || false
      end

      # A leave held while the footer says a due run is being finished.
      private class Finishing
        getter line : String
        getter go : Proc(Nil)
        getter? quit : Bool
        property? drawn = false
        property? shown = false

        def initialize(@line, @quit, @go)
        end
      end

      @recipe_finishing : Finishing? = nil
      # Set while the held leave is carried out, so it is not held again.
      @recipe_finish_said = false

      # What one item of a list is expected to take, and the finish worth a
      # line. Measured at 7d910c2b, 2026-12-24, on a desk with another build
      # beside it, so these are rough until re-timed alone (closing over a
      # due run less closing with nothing running, three each; note 2897):
      # 0.22 ms an item at 2,000 and 0.66 at 10,000, so not one figure. 0.35
      # says the line from about 1,430 items, a finish of some 0.3 s; 500 ms of
      # finishing comes near 2,200. It errs toward saying it (burl-coordinator,
      # 2026-12-24).
      FINISH_AN_ITEM = 0.35.milliseconds
      FINISH_SAID    = 500.milliseconds

      # True when the leave waits for a frame that says what is finished
      # first. `go` is carried out once that frame has been shown.
      private def hold_to_finish?(verb : String, &go : -> Nil) : Bool
        return true if @recipe_finishing
        return false if @recipe_finish_said
        line = recipe_finish_line(verb) || return false
        @recipe_finishing = Finishing.new(line, verb == "Quit", go)
        async_changed!
        true
      end

      private def recipe_finish_line(verb : String) : String?
        work = @recipe_kept.working.each_value.find(&.due?) || return nil
        return nil unless @due_pass.wrote_file?(Burl::Recipe::Schedule::TableRunLog.new(@db.db))
        state_run = @due_pass.started.try(&.run) || return nil
        _, count = recipe_list_count(state_run, work.record) || return nil
        return nil if FINISH_AN_ITEM * (count - work.working.done) <= FINISH_SAID
        title = @notes.find(work.note).try(&.title) || return nil
        "Finishing \"#{title}\", then #{verb == "Quit" ? "burl closes" : "the notebook opens"}"
      end

      # Once a frame: a held leave whose line has been shown goes on.
      private def recipe_finish_shown! : Nil
        finishing = @recipe_finishing || return
        return unless finishing.shown?
        # The test hook's held list holds the line on screen with it.
        return if @recipe_kept.working.each_value.any?(&.held?)
        @recipe_finishing = nil
        @recipe_finish_said = true
        dispatch_guarded("leave", -> { finishing.go.call })
        # Another notebook can be refused, and the run goes on: said again.
        @recipe_finish_said = false unless finishing.quit?
      end

      # The bar of a recipe whose due run works, or nil.
      private def recipe_due_bar : {String, Array({String, String}), String}?
        work = recipe_subject_id.try { |id| @recipe_kept.working[id]? }
        return unless work && work.due?
        {"run", [{"stop", "recipe-stop"}], "running  .  #{work.state.started}"}
      end

      private def recipe_due_working? : Bool
        recipe_subject_id.try { |id| @recipe_kept.working[id]?.try(&.due?) } || false
      end

      # Once a frame: each list gets its share, and one that ended lands.
      private def recipe_turn_frame! : Nil
        return if @recipe_kept.working.empty?
        busy = @animation_gate.input_within?(@elapsed, RECIPE_INPUT_GRACE)
        input = @recipe_kept.working.each_value.any?(&.whole?) ? WHOLE_INPUT_SHARE : RECIPE_INPUT_SHARE
        recipe_turn!((busy ? input : RECIPE_IDLE_SHARE) / @recipe_kept.working.size)
      end

      private def recipe_turn!(share : Time::Span) : Nil
        @recipe_kept.working.values.each do |work|
          next if work.held?
          if work.writing?
            recipe_work_ended!(work) if work.shown?
          elsif work.working.turn(recipe_share(work, share))
            recipe_work_over!(work)
          end
        end
        # The count moved, and the next frame has a share to give.
        async_changed!
      end

      # How many writes a list holds before they are worth a line.
      LONG_WRITE = 1000

      # What the footer says before the list of `record` is written; nil for a
      # short one, whose write nobody sees. It gives no number: what is held is
      # lines and steps, which are not the items the list was given.
      private def recipe_pause_line(record : Burl::Recipe::Run::Record) : String?
        return nil if record.leaves.count(&.outcome.written?) < LONG_WRITE
        word = recipe_unrolled(record).try { |node| recipe_list_word(node) } || "item"
        "Writing the #{word}s. The window pauses until they are written."
      end

      # A list worked out: it lands now, or once its line has been shown. One
      # that failed or was stopped writes nothing, so has none.
      private def recipe_work_over!(work : RecipeWork) : Nil
        if work.working.error.nil? && work.working.held && (work.pause_line = recipe_pause_line(work.record))
          work.writing = true
        else
          recipe_work_ended!(work)
        end
      end

      private def recipe_writing_text : String?
        @recipe_kept.working.each_value.find(&.writing?).try(&.pause_line)
      end

      # Whether a due run's lists, and its one write, can leave the window's
      # frame. The write needs the queue, which keeps the window's own writes
      # from waiting on it.
      private def due_off_window! : Nil
        @due_pass.off_window = lists_shown_first? && @db.path != ":memory:"
        @due_pass.off_whole = @due_pass.off_window? && !@write_queue.nil?
      end

      # A whole run's one write is bigger than a list's share: input slows
      # it, and the other programs wait while it holds the notebook.
      WHOLE_INPUT_SHARE = 8.milliseconds

      # The one write of the run `@due_pass` stands before, on a handle of its
      # own: the window reads the notebook as it was until the commit.
      private def recipe_work_whole! : Nil
        started = @due_pass.started || return
        before = started.run
        record = before.frames.last.next_record || return
        own = Burl::Notes.new(@db.db)
        log = Burl::Recipe::Schedule::TableRunLog.new(@db.db)
        run = started.replan!(own, log)
        unless run
          @due_pass.whole_over!
          return recipe_due_recheck!
        end
        work = nil.as(RecipeWork?)
        working = Burl::Recipe::Working.new(run) do |turns|
          began = -> { work.try { |w| recipe_hold!(w) }; nil }
          # Another program's write refuses at once: waiting would freeze the
          # window, and the run is looked at again.
          Burl::WriteTransaction.with_busy_timeout(0) do
            started.work_whole!(own, -> { turns.pause! }, began)
          end
          nil
        end
        work = made = RecipeWork.new(started.note_id, RecipeRunState.new, record, 0, working, nil, false)
        made.due = true
        made.whole = true
        made.holding = false
        state = made.state
        state.run = before
        state.started = "#{before.today.to_s("%Y-%m-%d")} #{recipe_run_clock}"
        state.recorded = true
        @recipe_kept.working[started.note_id] = made
        async_changed!
      end

      # A turn this long after the last one says frames come slowly, as to a
      # covered window or a dark display.
      WHOLE_LATE = 500.milliseconds

      # A run holding the write gets all the time it may hold it once its
      # turns come late, and so ends in this one.
      private def recipe_share(work : RecipeWork, share : Time::Span) : Time::Span
        return share unless work.whole?
        now = Time.instant
        late = now - work.turned_at > WHOLE_LATE
        work.turned_at = now
        late ? Burl::Recipe::Schedule::Started.held_most : share
      end

      # A frame's swap can wait for a window nobody sees, with the write
      # held: while a run holds it and burl is not in front, nothing is drawn.
      def whole_run_unwatched?(focused : Bool) : Bool
        !focused && whole_writing?
      end

      # Whether a run's one write holds the notebook now.
      private def whole_writing? : Bool
        @recipe_kept.working.each_value.any? { |work| work.whole? && work.holding? }
      end

      # Ends a whole run before the notebook is saved and left: it writes
      # nothing and is due again.
      private def recipe_leave_whole! : Nil
        @recipe_kept.working.values.each { |work| recipe_leave_due!(work) if work.whole? }
      end

      private def recipe_hold!(work : RecipeWork) : Nil
        return if work.holding?
        @write_queue.try(&.hold!)
        work.holding = true
      end

      private def recipe_release!(work : RecipeWork) : Nil
        return unless work.holding?
        @write_queue.try(&.release!)
        work.holding = false
      end

      # A whole run's write ended: it committed, was taken back, or never
      # began because another program held the notebook. The next due-check
      # records it, or tries it again.
      private def recipe_whole_ended!(work : RecipeWork) : Nil
        error = work.working.error
        began = work.holding?
        @recipe_kept.working.delete(work.note)
        recipe_release!(work)
        flush_body! if @body_autosaver.dirty?
        recipe_land_waiting!
        if error && !began && Burl::WriteQueue.lock?(error)
          @due_pass.whole_over!
          return due_after_lock!
        end
        @due_pass.give_up!(error.message || error.class.name) if error && !began
        @due_pass.whole_over!
        recipe_due_recheck!
      end

      # The list of the run `@due_pass` stands before, off the window.
      private def recipe_work_due! : Nil
        return recipe_work_whole! if @due_pass.whole?
        started = @due_pass.started || return
        run = started.run
        record = run.frames.last.next_record || return
        total = run.list_size
        reader = Burl::Database.open_reader(@db.path, read_only: true)
        @write_queue.try(&.hold!)
        working = Burl::Recipe::Working.new(run, Burl::Notes.new(reader.db), started.note_id, started.body)
        work = RecipeWork.new(started.note_id, RecipeRunState.new, record, total, working, reader, false)
        work.due = true
        state = work.state
        state.run = run
        state.started = "#{run.today.to_s("%Y-%m-%d")} #{recipe_run_clock}"
        state.recorded = true
        @recipe_kept.working[started.note_id] = work
        async_changed!
      end

      # Lands a due run's list, or ends the run with why it could not; the
      # next due-check records it either way. A lock another process holds
      # leaves it worked out, and the next turn tries again.
      private def recipe_due_ended!(work : RecipeWork) : Nil
        return recipe_whole_ended!(work) if work.whole?
        log = Burl::Recipe::Schedule::TableRunLog.new(@db.db)
        held = work.working.held
        # Let go of this list before it lands, as a run by hand's is: the hold
        # would refuse its own write.
        @recipe_kept.working.delete(work.note)
        @write_queue.try(&.release!)
        begin
          if held && work.working.error.nil?
            flush_body! if @body_autosaver.dirty?
            recipe_land_waiting!
            @due_pass.land!(@notes, log, held)
          else
            @due_pass.give_up!(work.working.error.try(&.message) || "stopped part way")
          end
        rescue ex
          if Burl::WriteQueue.lock?(ex)
            @write_queue.try(&.hold!)
            return @recipe_kept.working[work.note] = work
          end
          @due_pass.give_up!(ex.message || ex.class.name)
        end
        work.reader.try(&.close)
        recipe_due_recheck!
      end

      private def recipe_work_ended!(work : RecipeWork) : Nil
        return recipe_due_ended!(work) if work.due?
        recipe_work_drop!(work)
        state = work.state
        run = state.run || return
        landed = refusing("run the recipe") do
          work.working.error.try { |error| raise error }
          flush_body! if @body_autosaver.dirty?
          recipe_land_waiting!
          work.working.held.try(&.land(@notes))
        end
        # The run's records say what was worked out, which is not in the file.
        unless landed
          state.run = nil
          return
        end
        as_recipe(work.note) { recipe_go_on!(state, run, work.goes_on?) }
        recipe_say_ran!(work, run)
      end

      # What follows a list that landed.
      private def recipe_go_on!(state : RecipeRunState, run : Burl::Recipe::Run, goes_on : Bool) : Nil
        recipe_after_steps!(state)
        return if !goes_on || run.finished?
        refusing("run the recipe") do
          recipe_ongoing_run(state) || return
          recipe_run_steps!(state, run, goes_on: true)
        end
      rescue RecipeRunHalt
      end

      # "recipe-run-part:N[:text]": runs the recipe into its first list,
      # stops after `items` of it, and with `typed` appends that to Inbox, so
      # a scenario can draw a run part way through and an edit that waits.
      def recipe_run_part!(items : Int32, typed : String?) : Nil
        self.lists_shown_first = true
        recipe_run!
        recipe_frame_drawn!
        recipe_frame_shown!(false)
        recipe_start_shown_list!
        work = @recipe_kept.working.each_value.first? || raise "recipe-run-part: no list left the window"
        items.times { work.working.turn(Time::Span.zero) }
        work.held = true
        return unless typed
        inbox = @notes.all.find { |note| note.title == "Inbox" } || raise "recipe-run-part: no Inbox"
        begin
          @notes.append_body(inbox.id, typed)
          raise "recipe-run-part: the edit did not wait"
        rescue ex : Burl::Queued
          note_queued!(ex)
        end
      ensure
        self.lists_shown_first = false
      end

      # A due run started as the minute's check starts it, its list off the
      # window and stopped `items` done, so a script can leave it. A test hook.
      def recipe_due_part!(items : Int32) : Nil
        self.lists_shown_first = true
        # A morning after any acceptance: a harness pins today before the
        # day it accepts on, and nothing is due before that.
        check_due!(Time.utc(2099, 1, 5, 7, 1), by_hand: true)
        work = @recipe_kept.working.each_value.find(&.due?) || raise "recipe-due-part: no due run left the window"
        # The bar reads the harness's day, not the morning above.
        TODAY_OVERRIDE.try { |day| work.state.started = "#{day} #{recipe_run_clock}" }
        items.times { work.working.turn(Time::Span.zero) }
        work.held = true
      ensure
        self.lists_shown_first = false
      end

      # Says `what` cannot be done until the recipe working a list out has
      # ended. False while none is.
      private def say_recipe_blocks!(what : String) : Bool
        work = @recipe_kept.working.each_value.first? || return false
        note = @notes.find(work.note) || return false
        say_refusal!(Footer.when_recipe_ended(what, note.title))
        true
      end

      # Ends `work`'s hold on the window: its handle and its queue hold.
      private def recipe_work_drop!(work : RecipeWork) : Nil
        @recipe_kept.working.delete(work.note)
        work.reader.try(&.close)
        recipe_release!(work)
      end

      # What waits lands before a list does, so the recipe gives way to it.
      # The other lists' holds are let go for that long.
      private def recipe_land_waiting! : Nil
        queue = @write_queue || return
        others = @recipe_kept.working.each_value.count(&.holding?)
        others.times { queue.release! }
        100.times do
          break unless queue.waiting?
          drain_queue_now!
        end
      ensure
        others.try(&.times { queue.try(&.hold!) })
      end

      # Stops the open recipe's list: it writes nothing.
      private def recipe_work_stop! : Nil
        work = recipe_subject_id.try { |id| @recipe_kept.working[id]? } || return
        work.working.stop!
        recipe_work_drop!(work)
        return unless work.due?
        @due_pass.stop!(Burl::Recipe::Schedule::TableRunLog.new(@db.db))
        recipe_show_stopped!(work)
        recipe_due_recheck!
      end

      # A due run a person stopped is shown as a run by hand they stopped
      # is, unless a paused run by hand of this recipe holds the panel.
      private def recipe_show_stopped!(work : RecipeWork) : Nil
        return if @recipe_kept.runs[work.note]?.try(&.run).try(&.status.paused?)
        work.state.panel = RecipePanel::Steps
        @recipe_kept.runs[work.note] = work.state
      end

      # Closing, or another notebook: every list of a run by hand ends and
      # writes nothing. A due run nobody saw start is not left half done: one
      # that has written is finished first, and one that has not is given back.
      private def recipe_abandon_work! : Nil
        @recipe_finish_said = false
        @recipe_kept.working.values.each do |work|
          next recipe_leave_due!(work) if work.due?
          work.working.stop!
          recipe_work_drop!(work)
        end
      end

      # Gives back the due run, which wrote nothing. A triggered one is told,
      # as its change already counts as seen.
      private def release_due!(log : Burl::Recipe::Schedule::TableRunLog) : Nil
        key = @due_pass.started.try(&.waiting_key)
        # Told first: a refused release must not lose the change.
        if key && key[1].starts_with?(Burl::Recipe::Schedule::TRIGGERED)
          Burl::Recipe::Trigger.again!(trigger_seen, key[0])
        end
        @due_pass.release!(log)
      end

      private def recipe_leave_due!(work : RecipeWork) : Nil
        log = Burl::Recipe::Schedule::TableRunLog.new(@db.db)
        unless @due_pass.wrote_file?(log)
          work.working.stop!
          recipe_work_drop!(work)
          # An edit made meanwhile would refuse the claim's own write.
          recipe_land_waiting!
          return dispatch_guarded("run due recipes", -> { release_due!(log); nil })
        end
        until work.working.turn(1.second)
        end
        recipe_due_ended!(work)
        # Still there when another process holds the notebook.
        if @recipe_kept.working.has_key?(work.note)
          @due_pass.give_up!("another process held the notebook")
          recipe_work_drop!(work)
        end
        @due_pass.off_window = false
        @due_pass.off_whole = false
        dispatch_guarded("run due recipes", -> { record_given_up!; nil })
      end
    end
  end
end
