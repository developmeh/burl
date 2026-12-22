module BurlRecipe
  # Reads a step against a pattern of burl's own whose slots take more than
  # one token (`Shape`): a place, several values joined by `and`, or what
  # `taking` takes. As `FilterTail` does for a reading step's filters, it
  # gives each value a slot of its own, so the linter, the completer and
  # the run read them as they read any slot; `Slot#part` says which part it
  # is.
  module ShapeRead
    # The slots and their values, and the indices of the step's own words,
    # a place's type, `named` and `in` among them.
    record Read, slots : Array({Slot, Token}), words : Array(Int32)

    # One way a slot can be filled at a token: its parts, the step's words
    # in it, and how many tokens it takes.
    record Taken, slots : Array({Slot, Token}), words : Array(Int32), size : Int32

    def self.read(sig : Signature, tokens : Array(Token)) : Read?
      walk(sig, tokens, 0, 0)
    end

    # The elements from `e` on against the tokens from `t` on: the first
    # way that takes every token. A slot is tried longest first, so
    # `heading in [[Plan]]` is a place and not a name called heading.
    private def self.walk(sig : Signature, tokens : Array(Token), e : Int32, t : Int32) : Read?
      if e == sig.elements.size
        return t == tokens.size ? Read.new([] of {Slot, Token}, [] of Int32) : nil
      end
      element = sig.elements[e]
      ways = case element
             in String then word?(tokens[t]?, element) ? [Taken.new([] of {Slot, Token}, [t], 1)] : [] of Taken
             in Slot   then ways(element, sig.shapes[element.name]?, tokens, t)
             end
      ways.each do |way|
        rest = walk(sig, tokens, e + 1, t + way.size) || next
        return Read.new(way.slots + rest.slots, way.words + rest.words)
      end
      nil
    end

    private def self.ways(slot : Slot, shape : Shape?, tokens : Array(Token), t : Int32) : Array(Taken)
      token = tokens[t]? || return [] of Taken
      return [Taken.new([{slot, token}], [] of Int32, 1)] unless shape
      case shape
      in Shape::Literal then [Taken.new([{slot.copy_with(literal: true), token}], [] of Int32, 1)]
      in Shape::Number
        # Read as the text it is, so nothing looks for a name called 3.
        number = token.kind.word? && token.text.matches?(/\A[1-9][0-9]*\z/)
        number ? [Taken.new([{slot.copy_with(literal: true), token.copy_with(kind: TokenKind::Quoted)}], [] of Int32, 1)] : [] of Taken
      in Shape::Under, Shape::UnderLiteral
        token.kind.block? ? [Taken.new([{slot.copy_with(literal: shape.under_literal?), token}], [] of Int32, 1)] : [] of Taken
      in Shape::Place  then place(slot, Kind::Note, tokens, t)
      in Shape::Places then place(slot, Kind::Notes, tokens, t)
      in Shape::Each   then several(tokens, t) { |at| tokens[at]?.try { |value| Taken.new([{slot.copy_with(each: true), value}], [] of Int32, 1) } }
      in Shape::Taking then several(tokens, t) { |at| taking(slot, tokens, at) }
      end
    end

    # The items from `t` on, joined by `and`, the longest run first.
    private def self.several(tokens : Array(Token), t : Int32, & : Int32 -> Taken?) : Array(Taken)
      found = [] of Taken
      at = t
      while item = yield at
        before = found.last?
        slots = before ? before.slots + item.slots : item.slots
        words = before ? before.words + [at - 1] + item.words : item.words
        found << Taken.new(slots, words, at + item.size - t)
        at += item.size
        break unless word?(tokens[at]?, "and")
        at += 1
      end
      found.reverse
    end

    # One thing taken, and `or blank` when it stands after it. It is read
    # after a field and a count too, so the linter can say why it is not
    # needed there.
    private def self.taking(slot : Slot, tokens : Array(Token), at : Int32) : Taken?
      taken = taking_one(slot, tokens, at) || return nil
      after = at + taken.size
      return taken unless word?(tokens[after]?, "or") && word?(tokens[after + 1]?, "blank")
      slots = taken.slots.map { |found, token| {found.copy_with(part: found.part.try(&.copy_with(blank: true))), token} }
      Taken.new(slots, taken.words + [after, after + 1], taken.size + 2)
    end

    # `.link`, `"h2[Hi *]"` or `count "h2"`.
    private def self.taking_one(slot : Slot, tokens : Array(Token), at : Int32) : Taken?
      token = tokens[at]? || return nil
      if token.kind.quoted?
        return Taken.new([{part(slot, Role::Query), token}], [] of Int32, 1)
      end
      if word?(token, "count") && (query = tokens[at + 1]?) && query.kind.quoted?
        return Taken.new([{part(slot, Role::Count), query}], [at], 2)
      end
      return nil unless token.kind.word? && token.text.matches?(/\A\.[A-Za-z_][A-Za-z0-9_]*\z/)
      Taken.new([{part(slot, Role::Field), token}], [] of Int32, 1)
    end

    # A place from `t` on: a type and how it is told apart, a type alone, or
    # a query, each `in` a note; or one name.
    #
    # A quote's ids come off here, before anything reads it, and stay with
    # its token (`Remembered`).
    private def self.place(slot : Slot, source : Kind, tokens : Array(Token), t : Int32) : Array(Taken)
      ways = [] of Taken
      token = Remembered.read(tokens[t])
      type = token.text.downcase if token.kind.word? && Places::TYPES.includes?(token.text.downcase)
      if type
        how = tokens[t + 1]?.try { |word| word.text.downcase if word.kind.word? }
        words = tokens[t + 2]?
        if how && Places::HOWS.includes?(how) && words && word?(tokens[t + 3]?, "in") && (note = tokens[t + 4]?)
          ways << Taken.new([{part(slot, Role::Words, type, how), Remembered.read(words)}, {part(slot, Role::Source, type, how, source), note}],
            [t, t + 1, t + 3], 5)
        end
      end
      if (type || token.kind.quoted?) && word?(tokens[t + 1]?, "in") && (note = tokens[t + 2]?)
        slots = [] of {Slot, Token}
        slots << {part(slot, Role::Query), token} unless type
        slots << {part(slot, Role::Source, type, nil, source), note}
        ways << Taken.new(slots, type ? [t, t + 1] : [t + 1], 3)
      end
      # Find looks in a note, so what it is given is never the thing itself.
      ways << Taken.new([{part(slot, Role::Held, nil, nil, Kind::Line), token}], [] of Int32, 1) if source.note?
      ways
    end

    # A slot for one part. Its name says which, as `p.source`, which no
    # pattern can write, so two parts never share a name.
    private def self.part(slot : Slot, role : Role, type : String? = nil, how : String? = nil, kind : Kind = Kind::Text) : Slot
      Slot.new("#{slot.name}.#{role.to_s.downcase}", kind, part: Part.new(slot.name, role, type, how))
    end

    private def self.word?(token : Token?, word : String) : Bool
      return false unless token
      token.kind.word? && token.text.compare(word, case_insensitive: true) == 0
    end
  end
end
