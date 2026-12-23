require "./app"
require "./app_recipe_run_start"

module Burl
  module UI
    # A list that only changes lines is worked out off the window (note 2897
    # unit 4): a share of each frame, on a read-only handle, while the window
    # draws and takes input. What it made lands on the window when it ends.
    class App
      class RecipeWork
        getter note : Int64
        getter state : RecipeRunState
        # The list call, for the panel's row that reads `running`.
        getter record : Burl::Recipe::Run::Record
        getter total : Int32
        getter working : Burl::Recipe::Working
        getter reader : Burl::Database
        getter? goes_on : Bool
        # A script's hook (`recipe-run-part`): it gets no more turns.
        property? held = false
        # The panel's two columns as they read at the start, drawn until the
        # list ends: nothing of it is written till then.
        property steps = [] of {String, Symbol}
        property detail = [] of {String, Symbol}

        def initialize(@note, @state, @record, @total, @working, @reader, @goes_on)
        end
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

      # Once a frame: each list gets its share, and one that ended lands.
      private def recipe_turn_frame! : Nil
        return if @recipe_kept.working.empty?
        busy = @animation_gate.input_within?(@elapsed, RECIPE_INPUT_GRACE)
        recipe_turn!((busy ? RECIPE_INPUT_SHARE : RECIPE_IDLE_SHARE) / @recipe_kept.working.size)
      end

      private def recipe_turn!(share : Time::Span) : Nil
        @recipe_kept.working.values.each do |work|
          recipe_work_ended!(work) if !work.held? && work.working.turn(share)
        end
        # The count moved, and the next frame has a share to give.
        async_changed!
      end

      private def recipe_work_ended!(work : RecipeWork) : Nil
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

      # Ends `work`'s hold on the window: its handle and its queue hold.
      private def recipe_work_drop!(work : RecipeWork) : Nil
        @recipe_kept.working.delete(work.note)
        work.reader.close
        @write_queue.try(&.release!)
      end

      # What waits lands before a list does, so the recipe gives way to it.
      # The other lists' holds are let go for that long.
      private def recipe_land_waiting! : Nil
        queue = @write_queue || return
        others = @recipe_kept.working.size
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
      end

      # Closing, or another notebook: every list ends and writes nothing.
      private def recipe_abandon_work! : Nil
        @recipe_kept.working.values.each do |work|
          work.working.stop!
          recipe_work_drop!(work)
        end
      end
    end
  end
end
