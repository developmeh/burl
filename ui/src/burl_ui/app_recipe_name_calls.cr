require "./app"

module Burl
  module UI
    # A name set inside one of the note's own verbs shows what it held in
    # the first call that sets it (REVIEW 3201): as the run that was started
    # has it, else as the last preview read it, else as it was read in the
    # background. A run that was undone is no run.
    @[Part("window")]
    class App
      # What the read of the first calls gave, for which note and text, and
      # at what time.
      record CallsRead, key : NamesKey, read : Burl::Recipe::NamePass::Calls, time : String

      # The entry for `place`, and where it was read; nil with none. A run
      # or a preview someone started wins over the background's read.
      private def recipe_call_value(place : BurlRecipe::Names::Place) : {Burl::Recipe::Run::FirstCall, NameCard::From}?
        state = recipe_run_state || return recipe_call_read(place)
        if (run = state.run) && !state.undone
          if stopped = run.skipped_by
            return {recipe_unmet(place, stopped), NameCard::From.run}
          end
          return recipe_call_read(place) if run.records.all?(&.outcome.pending?)
          call = recipe_call_of(run.first_calls_ran, place) || return
          return {call, NameCard::From.run}
        end
        read = state.first_calls_from || return recipe_call_read(place)
        return recipe_call_read(place) if state.run || state.counting || read.text != @body_editor.text
        unchanged = read.data_version == @db_data_version && read.commits == @db.commits
        from = unchanged ? NameCard::From.preview(read.time) : NameCard::From.before_change
        if stopped = state.conditions.last?.try { |checked| checked if checked.stops? }
          return {recipe_unmet(place, stopped), from}
        end
        call = recipe_call_of(state.first_calls, place) || return
        {call, from}
      end

      # As the background last read it for this note.
      private def recipe_call_read(place : BurlRecipe::Names::Place) : {Burl::Recipe::Run::FirstCall, NameCard::From}?
        last = @recipe_kept.calls_read || return
        key = names_key || return
        return unless last.key[0] == key[0]
        from = last.key == key ? NameCard::From.read(last.time) : NameCard::From.before_change
        if stopped = last.read.stopped
          return {recipe_unmet(place, stopped), from}
        end
        call = recipe_call_of(last.read.calls, place) || return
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
        read = @recipe_kept.calls_read.try { |last| {last.key, last.time, last.read.calls.object_id} }
        state = recipe_run_state || return read.hash
        stepped = state.run.try do |run|
          {run.object_id, run.status, run.frames.size, run.records.count { |record| !record.outcome.pending? },
           run.frames.last.records.count { |record| !record.outcome.pending? }}
        end
        {read, stepped, state.undone, state.first_calls.object_id, state.first_calls.size, state.first_calls_from}.hash
      end
    end
  end
end
