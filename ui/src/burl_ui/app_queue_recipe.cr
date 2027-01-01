require "./app"
require "./app_recipe_run"

module Burl
  module UI
    @[Part("window")]
    class App
      # **A run by hand and the write lock** (plan 2623 slice 5b, R1, R2 and
      # R9). A run's steps are never entries of the window's queue: one kept
      # there would land later with the run not knowing it wrote. Each step's
      # verb writes as one, so a step the lock refuses, or one that changes
      # waiting hold back, is refused, and the footer says why
      # (`recipe_schedule_verbs_spec.cr` has every verb).
      #
      # `block` runs steps of `run`. When one raises, the run is paused
      # before it, the first step as any later one: the panel never says
      # "done" over steps that did not run, continue goes on from there, and
      # what was written can be undone.
      private def recipe_steps!(state : RecipeRunState, run : Burl::Recipe::Run, &) : Nil
        state.stopped_by = @recipe_stopped = nil
        begin
          yield
        rescue ex
          run.interrupted!
          recipe_after_steps!(state)
          # The next line the footer says is about this.
          @recipe_stopped = state
          # A wait behind earlier changes is the same lock's refusal.
          raise ex.is_a?(Burl::QueueAhead) ? Burl::WriteRefused.new(ex) : ex
        end
        recipe_after_steps!(state)
      end

      # The run a step's error just paused, until the footer has said why.
      @recipe_stopped : RecipeRunState? = nil

      private def recipe_say_stopped(message : String) : Nil
        @recipe_stopped.try(&.stopped_by = message)
        @recipe_stopped = nil
      end

      # **The run itself waits** (ADR-0074 section 4; Paul, Q3: everything is
      # queued). Clicked while changes wait or the lock is held, a run
      # gesture is one `action` entry, and runs as its click would once the
      # edits before it have landed. A run that stops or pauses is over for
      # the queue, so what waits behind it lands then.

      # A run gesture as the queue keeps it: the recipe by its stable id,
      # its title for the not-run line, the verb clicked, what the recipe
      # and its verb notes read as at the click (`#recipe_plan_hash`), and
      # whether the gesture may start a run, or only go on with one.
      struct QueuedRecipe
        include JSON::Serializable

        getter action : String = QUEUE_RECIPE_ACTION
        getter note : String
        getter title : String
        getter verb : String
        getter planned : String
        getter fresh : Bool

        def initialize(@note, @title, @verb, @planned, @fresh)
        end
      end

      QUEUE_RECIPE_ACTION = "recipe-run"

      # The recipe a queued gesture runs, as the notebook holds it once the
      # edits before the click have landed: another note may be open by then.
      record QueuedRecipeNote, id : Int64, text : String, format : String, request : QueuedRecipe

      # Set while a queued gesture runs; nil for a click's own.
      @recipe_queued : QueuedRecipeNote? = nil

      # A run going on after its list, under another open note.
      @recipe_elsewhere : Burl::Note? = nil

      # Runs the block with note `id` as the recipe acted on, open or not.
      private def as_recipe(id : Int64, &) : Nil
        return yield if id == recipe_subject_id
        @recipe_elsewhere = @notes.find(id) || return
        begin
          yield
        ensure
          @recipe_elsewhere = nil
        end
      end

      private def recipe_subject_id : Int64?
        @recipe_elsewhere.try(&.id) || @recipe_queued.try(&.id) || @body_note_id
      end

      private def recipe_subject_text : String
        @recipe_elsewhere.try(&.body) || @recipe_queued.try(&.text) || @body_editor.text
      end

      private def recipe_subject_format : String
        @recipe_elsewhere.try(&.format) || @recipe_queued.try(&.format) || @body_format || ""
      end

      # Whether the gesture `verb` goes no further now. At a click: it was
      # kept in the queue, or one already there answers it. From the queue:
      # it was to go on with a run that has ended since, by its own last
      # step or by stop, and it starts no other.
      private def recipe_waits?(state : RecipeRunState, ongoing : Burl::Recipe::Run?, verb : String) : Bool
        if queued = @recipe_queued
          return ongoing.nil? && !queued.request.fresh
        end
        id = recipe_subject_id || return false
        note = @notes.find(id) || return false
        queue_named_action_ran!(queue_recipe_name(note.title))
        queue = @write_queue || return false
        return false unless action_must_wait?(queue)
        last = queue.actions_left.reverse_each.find { |line| queued_recipe(line).try(&.note) == note.stable_id }
        return true if last && recipe_waiting_answers?(queue, last)
        fresh = ongoing.nil? && last.nil?
        # Step out only leaves a run's frame, so it starts none.
        return true if fresh && verb == "recipe-step-out"
        request = QueuedRecipe.new(note.stable_id, note.title, verb, recipe_plan_hash(recipe_subject_text), fresh)
        queue.append!("action", "", nil, request.to_json)
        queue_wait_started!
        true
      end

      # Whether a gesture on a recipe whose `last` one still waits adds
      # nothing. After a waiting run there is no run left to go on with, so
      # clicking again never runs the recipe twice. After a waiting step, an
      # edit made since would sit between the steps, which a run refuses
      # (`#recipe_ongoing_run`).
      private def recipe_waiting_answers?(queue : Burl::WriteQueue, last : Burl::WriteQueue::Line) : Bool
        return true if queued_recipe(last).try(&.verb) == "recipe-run"
        return false unless queue.edited_since?(last)
        say_status!("An edit was made after this run started: stop the run before going on.")
        true
      end

      private def queued_recipe(line : Burl::WriteQueue::Line) : QueuedRecipe?
        QueuedRecipe.from_json(line.change) if queue_kind(line) == QUEUE_RECIPE_ACTION
      end

      # Runs a gesture the queue handed back, its mark already past it. A
      # recipe, or a verb note it reaches, that reads otherwise than at the
      # click is not run.
      private def run_queued_recipe!(queue : Burl::WriteQueue, action : Burl::WriteQueue::Line) : Nil
        request = QueuedRecipe.from_json(action.change)
        queue.acting do
          note = @notes.resolve_stable_id(request.note).try { |id| @notes.find(id) }
          unless note && recipe_plan_hash(note.body) == request.planned
            return say_status!("The recipe, or a verb note it calls, changed since this run started: stop it, or run it fresh.")
          end
          @recipe_queued = QueuedRecipeNote.new(note.id, note.body, note.format, request)
          @actions[request.verb].call
        end
      ensure
        @recipe_queued = nil
      end

      # The window's own view, waiting changes and all, over what a run
      # wrote.
      private def recipe_reload! : Nil
        queue = @write_queue
        queue ? queue.acting(on: false) { reload_from_disk! } : reload_from_disk!
      end

      # Whether the open note holds typing that still waits behind the
      # queued run now writing: a reload would put the older text over it.
      private def typing_waits_behind_run? : Bool
        return false unless @recipe_queued
        flush = @queued_body_flush || return false
        flush[0] == @body_note_id && (@write_queue.try(&.waiting?) || false)
      end

      # Paul, REVIEW 2816: "Run Weekly review".
      private def queue_recipe_name(title : String) : String
        "Run #{title}"
      end
    end
  end
end
