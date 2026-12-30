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
    # A reading step's filters (RL8 unit 6b), each a filter's forms as
    # written first and after `and`; empty for every other step. A step with
    # filters reads its pattern as a prefix and its filters after it
    # (`FilterTail`).
    getter filters : Array(Array({String, String}))
    # How a slot of burl's own step takes more than one token, by the
    # slot's name (`Shape`); empty for a person's verb.
    getter shapes : Hash(String, Shape)

    # Raises `BadPattern` when `pattern` does not read.
    def initialize(@pattern, @name, @result, @origin, @note_id = nil, @line = 1,
                   @filters = [] of Array({String, String}), @shapes = {} of String => Shape)
      @elements = Pattern.elements(@pattern)
    end

    # This step with what it gives, for one whose words say so (`Find`).
    def giving(kind : Kind) : Signature
      Signature.new(@pattern, @name, kind, @origin, @note_id, @line, @filters, @shapes)
    end

    # Whether this is one of burl's own verbs (`Stdlib`), written as verb
    # text under a reserved id rather than kept by the host.
    def burl_own? : Bool
      Stdlib.own?(@note_id)
    end

    # Whether a step may end in `or skip` (note 2943): burl's own steps
    # that write to a place in a note, `{p: ...}`, or to a named table.
    def skippable? : Bool
      return false unless @origin.built_in? || burl_own?
      return false if @origin.built_in? && TaskSets.reader?(@name)
      slots.any? { |slot| slot.name == "tb" || (slot.name == "p" && @shapes["p"]?.try(&.place?)) }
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

    # Whether `verb`, written as a verb, takes this step's words: the same
    # words, or this reading step's followed by some of its filters.
    def words_taken_by?(verb : Signature) : Bool
      skeleton == verb.skeleton || FilterTail.spelled?(self, verb)
    end

    # Each slot with the token that fills it, when `tokens` read as this
    # pattern: as many tokens as elements, and every word matching its
    # token's text, case aside. Nil when they do not. A step with filters
    # reads its pattern as a prefix, then its filters (`FilterTail`), and one
    # with shapes reads each slot by its own (`ShapeRead`).
    def read(tokens : Array(Token)) : Array({Slot, Token})?
      filled = if !@filters.empty?
                 tail(tokens).try(&.slots)
               elsif !@shapes.empty?
                 ShapeRead.read(self, tokens).try(&.slots)
               else
                 plain(tokens)
               end
      filled.try(&.map { |slot, token| {slot, token.read_by(slot)} })
    end

    private def plain(tokens : Array(Token)) : Array({Slot, Token})?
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

    # The indices of `tokens` that are this pattern's own words, the ones
    # the verb ink draws, when `tokens` read as it.
    def word_indices(tokens : Array(Token)) : Array(Int32)
      return tail(tokens).try(&.words) || [] of Int32 unless @filters.empty?
      return ShapeRead.read(self, tokens).try(&.words) || [] of Int32 unless @shapes.empty?
      @elements.each_index.select { |k| @elements[k].is_a?(String) }.to_a
    end

    # How many of the step's words this pattern spells out, when `tokens`
    # read as it: the more, the better it fits (`Vocabulary#best`).
    def matched_literals(tokens : Array(Token)) : Int32
      @filters.empty? && @shapes.empty? ? literal_count : word_indices(tokens).size
    end

    # The filters after this pattern, read: nil when `tokens` do not start
    # with the pattern, and a `FilterTail::Read` that says what went wrong
    # when the filters do not read.
    def tail(tokens : Array(Token)) : FilterTail::Read?
      FilterTail.read(self, tokens)
    end
  end
end
