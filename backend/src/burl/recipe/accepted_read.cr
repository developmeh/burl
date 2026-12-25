module Burl
  module Recipe
    # Whether recipes are accepted on this machine, asked for many of them
    # over one read of the notebook. Every note is read once, the verb notes
    # are taken from that read once, and each recipe is answered once.
    #
    # The answer is `Acceptance#accepted?`'s, by the texts of this read
    # (`Acceptance#accepted_as_read?`, which a due recipe's run asks too).
    # `Acceptance#accepted?` reads the verb notes again for every recipe it
    # is asked about, which on a large notebook is most of what a pass over
    # all recipes costs.
    #
    # It holds what it read: make one for a pass and let it go.
    class AcceptedRead
      # Every note, as this read has them.
      getter all : Array(Note)

      @vocabulary : Vocabulary?
      @by_id : Hash(Int64, Note)?

      def initialize(@acceptance : Acceptance, @notes : Notes, @all : Array(Note) = notes.all)
        @known = {} of Int64 => Bool
      end

      # Whether note `id`, as this read has it, is a recipe accepted here
      # with every verb note it reaches. A note the read does not hold is
      # not.
      def accepted?(id : Int64) : Bool
        @known.put_if_absent(id) { answer(id) }
      end

      private def answer(id : Int64) : Bool
        by_id = @by_id ||= @all.to_h { |note| {note.id, note} }
        note = by_id[id]? || return false
        stored = @acceptance.stored(note) || return false
        hash = @acceptance.hash_of(note.body)
        return false unless stored[0] == hash
        vocabulary = @vocabulary ||= Vocabulary.of(@notes, all: @all)
        @acceptance.accepted_as_read?(note, hash, vocabulary, by_id)
      end
    end
  end
end
