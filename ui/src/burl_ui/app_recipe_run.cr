require "./app"
require "./app_recipe_lint"
require "./app_recipe_run_draw"

module Burl
  module UI
    # Running a recipe in the app (plan 430 slice 3; review 1483 items 8-12,
    # frames run-controls, run-preview, run-again, run-step-1-ruled,
    # run-step-2-ruled, run-stopped, run-paused-return, run-failed).
    #
    # A recipe note has a RUN bar at the foot of its body pane: preview,
    # step through and run, and on the right its acceptance on this
    # machine (or how many problems it has, item 8). Preview and the run
    # open a panel over the lower part of the body pane, the recipe
    # readable above it (item 9). Preview writes nothing. Step through is a
    # real run paused between steps (item 10). A run that fails or is
    # stopped keeps what it wrote, with one undo for the whole run (item
    # 11). Esc and close stop a paused run; selecting another note keeps it
    # paused, and the bar says so on return (item 12).
    #
    # Runs live in memory, one per recipe note, and do not survive a
    # restart (burl-coordinator, 2026-11-18, D2).
    class App
      enum RecipePanel
        None
        Preview
        Steps
      end

      # One recipe's run as the app holds it: the run (nil for a preview
      # alone), which panel is open, the preview's rows, when it started,
      # and the undo entry's tag once the run has pushed one.
      class RecipeRunState
        property run : Burl::Recipe::Run? = nil
        property panel : RecipePanel = RecipePanel::None
        property foresight = [] of Burl::Recipe::Run::Foresight
        property started : String = ""
        property undo_tag : String? = nil
        property undone : Bool = false
        # The acceptance hash of the text this run was planned from (F5):
        # links resolved to note identity, so a link the run itself bound
        # (a rename binds the renamed note's id into the recipe's own
        # link) is not an edit, and any other change is.
        property planned : String = ""
      end

      @recipe_runs = {} of Int64 => RecipeRunState
      @recipe_run_serial : Int32 = 0

      # The open recipe note's run state, if it has one.
      def recipe_run_state : RecipeRunState?
        @body_note_id.try { |id| @recipe_runs[id]? }
      end

      # Whether the open note shows a RUN bar: a recipe note that is not a
      # verb note.
      def recipe_run_bar? : Bool
        @body_format == Burl::Recipe::FORMAT && !Burl::Recipe.verb_body?(@body_editor.text)
      end

      def recipe_panel_open? : Bool
        state = recipe_run_state
        recipe_run_bar? && !state.nil? && !state.panel.none?
      end

      # The rows the bar and an open panel take from the bottom of the body.
      def recipe_run_rows : Int32
        return 0 unless recipe_run_bar?
        recipe_panel_open? ? RUN_PANEL_ROWS : RUN_BAR_ROWS
      end

      # This run's day and clock, pinned under the harness as every dated
      # label is (`BURL_UI_TODAY`, `BURL_UI_CLOCK`).
      private def recipe_run_day : Time
        TODAY_OVERRIDE.try { |d| Time.parse(d, "%F", Time::Location::UTC) } || Time.local
      end

      private def recipe_run_clock : String
        CLOCK_OVERRIDE || Time.local.to_s("%H:%M")
      end

      # The steps of the open recipe, or the reason none can run.
      private def recipe_plan : Array(Burl::Recipe::Run::Step) | String
        id = @body_note_id || return "No note is open."
        text = @body_editor.text
        Burl::Recipe::Run.plan(text, @body_format || "", recipe_vocabulary(id, text), id)
      end

      private def recipe_text_hash(text : String) : String
        Burl::Recipe::Acceptance.new(@db.db, @notes).hash_of(text)
      end

      private def recipe_accepted? : Bool
        id = @body_note_id || return false
        Burl::Recipe::Acceptance.new(@db.db, @notes).accepted?(id)
      end

      private def recipe_state! : RecipeRunState
        id = @body_note_id.not_nil!
        @recipe_runs[id] ||= RecipeRunState.new
      end

      # --- actions ----------------------------------------------------------

      def recipe_preview! : Nil
        return unless recipe_run_bar? && recipe_ready_to_read?
        flush_body! if @body_autosaver.dirty?
        plan = recipe_plan
        return say_status!(plan) if plan.is_a?(String)
        state = recipe_state!
        return say_status!("A run is paused: continue or stop it first.") if recipe_paused?(state)
        id = @body_note_id.not_nil!
        run = Burl::Recipe::Run.new(@notes, plan, recipe_vocabulary(id, @body_editor.text), recipe_run_day)
        state.run = nil
        state.undone = false
        state.foresight = run.preview
        state.started = "#{run.today.to_s("%A %Y-%m-%d")} #{recipe_run_clock}"
        state.panel = RecipePanel::Preview
      end

      # Step through: a real run, one step, then paused (item 10).
      def recipe_step! : Nil
        refusing("run the recipe") do
          state = recipe_runnable_state || return
          run = recipe_ongoing_run(state) || recipe_start_run!(state) || return
          run.step!
          recipe_after_steps!(state)
        end
      rescue RecipeRunHalt
      end

      # Run, or continue a paused run to its end.
      def recipe_run! : Nil
        refusing("run the recipe") do
          state = recipe_runnable_state || return
          run = recipe_ongoing_run(state) || recipe_start_run!(state) || return
          run.run!
          recipe_after_steps!(state)
        end
      rescue RecipeRunHalt
      end

      # The open recipe's paused run, when it may go on; nil when there is
      # none (a fresh run starts). A paused run whose recipe was edited
      # since it was planned refuses: what was accepted is the new text, and
      # the run would carry on with the old one (burl-support F5). So does
      # one whose undo entry is no longer the next thing undo takes back: an
      # edit made in between would sit under the steps still to come, and
      # undoing it would skip their check (F4). Either way the footer says
      # so and the caller stops.
      private def recipe_ongoing_run(state : RecipeRunState) : Burl::Recipe::Run?
        run = state.run || return nil
        return nil if run.finished?
        if recipe_text_hash(@body_editor.text) != state.planned
          say_status!("The recipe changed since this run started: stop it, or run it fresh.")
          raise RecipeRunHalt.new
        end
        if (tag = state.undo_tag) && !@ctl.undo_top?(tag)
          say_status!("An edit was made after this run started: stop the run before going on.")
          raise RecipeRunHalt.new
        end
        run
      end

      # Raised to leave a run action after its footer has said why.
      class RecipeRunHalt < Exception
      end

      # The bar's continue on a paused run reopens its panel (item 12's
      # frame); the panel's continue runs the rest.
      def recipe_continue! : Nil
        state = recipe_run_state || return
        return unless (run = state.run) && run.status.paused?
        if state.panel.none?
          state.panel = RecipePanel::Steps
        else
          recipe_run!
        end
      end

      def recipe_stop! : Nil
        state = recipe_run_state || return
        run = state.run || return
        run.stop!
        recipe_after_steps!(state)
        state.panel = RecipePanel::Steps
      end

      # Close: a paused run is stopped first (item 12: "Esc and close are
      # stop"); the panel closes either way.
      def recipe_close! : Nil
        state = recipe_run_state || return
        if (run = state.run) && run.status.paused?
          run.stop!
          recipe_after_steps!(state)
        end
        state.panel = RecipePanel::None
        @recipe_runs.delete(@body_note_id) unless state.run.try(&.status.paused?)
      end

      # The panel's "undo this run": the run's one undo entry, when it is
      # still the next thing undo would take back.
      def recipe_undo_run! : Nil
        state = recipe_run_state || return
        tag = state.undo_tag || return
        return say_status!("Undo the later edits first: this run is not the last thing done.") unless @ctl.undo_top?(tag)
        @actions["undo"].call
      end

      def recipe_accept! : Nil
        id = @body_note_id || return
        return unless recipe_run_bar?
        flush_body! if @body_autosaver.dirty?
        refusing("accept the recipe") { Burl::Recipe::Acceptance.new(@db.db, @notes).accept!(id) }
      end

      # Esc in the tree with the panel open closes it, and stops a paused
      # run; true when it did. From the editor, Esc leaves the editor and the
      # run stays paused.
      def recipe_run_escape! : Bool
        return false unless @mode == Mode::Tree && recipe_panel_open?
        recipe_close!
        true
      end

      # --- the run's life -------------------------------------------------

      private def recipe_ready_to_read? : Bool
        id = @body_note_id || return false
        text = @body_editor.text
        issues = Burl::Recipe.lint(text, @body_format || "", recipe_vocabulary(id, text), id)
        return true if issues.empty?
        say_status!("#{Burl::Recipe::Run.problems(issues.size)}: nothing runs until they are fixed.")
        false
      end

      private def recipe_runnable_state : RecipeRunState?
        return nil unless recipe_run_bar? && recipe_ready_to_read?
        unless recipe_accepted?
          say_status!("Not accepted on this machine: read the recipe and accept it to run it.")
          return nil
        end
        flush_body! if @body_autosaver.dirty?
        recipe_state!
      end

      private def recipe_start_run!(state : RecipeRunState) : Burl::Recipe::Run?
        plan = recipe_plan
        if plan.is_a?(String)
          say_status!(plan)
          return nil
        end
        id = @body_note_id.not_nil!
        run = Burl::Recipe::Run.new(@notes, plan, recipe_vocabulary(id, @body_editor.text), recipe_run_day)
        state.run = run
        state.planned = recipe_text_hash(@body_editor.text)
        state.undo_tag = nil
        state.undone = false
        state.foresight.clear
        state.started = "#{run.today.to_s("%Y-%m-%d")} #{recipe_run_clock}"
        state.panel = RecipePanel::Steps
        run
      end

      private def recipe_paused?(state : RecipeRunState) : Bool
        state.run.try(&.status.paused?) || false
      end

      # After any step: the tree and body follow what the run wrote, and the
      # first step that writes pushes the run's one undo entry, so it is on
      # top of the undo stack from then on: nothing older can be undone
      # underneath what the run wrote, paused or not. Undoing it stops a
      # paused run.
      private def recipe_after_steps!(state : RecipeRunState) : Nil
        reload_from_disk!
        run = state.run || return
        return unless run.wrote? && state.undo_tag.nil?
        @recipe_run_serial += 1
        tag = "recipe-run-#{@recipe_run_serial}"
        state.undo_tag = tag
        @ctl.push_run(tag,
          undo_it: -> { run.undo!; state.undone = true; reload_from_disk!; nil },
          redo_it: -> { raise Burl::Verbs::Refused.new("A run is not redone: run the recipe again."); nil })
      end

      # Leaving a note: an open panel over a paused run closes and the run
      # stays paused (item 12); any other state of a note left behind is
      # dropped, apart from a finished run's undo entry, which undo keeps.
      def recipe_runs_follow_selection! : Nil
        @recipe_runs.reject! do |id, state|
          next false if id == @body_note_id
          if recipe_paused?(state)
            state.panel = RecipePanel::None
            next false
          end
          true
        end
      end
    end
  end
end
