require "./app"
require "./app_recipe_run"

module Burl
  module UI
    # A list call holds the window until it ends, seconds for a long list. So
    # the window first says that the recipe is running, and the list starts
    # once that frame has been on screen (note 2897, unit 4; burl-coordinator,
    # 2026-12-22). Stop is not offered then, since it could not work.
    #
    # The frame loop's order holds it: a click asks for the list, the frame is
    # drawn and swapped, `#recipe_frame_shown!` says so, and the next
    # `#update_guarded` starts the list before it takes any input.
    @[Part("window")]
    class App
      # A list call that waits for its frame: the recipe's note, and whether
      # the run goes on after it. `shown` once the frame was on screen.
      class RecipeListStart
        getter note : Int64
        getter? goes_on : Bool
        property? drawn = false
        property? shown = false
        # A script's hook (`recipe-run-shown`): the list never starts.
        property? held = false

        def initialize(@note, @goes_on)
        end
      end

      # Off in a scripted run and in a spec that does not ask, where the next
      # step reads what the run wrote, with no frame between.
      property? lists_shown_first = false

      # Runs `run`'s steps to its end, or only to the next list call when that
      # has to be shown first. `goes_on` false is step through: one step.
      private def recipe_run_steps!(state : RecipeRunState, run : Burl::Recipe::Run, goes_on : Bool) : Nil
        # A run the queue started ends before what waits behind it lands.
        unless lists_shown_first? && @recipe_queued.nil?
          return recipe_steps!(state, run) { goes_on ? run.run! : run.step! }
        end
        # Only the gate's plan is left short, and only here: step through shows
        # each list's items before it runs one.
        run.plans_lists_late = goes_on
        waits = false
        recipe_steps!(state, run) do
          next unless run.gate!
          until run.finished? || (waits = recipe_list_next?(run))
            break unless run.step! && goes_on
          end
        end
        return unless waits
        @recipe_kept.starting = RecipeListStart.new(recipe_subject_id.not_nil!, goes_on)
        async_changed!
      end

      private def recipe_list_next?(run : Burl::Recipe::Run) : Bool
        run.frames.last.next_record.try { |record| recipe_list_plan?([record.step]) } || false
      end

      # Whether `state`'s run waits for its frame, or is in its list.
      private def recipe_starting?(state : RecipeRunState) : Bool
        return true if @recipe_kept.working.each_value.any?(&.state.same?(state))
        @recipe_kept.starting.try { |start| @recipe_kept.runs[start.note]?.same?(state) } || false
      end

      # Whether NEXT may say what step and step into do. Not while a list
      # call starts: neither button is there.
      private def recipe_offers_step? : Bool
        recipe_run_state.try { |state| !recipe_starting?(state) } != false
      end

      # The heading over what the call does: NOW while its list starts.
      private def recipe_next_heading : {String, Symbol}
        {recipe_offers_step? ? "NEXT" : "NOW", :hint}
      end

      # Whether `record` is the list call that starts, or its call.
      private def recipe_starting_at?(record : Burl::Recipe::Run::Record) : Bool
        state = recipe_run_state || return false
        if work = recipe_subject_id.try { |id| @recipe_kept.working[id]? }
          return work.record.same?(record)
        end
        recipe_starting?(state) && state.run.try(&.frames.last.next_record).try(&.same?(record)) || false
      end

      # The end of a draw, before the window is swapped.
      private def recipe_frame_drawn! : Nil
        @recipe_finishing.try(&.drawn=(true))
        @recipe_kept.starting.try(&.drawn=(true))
        @recipe_kept.working.each_value { |work| work.drawn = true if work.writing? }
      end

      # After the swap. A minimized window draws nothing, so nobody waits for
      # its frame.
      private def recipe_frame_shown!(minimized : Bool) : Nil
        @recipe_finishing.try { |finishing| finishing.shown = true if finishing.drawn? || minimized }
        @recipe_kept.working.each_value do |work|
          work.shown = true if work.writing? && (work.drawn? || minimized)
        end
        start = @recipe_kept.starting || return
        start.shown = true if start.drawn? || minimized
      end

      # Starts the list call whose frame has been shown. A run that may no
      # longer go on stays paused before it, and the footer says why.
      private def recipe_start_shown_list! : Nil
        recipe_finish_shown!
        start = @recipe_kept.starting || return
        return if start.held? || !start.shown?
        @recipe_kept.starting = nil
        state = @recipe_kept.runs[start.note]?
        return if state.nil?
        as_recipe(start.note) { recipe_start_list!(state, start.goes_on?) }
      end

      private def recipe_start_list!(state : RecipeRunState, goes_on : Bool) : Nil
        refusing("run the recipe") do
          run = recipe_ongoing_run(state) || return
          return if recipe_work_off_window!(state, run, goes_on)
          recipe_steps!(state, run) { run.step! }
          recipe_run_steps!(state, run, goes_on: true) if goes_on && !run.finished?
        end
      rescue RecipeRunHalt
      end

      # "recipe-run-shown": runs the recipe to its first list call and stays at
      # the frame that says it is running, so a scenario can draw it.
      def recipe_run_shown! : Nil
        self.lists_shown_first = true
        recipe_run!
        @recipe_kept.starting.try(&.held=(true)) || raise "recipe-run-shown: the run came to no list call"
      ensure
        self.lists_shown_first = false
      end

      # The footer while a list call runs (REVIEW 2917 Q3).
      private def recipe_running_text : String?
        if work = @recipe_kept.working.each_value.first?
          return @notes.find(work.note).try do |note|
            count = work.total > 0 ? ", #{work.working.done.clamp(0, work.total)} of #{work.total}" : ""
            "Running #{note.title}#{count}"
          end
        end
        start = @recipe_kept.starting || return nil
        @notes.find(start.note).try { |note| "Running #{note.title}" }
      end
    end
  end
end
