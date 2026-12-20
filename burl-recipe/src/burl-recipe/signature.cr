module BurlRecipe
  # Where a verb a step can call is written.
  enum Origin
    # A private verb in the note being read, after its export (ADR-0064,
    # section 1). It wins inside that note over a public verb with the
    # same words.
    Local
    # A verb note elsewhere in the notebook: its export and its clauses.
    Notebook
    # One of burl's own steps, which the host lists.
    BuiltIn
  end

  # One clause of a verb: its pattern read into words and slots, what it
  # gives to bind with `as`, and where it is written. A built-in's `name`
  # is its registry name (`note.retitle`); a verb note's is its title.
  class Signature
    getter pattern : String
    getter elements : Array(String | Slot)
    getter name : String
    getter result : Kind?
    getter origin : Origin
    getter note_id : Int64?
    getter line : Int32

    # Raises `BadPattern` when `pattern` does not read.
    def initialize(@pattern, @name, @result, @origin, @note_id = nil, @line = 1)
      @elements = Pattern.elements(@pattern)
    end

    # Whether this is one of burl's own verbs (`Stdlib`), written as verb
    # text under a reserved id rather than kept by the host.
    def burl_own? : Bool
      Stdlib.own?(@note_id)
    end

    def literal_count : Int32
      @elements.count(&.is_a?(String))
    end

    # The words before the first slot: how a mark names the verb.
    def label : String
      @elements.take_while(&.is_a?(String)).join(" ")
    end

    # The pattern with case and slot names taken out. Two verbs with one
    # skeleton read the same to a step, so they are clauses of one verb,
    # told apart only by their slot kinds.
    def skeleton : String
      @elements.map { |e| e.is_a?(String) ? e.downcase : "{}" }.join(' ')
    end

    def slots : Array(Slot)
      @elements.compact_map(&.as?(Slot))
    end

    # Each slot with the token that fills it, when `tokens` read as this
    # pattern: as many tokens as elements, and every word matching its
    # token's text, case aside. Nil when they do not.
    def read(tokens : Array(Token)) : Array({Slot, Token})?
      return nil unless tokens.size == @elements.size
      filled = [] of {Slot, Token}
      @elements.each_with_index do |element, i|
        token = tokens[i]
        case element
        in String
          return nil unless token.kind.word? && token.text.compare(element, case_insensitive: true) == 0
        in Slot
          filled << {element, token}
        end
      end
      filled
    end
  end
end
