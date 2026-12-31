require "./app"

module Burl
  module UI
    # A name set inside one of the note's own verbs shows what it held in
    # the first call that sets it (REVIEW 3201): as the run that was started
    # has it, else as the last preview read it. A run that was undone shows
    # none.
    class App
      # The entry for `place`, and where it was read; nil with neither a run
      # nor a preview.
      private def recipe_call_value(place : BurlRecipe::Names::Place) : {Burl::Recipe::Run::FirstCall, NameCard::From}?
        state = recipe_run_state || return
        if run = state.run
          if stopped = run.skipped_by
            return {recipe_unmet(place, stopped), NameCard::From.run}
          end
          return if state.undone || run.records.all?(&.outcome.pending?)
          call = recipe_call_of(run.first_calls_ran, place) || return
          return {call, NameCard::From.run}
        end
        read = state.first_calls_from || return
        return if state.counting || read.text != @body_editor.text
        unchanged = read.data_version == @db_data_version && read.commits == @db.commits
        from = unchanged ? NameCard::From.preview(read.time) : NameCard::From.before_change
        if stopped = state.conditions.last?.try { |checked| checked if checked.stops? }
          return {recipe_unmet(place, stopped), from}
        end
        call = recipe_call_of(state.first_calls, place) || return
        {call, from}
      end

      # No call is read where a condition stops the run before its first step.
      private def recipe_unmet(place : BurlRecipe::Names::Place, stopped : Burl::Recipe::Run::Checked) : Burl::Recipe::Run::FirstCall
        reason = "not run: the condition on line #{stopped.condition.line} is not met"
        Burl::Recipe::Run::FirstCall.new(BurlRecipe::Run::Known.new(place.name, place.bound, reason: reason), 1, 1)
      end

      # By the step's line, or by the name alone when one step sets it and an
      # edit since the run moved it.
      private def recipe_call_of(calls : Array(Burl::Recipe::Run::FirstCall),
                                 place : BurlRecipe::Names::Place) : Burl::Recipe::Run::FirstCall?
        named = calls.select(&.known.name.== place.name)
        named.find(&.known.line.== place.bound) || (named.first if named.size == 1)
      end

      # Changes whenever what `#recipe_call_value` answers may have.
      private def recipe_call_key(place : BurlRecipe::Names::Place) : UInt64?
        return if !place.verb || place.bound.zero?
        state = recipe_run_state || return
        stepped = state.run.try do |run|
          {run.object_id, run.status, run.frames.size, run.records.count { |record| !record.outcome.pending? },
           run.frames.last.records.count { |record| !record.outcome.pending? }}
        end
        {stepped, state.undone, state.first_calls.object_id, state.first_calls.size, state.first_calls_from}.hash
      end
    end
  end
end
