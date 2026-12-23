require "./acceptance"

module Burl
  module Recipe
    # What has to hold still, between the start of a list worked out off the
    # window and its landing, for the landing to write (note 2897 unit 4):
    # the recipe and every verb note it calls read as they did, and are still
    # accepted if they were.
    class LandingGuard
      @read : String
      @accepted : Bool

      def initialize(notes : Notes, @recipe : Int64)
        @read = reads(notes) || ""
        @accepted = accepted?(notes)
      end

      # Raises `Verbs::Refused` when something changed. It is called inside
      # the landing's own write, so nothing can change after it.
      def check!(notes : Notes) : Nil
        return if reads(notes) == @read && (!@accepted || accepted?(notes))
        raise Verbs::Refused.new("The recipe, or a verb note it calls, changed while it ran, so nothing was written.")
      end

      private def reads(notes : Notes) : String?
        note = notes.find(@recipe) || return nil
        acceptance = Acceptance.new(notes.session, notes)
        reach = acceptance.reach_of(note.body).to_a.sort.map { |stable, hash| "#{stable}=#{hash}" }.join(",")
        "#{acceptance.hash_of(note.body)}:#{reach}"
      end

      private def accepted?(notes : Notes) : Bool
        Acceptance.new(notes.session, notes).accepted?(@recipe)
      end
    end
  end
end
