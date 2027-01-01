require "./app"
require "./app_recipe_lint"
require "./app_recipe_kept"
require "./app_recipe_run_draw"
require "./app_recipe_run_lists"
require "./app_recipe_leave"
require "./app_recipe_working"
require "./app_recipe_run_start"
require "./app_recipe_run_list_steps"
require "./app_recipe_run_changes"
require "./app_recipe_schedule"
require "./app_recipe_trigger"
require "./app_queue_recipe"
require "./app_recipe_timer"
require "./app_recipe_examples"
require "./app_recipe_example_note"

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
    @[Part("window")]
    class App
      enum RecipePanel
        None
        Preview
        Steps
        # "read and accept" on a recipe that calls verb notes: everything
        # the acceptance covers, before it is given (slice 4a).
        Accept
        # The schedule's history: every record of the open recipe's occurrences
        # (plan 430 slice 6, frame sched-5-history).
        Schedule
        # The examples' results (plan 430 RL7, frame rl7-03).
        Examples
        # A note an example left, read only (plan 430 RL7, frame rl7-05).
        ExampleNote
      end

      # One recipe's run as the app holds it: the run (nil for a preview
      # alone), which panel is open, the preview's rows, when it started,
      # and the undo entry's tag once the run has pushed one.
      # The text a preview read, the notebook's state then, and the time.
      record CallsFrom, text : String, data_version : Int64, commits : Int64, time : String

      class RecipeRunState
        property run : Burl::Recipe::Run? = nil
        property panel : RecipePanel = RecipePanel::None
        property foresight = [] of Burl::Recipe::Run::Foresight
        property started : String = ""
        property undo_tag : String? = nil
        property undone : Bool = false
        # Once undone: the titles, by id, of the notes the run's names hold that
        # went with it. A note made later may get the same id, so a title here
        # goes before the notebook's.
        property gone = {} of Int64 => String
        # Whether this run, once finished, has been recorded in its
        # recipe's history as a run by hand (plan 430 backlog (h)).
        property recorded : Bool = false
        # A queued run's, made while another note was open: kept until its
        # recipe is opened, where the panel says how it went (slice 5b).
        property unseen : Bool = false
        # What the footer said of the error that paused the run, kept under the
        # step it paused before until the run goes on.
        property stopped_by : String? = nil
        # The acceptance hash of the text this run was planned from (F5),
        # and of every verb note it reaches (slice 4a): links resolved to
        # note identity, so a link the run itself bound (a rename binds the
        # renamed note's id into the recipe's own link) is not an edit, and
        # any other change is, in the recipe or in a verb it calls.
        property planned : String = ""
        # The accept panel's scroll, as rows hidden above its first, and
        # the `#recipe_accept_seen_key` under which the end of what it
        # accepts was last on screen (F3).
        property accept_first : Int32 = 0
        property accept_seen : String? = nil
        # The same key, for what the panel showed when it last looked: a
        # change to the recipe or a verb it reaches starts the panel over,
        # at its top, with "accept" dimmed again (frame f3-scroll-end).
        property accept_key : String? = nil
        # What accepting would record (`Acceptance#fingerprint`) as the
        # panel showed it when its end was seen; accept records only that
        # (V3).
        property accept_shown : {String, Hash(String, String)}? = nil
        # The action whose press opened the panel as the question before a
        # run ("recipe-run", "recipe-step", "recipe-step-into"), which
        # its accept then starts; nil when read and accept opened it
        # (REVIEW 3101, frame au-06).
        property asked : String? = nil
        # Whether this computer had accepted another text of the recipe when
        # the question opened: it then says what changed, not "first run".
        property asked_changed : Bool = false
        # A verb note's preview (slice 4b, vn-verb-preview): each slot's
        # value as typed, and why the verb previews nothing when it does not.
        property verb_values = {} of String => String
        property verb_refusal : String? = nil
        # The clause picked in its CLAUSES list, counted from 0, when the
        # verb has several (REVIEW 2468 item 9); nil until one is.
        property verb_clause : Int32? = nil
        # A set step's rows, opened by show all (RL4, frame rl4-03), and
        # the preview of the set step the run is paused before, by its
        # line, made once rather than each frame.
        property rows_open : Bool = false
        # The set bindings opened by their show link, by name (RL5, frame
        # rl5-01 v2).
        property sets_open = Set(String).new
        property set_sight : {Int32, Burl::Recipe::Run::Foresight}? = nil
        # A preview's conditions as checked, the one that would skip the
        # run last (slice RL6, frame rl6-05).
        property conditions = [] of Burl::Recipe::Run::Checked
        # The list calls whose preview group is open, and those showing every
        # item, by the call's line (RL8, frames rl8-05 and rl8-06).
        property lists_open = Set(Int32).new
        property lists_all = Set(Int32).new
        # A preview being compiled off the frame, while it counts a list
        # call's items (RL8, frame rl8-07); nil once it has landed. One that
        # is let go stops: nothing would show what it makes.
        getter counting : RecipeCounting? = nil

        def counting=(count : RecipeCounting?) : RecipeCounting?
          @counting.try(&.stop!) unless @counting.same?(count)
          @counting = count
        end

        # The preview landed while another note was open, and is kept until
        # its own note is opened.
        property? landed_away = false
        # What the preview counted for each list call, by line, so a run
        # that goes through a different number can say so (frame rl8-14).
        property previewed = {} of Int32 => Int32
        # The first call of each name set inside a verb, as the preview read
        # it, and what it was read from; nil with no preview (REVIEW 3201).
        property first_calls = [] of Burl::Recipe::Run::FirstCall
        property first_calls_from : CallsFrom? = nil
        # The verb notes' lines a list call's rows read, as a draw first read
        # them (RL8 unit 3b2): the render manifest asks for the same rows after
        # the database has closed, so it reads these, never the notes.
        property verb_lines = {} of Int64 => Array(String)
      end

      @recipe_run_serial : Int32 = 0

      # The open recipe note's run state, if it has one.
      def recipe_run_state : RecipeRunState?
        recipe_subject_id.try { |id| @recipe_kept.runs[id]? }
      end

      # Whether the open note shows a RUN bar: a recipe note that is not a
      # verb note.
      def recipe_run_bar? : Bool
        recipe_subject_format == Burl::Recipe::FORMAT && !Burl::Recipe.verb_body?(recipe_subject_text)
      end

      # A recipe's RUN panel or a verb note's preview (`#recipe_bar?`).
      def recipe_panel_open? : Bool
        state = recipe_run_state
        recipe_bar? && !state.nil? && !state.panel.none?
      end

      # The rows the bar and an open panel take from the bottom of the body.
      def recipe_run_rows : Int32
        return 0 unless recipe_bar?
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
        id = recipe_subject_id || return "No note is open."
        text = recipe_subject_text
        Burl::Recipe::Run.plan(text, recipe_subject_format, recipe_vocabulary(id, text), id)
      end

      # What a run is planned from: the recipe's text and the verb notes it
      # reaches, each as acceptance hashes it. A paused run whose plan this
      # no longer matches refuses to go on, however the change came and
      # however it was accepted after (burl-support2's break pass: the
      # planned steps of a verb note are fixed when the run starts, so a
      # verb edited and accepted mid-run would otherwise run as it read
      # before).
      private def recipe_plan_hash(text : String) : String
        acceptance = Burl::Recipe::Acceptance.new(@db.db, @notes)
        reach = acceptance.reach_of(text).to_a.sort.map { |stable, hash| "#{stable}=#{hash}" }.join(",")
        "#{acceptance.hash_of(text)}:#{reach}"
      end

      private def recipe_accepted? : Bool
        id = recipe_subject_id || return false
        Burl::Recipe::Acceptance.new(@db.db, @notes).accepted?(id)
      end

      # Whether an acceptance still decides something for the open recipe:
      # every run while the gate is on (`Acceptance.gates_runs?`), and only
      # what starts by itself while it is off: a recipe with a `Schedule:`
      # or `Trigger:` line, or one a todo.txt line links; one in Archive
      # or Deleted never runs on either. Asked on every draw, so it is kept
      # as `#recipe_changed_verb` is.
      #
      # No for a note with no RUN bar, before anything is read: every row of
      # every note asks, and a long note must not be read as a recipe after
      # each keystroke, nor hashed for each row (BUG GUTTERREAD).
      def recipe_acceptance_counts? : Bool
        return true if Burl::Recipe::Acceptance.gates_runs?
        return false unless recipe_run_bar?
        id = @body_note_id || return false
        key = recipe_memo_key(id)
        if (memo = @recipe_kept.scheduled) && memo[0] == key
          return memo[1]
        end
        live = @notes.find(id).try { |note| !note.read_only? } || false
        parsed = BurlRecipe::Parser.note(@body_editor.text)
        found = live && (!BurlRecipe::Schedule.rule_of(parsed).nil? || !BurlRecipe::Trigger.ref_of(parsed).nil? ||
                         Burl::Recipe::TodoSchedule.scheduled?(@notes, id))
        @recipe_kept.scheduled = {key, found}
        found
      rescue Burl::PathEmptyRefused
        memo = @recipe_kept.scheduled
        memo && recipe_kept_for_open_note?(memo[0]) ? memo[1] : false
      end

      # When the open recipe is unaccepted only because a verb note it
      # reaches changed, that verb's id and the recipe line that reaches it
      # (REVIEW 1528 item 1).
      #
      # Asked for every row's mark on every frame, so it is kept for as long
      # as nothing it reads can have changed: the same key
      # `#recipe_vocabulary` keeps its vocabulary under, the note, its
      # text, and the file's data version and commits (a write here or by
      # another process).
      #
      # Only for a note that shows the RUN bar: a cost guard, not a safety
      # one. The gutter asks it for every line of every note, and a read
      # for a note that is no recipe is a read the draw cannot afford.
      #
      # The rescue is defensive. 4a's full check found the away-* render
      # scenarios exiting on `PathEmptyRefused` from here, and that was the
      # harness's manifest asking the marks after the database had closed:
      # with the marks now recorded as drawn (`@drawn_run_marks`), removing
      # this guard and the rescue together crashes none of them (plan 430).
      # A drawn frame reads on the database's open connection, which keeps
      # working while the notebook is moved away. If a read here ever needs
      # a new one while it is away, the last answer stands and is asked
      # again once it is back.
      def recipe_changed_verb : {Int64, Int32}?
        return nil unless recipe_run_bar?
        id = @body_note_id || return nil
        key = recipe_memo_key(id)
        if (memo = @recipe_kept.changed) && memo[0] == key
          return memo[1]
        end
        found = Burl::Recipe::Acceptance.new(@db.db, @notes).changed_verb(id)
        @recipe_kept.changed = {key, found}
        found
      rescue Burl::PathEmptyRefused
        memo = @recipe_kept.changed
        memo && recipe_kept_for_open_note?(memo[0]) ? memo[1] : nil
      end

      # Whether a memo's key is the open note's, so that its answer may
      # stand while a read cannot be made.
      private def recipe_kept_for_open_note?(key : String) : Bool
        id = @body_note_id
        !id.nil? && key.starts_with?("#{id}:")
      end

      # The key an answer about the open recipe and what it reaches is kept
      # under, per frame: the note, its text, and the file's data version
      # and commits.
      private def recipe_memo_key(id : Int64) : String
        "#{id}:#{@body_editor.text.hash}:#{@db_data_version}:#{@db.commits}"
      end

      private def recipe_state! : RecipeRunState
        id = recipe_subject_id.not_nil!
        state = (@recipe_kept.runs[id] ||= RecipeRunState.new)
        state.unseen = true if id != @body_note_id
        state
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
        run = Burl::Recipe::Run.new(@notes, plan, recipe_vocabulary(id, @body_editor.text), recipe_run_day, pressed: true)
        recipe_conditions!(run)
        state.run = nil
        state.undone = false
        state.counting = nil
        state.first_calls = [] of Burl::Recipe::Run::FirstCall
        state.first_calls_from = CallsFrom.new(@body_editor.text, @db_data_version, @db.commits, recipe_run_clock)
        state.conditions = run.foresee_conditions
        # A preview whose conditions would skip the run lists no steps:
        # running it now would change nothing (rl6-05). One that goes
        # through a list compiles off the frame, as long as the list is
        # (RL8, frame rl8-07); an in-memory notebook has no file for a
        # second handle, so it compiles here.
        if state.conditions.last?.try(&.stops?)
          state.foresight = [] of Burl::Recipe::Run::Foresight
        elsif recipe_list_plan?(plan) && !@db.in_memory?
          recipe_preview_off_frame!(state, plan, id)
        else
          recipe_previewed!(state, run.preview)
          state.first_calls = run.first_calls
        end
        state.started = "#{run.today.to_s("%A %Y-%m-%d")} #{recipe_run_clock}"
        state.panel = RecipePanel::Preview
      end

      # Step through: a real run, one step, then paused (item 10).
      def recipe_step! : Nil
        refusing("run the recipe") do
          state = recipe_runnable_state("recipe-step") || return
          ongoing = recipe_ongoing_run(state)
          return if recipe_waits?(state, ongoing, "recipe-step")
          fresh = ongoing.nil?
          run = ongoing || recipe_start_run!(state) || return
          # Step-through stops on the conditions first, before any step
          # runs (rl6-06).
          next recipe_steps!(state, run) { run.gate! } if fresh && !run.conditions.empty?
          recipe_run_steps!(state, run, goes_on: false)
        end
      rescue RecipeRunHalt
      end

      # Step into: on a step that calls a verb note, pause before the verb
      # note's first step, in its frame; on any other step, a step (REVIEW
      # 1528 item 3, Paul: "when we hit a verb we should have step and step
      # into"). Offered at any depth (burl-coordinator, 2026-11-20).
      def recipe_step_into! : Nil
        refusing("run the recipe") do
          state = recipe_runnable_state("recipe-step-into") || return
          ongoing = recipe_ongoing_run(state)
          return if recipe_waits?(state, ongoing, "recipe-step-into")
          fresh = ongoing.nil?
          run = ongoing || recipe_start_run!(state) || return
          # Step-through stops on the conditions first, before any step
          # runs (rl6-06).
          recipe_steps!(state, run) { fresh && !run.conditions.empty? ? run.gate! : run.step_into! }
        end
      rescue RecipeRunHalt
      end

      # Step out: run the rest of the verb note being stepped through and
      # pause after its call ("if we step into we also get a step out").
      # Only a paused run has a frame to leave, so it starts none.
      def recipe_step_out! : Nil
        refusing("run the recipe") do
          state = recipe_runnable_state("recipe-step-out") || return
          ongoing = recipe_ongoing_run(state)
          return if recipe_waits?(state, ongoing, "recipe-step-out")
          run = ongoing || return
          recipe_steps!(state, run) { run.step_out! }
        end
      rescue RecipeRunHalt
      end

      # Run, or continue a paused run to its end.
      def recipe_run! : Nil
        refusing("run the recipe") do
          state = recipe_runnable_state("recipe-run") || return
          ongoing = recipe_ongoing_run(state)
          return if recipe_waits?(state, ongoing, "recipe-run")
          run = ongoing || recipe_start_run!(state) || return
          recipe_run_steps!(state, run, goes_on: true)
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
        if recipe_plan_hash(recipe_subject_text) != state.planned
          say_status!("The recipe, or a verb note it calls, changed since this run started: stop it, or run it fresh.")
          raise RecipeRunHalt.new
        end
        if @recipe_queued.nil? && (tag = state.undo_tag) && !@ctl.undo_top?(tag)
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
        # A due run has no panel run of its own to stop.
        return recipe_work_stop! if recipe_due_working?
        state = recipe_run_state || return
        run = state.run || return
        recipe_work_stop!
        run.stop!
        recipe_after_steps!(state)
        state.panel = RecipePanel::Steps
      end

      # Close: a paused run is stopped first (item 12: "Esc and close are
      # stop"); the panel closes either way.
      def recipe_close! : Nil
        state = recipe_run_state || return
        recipe_stop! if recipe_working?
        # Back from an example's note to the panel it was opened from.
        if state.panel.example_note?
          state.panel = RecipePanel::Examples
          return
        end
        if (run = state.run) && run.status.paused?
          run.stop!
          recipe_after_steps!(state)
        end
        blur_recipe_verb_value!(keep: true)
        state.counting = nil
        state.panel = RecipePanel::None
        state.asked = nil
        @recipe_kept.runs.delete(@body_note_id) unless state.run.try(&.status.paused?)
      end

      # The panel's "undo this run": the run's one undo entry, when it is
      # still the next thing undo would take back.
      def recipe_undo_run! : Nil
        state = recipe_run_state || return
        tag = state.undo_tag || return
        return say_status!("Undo the later edits first: this run is not the last thing done.") unless @ctl.undo_top?(tag)
        @actions["undo"].call
      end

      # Why accept waits for the panel, or nil when the recipe on screen is
      # all there is to read: the panel says what it does not.
      private def recipe_must_read(id : Int64) : String?
        acceptance = Burl::Recipe::Acceptance.new(@db.db, @notes)
        return "Open read and accept first: it shows the verb notes this accepts." unless acceptance.reach_report(id).empty?
        return "Open read and accept first: it says when this recipe runs by itself." if recipe_trigger_parent
        return unless Burl::Recipe::Acceptance.reads_notebook?(acceptance.reach_of(@body_editor.text))
        "This recipe reads the whole notebook. Read it to the end, then accept."
      end

      # "read and accept". A recipe with nothing more to read is accepted at
      # once, as in slice 3. One that calls verb notes, runs by itself or
      # reads the whole notebook opens the panel on everything the
      # acceptance covers first (REVIEW 1528, vn-accept-transitive; note
      # 3044), and its "accept" is `#recipe_accept_confirm!`.
      def recipe_accept! : Nil
        id = @body_note_id || return
        return unless recipe_run_bar?
        flush_body! if @body_autosaver.dirty?
        return recipe_accept_confirm! unless recipe_must_read(id)
        recipe_accept_open!
      end

      # Opens the read and accept panel, whatever the recipe reaches: what a
      # dimmed step through or run opens (Paul, 2026-12-21, REVIEW 2786 Q2:
      # "Leave src, and open read and accept, the step that lets it run"),
      # where only the panel's accept accepts, even for a recipe that
      # reaches no verb note (burl-coordinator, ruling 3 (a)).
      private def recipe_accept_open! : Nil
        flush_body! if @body_autosaver.dirty?
        state = recipe_state!
        return say_status!("A run is paused: continue or stop it first.") if recipe_paused?(state)
        state.panel = RecipePanel::Accept
        state.asked = nil
        state.accept_first = 0
        state.accept_seen = nil
        state.accept_key = nil
        recipe_accept_note_end!
      end

      # Accepts the recipe and every verb note it reaches, as they read now,
      # and closes the accept panel if it was open. Refused while a run is
      # paused, as opening the panel is: it is its own action
      # ("recipe-accept-confirm"), so it must not rely on the panel's
      # refusal (burl-support2's break pass). The plan hash refuses a stale
      # run however the acceptance came; this keeps the bar from offering
      # one.
      #
      # For the same reason it refuses, on a recipe the panel has more to say
      # about (`#recipe_must_read`), until the accept panel is open and
      # the end of what it accepts has been on screen (F3, Paul: "accept is dimmed and refused until the
      # end has been drawn once"): what it accepts is everything the panel
      # lists, so none of it may be accepted unseen. The question before a
      # run holds every recipe to that (REVIEW 3101).
      def recipe_accept_confirm! : Nil
        id = @body_note_id || return
        return unless recipe_run_bar?
        if (state = recipe_run_state) && recipe_paused?(state)
          return say_status!("A run is paused: continue or stop it first.")
        end
        flush_body! if @body_autosaver.dirty?
        shown = nil
        why = recipe_must_read(id)
        # The question before a run is read to its end whatever the recipe
        # holds, and its accept takes only the text that was shown.
        if why || recipe_run_state.try(&.asked)
          return say_status!(why || "Open read and accept first.") unless recipe_run_state.try(&.panel.accept?)
          shown = recipe_run_state.try(&.accept_shown)
          return say_status!("Read to the end to accept: scroll the panel down.") unless recipe_accept_end_seen? && shown
        end
        accepted : Bool? = nil
        refusing("accept the recipe") { accepted = Burl::Recipe::Acceptance.new(@db.db, @notes).accept!(id, shown) }
        return recipe_accept_unseen! if accepted == false
        refusing("accept the recipe") { recipe_accept_triggered!(id) } if accepted
        # The bell's list and the File menu's row count what still waits.
        forget_to_accept!
        accept_menu_ask!
        asked = recipe_run_state.try(&.asked)
        # An accept that could not be written leaves the panel as it is, for
        # the press to be made again.
        recipe_close! if accepted && recipe_run_state.try(&.panel.accept?)
        # The question before a run: its accept starts what was pressed.
        @actions[asked].call if accepted && asked
      end

      # Accept found the recipe or a verb it reaches reading other than the
      # panel showed when its end was seen: another process wrote it in
      # between, before a frame noticed (V3). Nothing was accepted; the
      # panel starts over, at its top, with "accept" dimmed.
      private def recipe_accept_unseen! : Nil
        words = recipe_text_unseen? ? RECIPE_UNSEEN : VERB_UNSEEN
        if state = recipe_run_state
          state.accept_first = 0
          state.accept_seen = nil
          state.accept_key = nil
          state.accept_shown = nil
        end
        say_status!(words)
      end

      VERB_UNSEEN   = "A verb note changed after you read it: read it again, then accept."
      RECIPE_UNSEEN = "This recipe changed after you read it: read it again, then accept."

      # Whether the recipe's own text reads other than the panel showed it.
      private def recipe_text_unseen? : Bool
        shown = recipe_run_state.try(&.accept_shown) || return false
        note = @body_note_id.try { |id| @notes.find(id) } || return false
        Burl::Recipe::Acceptance.new(@db.db, @notes).fingerprint(note.body)[0] != shown[0]
      end

      # Esc in the tree with the panel open closes it, and stops a paused
      # run; true when it did. From the editor, Esc leaves the editor and the
      # run stays paused.
      def recipe_run_escape! : Bool
        return true if leave_escape!

        return false unless @mode == Mode::Tree && recipe_panel_open?
        recipe_close!
        true
      end

      # --- the run's life -------------------------------------------------

      private def recipe_ready_to_read? : Bool
        id = recipe_subject_id || return false
        text = recipe_subject_text
        issues = Burl::Recipe.lint(text, recipe_subject_format, recipe_vocabulary(id, text), id)
        return true if issues.empty?
        say_status!("#{Burl::Recipe::Run.problems(issues.size)}: nothing runs until they are fixed.")
        false
      end

      # The state a run may start or go on in, or nil when it may not.
      #
      # A recipe that is not accepted on this computer as it reads is asked
      # about once, here, before anything runs: the accept panel opens as
      # the question, and its accept starts `action` (REVIEW 3101). What
      # is typed is saved first, so a person's own text, which that save
      # accepts, is never asked about. A paused run goes on.
      private def recipe_runnable_state(action : String) : RecipeRunState?
        return nil unless recipe_run_bar? && recipe_ready_to_read?
        return nil if recipe_working?
        flush_body! if @body_autosaver.dirty? && @recipe_queued.nil?
        state = recipe_state!
        return state if recipe_paused?(state) || recipe_screen_accepted?
        recipe_accept_open!
        recipe_run_state.try do |opened|
          next unless opened.panel.accept?
          opened.asked = action
          opened.asked_changed = recipe_accepted_before?
        end
        # The words changed with what was asked: the end is noted for them.
        recipe_accept_note_end!
        nil
      end

      # Whether what is on screen is what was accepted, once the flush above
      # has saved it. A run is planned from the screen, and
      # `#recipe_accepted?` reads the notebook: text typed just before the
      # click, or typed while the lock keeps it in the window's queue, ran
      # without being accepted.
      private def recipe_screen_accepted? : Bool
        note = recipe_subject_id.try { |id| @notes.find(id) } || return false
        acceptance = Burl::Recipe::Acceptance.new(@db.db, @notes)
        recipe_accepted? && acceptance.hash_of(note.body) == acceptance.hash_of(recipe_subject_text)
      end

      private def recipe_start_run!(state : RecipeRunState) : Burl::Recipe::Run?
        plan = recipe_plan
        if plan.is_a?(String)
          say_status!(plan)
          return nil
        end
        id = recipe_subject_id.not_nil!
        run = Burl::Recipe::Run.new(@notes, plan, recipe_vocabulary(id, recipe_subject_text), recipe_run_day,
          pressed: true, title: @notes.find(id).try(&.title))
        recipe_conditions!(run)
        state.run = run
        state.planned = recipe_plan_hash(recipe_subject_text)
        state.undo_tag = nil
        state.undone = false
        # A count still running off the frame is dropped: its landing would
        # put the preview back over this run (RL8 unit 3b1).
        state.counting = nil
        state.foresight.clear
        state.started = "#{run.today.to_s("%Y-%m-%d")} #{recipe_run_clock}"
        state.panel = RecipePanel::Steps
        run
      end

      # The open recipe's `Skip if` and `Only if` lines, onto `run`
      # (slice RL6). A run you press is never late, so `missed` is false.
      private def recipe_conditions!(run : Burl::Recipe::Run) : Nil
        run.conditions = Burl::Recipe::Run.conditions(BurlRecipe::Parser.note(recipe_subject_text))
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
        recipe_reload!
        run = state.run || return
        record_by_hand!(state, run)
        return unless run.wrote? && state.undo_tag.nil?
        @recipe_run_serial += 1
        tag = "recipe-run-#{@recipe_run_serial}"
        state.undo_tag = tag
        @ctl.push_run(tag,
          undo_it: -> { recipe_undo!(state, run); reload_from_disk!; nil },
          redo_it: -> { raise Burl::Verbs::Refused.new("A run is not redone: run the recipe again."); nil })
      end

      # Takes the run back, and keeps the titles of the notes that go with it.
      # The panel is at the recipe's own steps after it (`Run#undo!`), so the
      # names inside a verb are not asked for.
      private def recipe_undo!(state : RecipeRunState, run : Burl::Recipe::Run) : Nil
        titles = {} of Int64 => String
        run.records.flat_map(&.bindings.values).each do |value|
          id = value.is_a?(Burl::Recipe::Run::Attached) ? value.note : value
          next if !id.is_a?(Int64) || titles.has_key?(id)
          @notes.find(id).try { |note| titles[id] = note.title }
        end
        run.undo!
        state.undone = true
        state.gone = titles.reject { |id, _| @notes.find(id) }
      end

      # A finished run by hand of a recipe with a `Schedule:` line goes in
      # its history, once, so a second run in a day that undoes the first
      # can be told (REVIEW 2195, Paul's answer A). A recipe with no
      # schedule records nothing.
      private def record_by_hand!(state : RecipeRunState, run : Burl::Recipe::Run) : Nil
        return if state.recorded || !run.finished?
        state.recorded = true
        id = recipe_subject_id || return
        note = @notes.find(id) || return
        acceptance = Burl::Recipe::Acceptance.new(@db.db, @notes)
        Burl::Recipe::Schedule.record_by_hand(@notes, acceptance, Burl::Recipe::Schedule::TableRunLog.new(@db.db),
          note, run, schedule_now)
      end

      # Leaving a note: an open panel over a paused run closes and the run
      # stays paused (item 12), and a preview still counting goes on, to be
      # there when the note is opened again (Paul, 2026-12-22, of a run:
      # "Keeps going"); any other state of a note left behind is dropped,
      # apart from a finished run's undo entry, which undo keeps.
      def recipe_runs_follow_selection! : Nil
        @recipe_kept.runs.reject! do |id, state|
          state.landed_away = state.unseen = false if id == @body_note_id
          next false if id == @body_note_id || state.counting || state.landed_away? || state.unseen
          next false if @recipe_kept.working.has_key?(id)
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
