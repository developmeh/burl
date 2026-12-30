module BurlRecipe
  class Linter
    # What a recipe's own verbs hand their values to is in the note being
    # read, which `Vocabulary#handed` has no text of. It is followed from
    # this run's own reads, once every block is read.
    @own_handed = {} of {Int32, String} => Array(Vocabulary::Handed)
    @all_read = false

    private def own?(sig : Signature) : Bool
      sig.origin.local? && sig.note_id == @note_id
    end

    private def own_verb_marks : Nil
      @all_read = true
      @reads.each do |read|
        sig = read.signature
        next unless own?(sig)
        empty_problems(sig, read.slots, read.line) unless read.skip && sig.skippable?
        read.slots.each { |slot, token| verb_query(sig, slot, token, read.line) if token.kind.quoted? }
      end
    end

    # `Vocabulary#handed`, for the recipe's own verbs as for a verb note's.
    private def handed(sig : Signature, name : String) : Array(Vocabulary::Handed)
      return @vocabulary.handed(sig, name) unless own?(sig)
      # Asked again by `#own_verb_marks`: a verb may be written below its call.
      return [] of Vocabulary::Handed unless @all_read
      if known = @own_handed[{sig.line, name}]?
        return known
      end
      # Kept before its steps are followed, so a verb met again gives none.
      found = @own_handed[{sig.line, name}] = [] of Vocabulary::Handed
      @reads.each do |read|
        next unless read.block == sig.line
        read.slots.each do |slot, token|
          next unless token.kind.word? && token.text == name
          found << Vocabulary::Handed.new(read.signature, slot, read.slots)
          found.concat(handed(read.signature, slot.name))
        end
      end
      found
    end
  end
end
