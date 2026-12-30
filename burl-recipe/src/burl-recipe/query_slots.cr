module BurlRecipe
  class Vocabulary
    # A slot of a step of burl's that a verb's own slot reaches, with the
    # values that step was read with.
    record Handed, signature : Signature, slot : Slot, slots : Array({Slot, Token})

    @handed = {} of {Int64, Int32} => Hash(String, Array(Handed))

    # Whether the clause `sig` of a verb note gives its slot `name` to a
    # `Tasks of ... matching`, itself or through a verb it calls.
    def query_slot?(sig : Signature, name : String) : Bool
      handed(sig, name).any? { |to| to.signature.name == TaskSets::TASKS && to.slot.name == "m" }
    end

    # The slots that are given the slot `name` of the clause `sig` as it
    # stands, in its own steps and in those of each verb it calls.
    def handed(sig : Signature, name : String) : Array(Handed)
      id = sig.note_id || return [] of Handed
      handed_in(id, sig.line)[name]? || [] of Handed
    end

    # Kept before its steps are read, so a clause met again gives none.
    private def handed_in(id : Int64, line : Int32) : Hash(String, Array(Handed))
      if known = @handed[{id, line}]?
        return known
      end
      found = @handed[{id, line}] = {} of String => Array(Handed)
      text = body(id) || return found
      Calls.step_reads(text, self, id).each do |read|
        next unless read.block == line
        read.slots.each do |slot, token|
          next unless token.kind.word?
          to = found[token.text] ||= [] of Handed
          to << Handed.new(read.signature, slot, read.slots)
          to.concat(handed(read.signature, slot.name))
        end
      end
      found
    end
  end
end
