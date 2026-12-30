module BurlRecipe
  class Vocabulary
    @query_slots = {} of {Int64, Int32} => Set(String)

    # Whether the clause `sig` of a verb note gives its slot `name` to a
    # `Tasks of ... matching`, itself or through a verb it calls.
    def query_slot?(sig : Signature, name : String) : Bool
      id = sig.note_id || return false
      query_slots(id, sig.line).includes?(name)
    end

    # Kept before its steps are read, so a clause met again gives none.
    private def query_slots(id : Int64, line : Int32) : Set(String)
      if known = @query_slots[{id, line}]?
        return known
      end
      found = @query_slots[{id, line}] = Set(String).new
      text = body(id) || return found
      Calls.step_reads(text, self, id).each do |read|
        next unless read.block == line
        read.slots.each do |slot, token|
          next unless token.kind.word?
          step = read.signature
          matched = step.name == TaskSets::TASKS && slot.name == "m"
          found << token.text if matched || query_slot?(step, slot.name)
        end
      end
      found
    end
  end
end
