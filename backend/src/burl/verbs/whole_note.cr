require "burl-md"
require "../guidance"
require "./questions_kept"

module Burl
  module Verbs
    # What a recipe does not do with a whole note, for the steps that move
    # one or delete it (burl-coordinator, 2026-12-22; note 2898). It asks
    # nothing of a call from outside a recipe run. Archive runs like any other
    # step (Paul, 2026-12-22, and REVIEW 2441).
    module WholeNote
      # Whether a recipe run makes this call. Every one carries the run's day.
      def self.recipe?(args : Args) : Bool
        !args.raw["_run_today"]?.nil?
      end

      # Whether a recipe runs with nobody there to read a preview, as on its
      # schedule: any run but one a person pressed.
      def self.unwatched?(args : Args) : Bool
        recipe?(args) && !args.raw["_run_pressed"]?.try(&.as_bool?)
      end

      # Raises `Refused` for a note that has guidance, or has some under it:
      # taking it from its place would change what an assistant obeys. `does`
      # is the step's word, as `delete`.
      def self.check_guidance!(notes : Notes, note : Note, args : Args, does : String) : Nil
        return unless recipe?(args)
        guidance = Guidance.new(notes.session)
        raise Refused.new("#{note.title} has guidance, so a recipe cannot #{does} it") if guidance.carries?(note)
        under = notes.subtree(note.id, Int32::MAX).find { |each| guidance.carries?(each) } || return
        raise Refused.new("#{under.title}, under #{note.title}, has guidance, so a recipe cannot #{does} #{note.title}")
      end

      # The change a preview names for `note` and each note under it that has
      # an open question, which goes with it. With nobody watching it raises
      # `Refused` for the first: the question would leave the list unseen.
      def self.open_questions(notes : Notes, note : Note, args : Args, does : String) : Array(Change)
        return [] of Change unless recipe?(args)
        ([note] + notes.subtree(note.id, Int32::MAX)).compact_map do |each|
          next unless each.format == "markdown" && QuestionsKept.marked?(each.body)
          open = BurlMd.questions(each.body).count(&.state.unanswered?)
          next if open == 0
          count = open == 1 ? "1 open question" : "#{open} open questions"
          if unwatched?(args)
            raise Refused.new("#{each.title} has #{count}, and a scheduled recipe #{does}s no note that has one")
          end
          Change.new(each.id, "question", nil, count)
        end
      end
    end
  end
end
