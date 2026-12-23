require "./acceptance"

module Burl
  module Recipe
    # What has to hold still for a list worked out off the window to be
    # written (note 2897 unit 4): the recipe and every verb note it calls read
    # as the texts the run holds, and are still accepted if they were.
    #
    # Whether an unaccepted recipe may run at all is decided by who starts the
    # run, as for a run at once: the window's click asks only while
    # `Acceptance.gates_runs?`, and a schedule asks always.
    class LandingGuard
      @ran : String
      @accepted : Bool

      # `body` is the text the run was planned from, and `vocabulary` the one
      # it reads its verb notes from, both read before the run's first step.
      def initialize(notes : Notes, @recipe : Int64, body : String, vocabulary : Vocabulary)
        @ran = reading(notes, body, vocabulary)
        @accepted = accepted?(notes)
      end

      # Raises `Verbs::Refused` when something changed. It is called inside
      # the landing's own write, so nothing can change after it.
      def check!(notes : Notes) : Nil
        note = notes.find(@recipe)
        if note.nil? || Deleted.deleted?(notes, note.id)
          raise Verbs::Refused.new("The recipe was deleted while it ran, so nothing was written.")
        end
        return if reading(notes, note.body, Vocabulary.of(notes)) == @ran && (!@accepted || accepted?(notes))
        raise Verbs::Refused.new("The recipe, or a verb note it calls, changed while it ran, so nothing was written.")
      end

      private def reading(notes : Notes, body : String, vocabulary : Vocabulary) : String
        acceptance = Acceptance.new(notes.session, notes)
        reach = acceptance.reach_read(body, vocabulary).to_a.sort.map { |stable, hash| "#{stable}=#{hash}" }.join(",")
        "#{acceptance.hash_of(body, vocabulary.resolve)}:#{reach}"
      end

      private def accepted?(notes : Notes) : Bool
        Acceptance.new(notes.session, notes).accepted?(@recipe)
      end
    end
  end
end
