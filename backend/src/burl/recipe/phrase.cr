require "../wiki_links"
require "../verbs"

module Burl
  module Recipe
    # One piece of a written step: a word, a `[[link]]`, or a "quoted"
    # string. `start` and `stop` are character columns in the line,
    # half-open, so a mark can underline exactly this token.
    record Token, kind : TokenKind, text : String, start : Int32, stop : Int32,
      ref : WikiLinks::Ref? = nil, closed : Bool = true

    enum TokenKind
      Word
      Link
      Quoted
    end

    # Splits one line into tokens. A link is whatever `WikiLinks` reads
    # as one, so a bound `[[Title::id]]` is one token like any other. A
    # quote runs to the next `"`; one with no closing quote runs to the
    # end of the line and is marked `closed: false`.
    def self.tokens(line : String) : Array(Token)
      refs = WikiLinks.extract(line).reject(&.transclude)
      chars = line.chars
      out = [] of Token
      i = 0
      while i < chars.size
        if chars[i].whitespace?
          i += 1
        elsif ref = refs.find { |r| r.start == i }
          out << Token.new(TokenKind::Link, line[i, ref.size], i, i + ref.size, ref)
          i += ref.size
        elsif chars[i] == '"'
          close = chars.index('"', i + 1)
          stop = close ? close + 1 : chars.size
          out << Token.new(TokenKind::Quoted, line[(i + 1)...(close || chars.size)], i, stop, closed: !close.nil?)
          i = stop
        else
          stop = i
          while stop < chars.size && !chars[stop].whitespace?
            stop += 1
          end
          out << Token.new(TokenKind::Word, line[i...stop], i, stop)
          i = stop
        end
      end
      out
    end

    # A verb as a recipe step reads it: its pattern split into literal
    # words and typed slots. A built-in carries its registry spec; a verb
    # note (`Verb:` in a recipe note, read here for linting and
    # completion, run when a recipe calls it) carries the note it is written in.
    class Phrase
      getter pattern : String
      getter elements : Array(String | Verbs::Slot)
      getter name : String
      getter result : Verbs::Kind?
      getter source : Verbs::Source
      getter note_id : Int64?
      getter spec : Verbs::Spec?

      def initialize(@pattern, @name, @result, @source, @note_id = nil, @spec = nil)
        @elements = Recipe.elements(@pattern)
      end

      def self.built_in(spec : Verbs::Spec) : Phrase
        new(spec.pattern, spec.name, spec.result, Verbs::Source::BuiltIn, spec: spec)
      end

      # How many literal words the pattern has. Of two patterns that both
      # read a step, the one with more literal words is the better reading.
      def literal_count : Int32
        @elements.count(&.is_a?(String))
      end

      # The literal words before the first slot -- "Rename attachment" --
      # which is how a reason names a verb.
      def label : String
        @elements.take_while(&.is_a?(String)).join(" ")
      end

      # The pattern with every slot written `{}` and words folded: two
      # verbs with the same skeleton read every step the same way.
      def skeleton : String
        @elements.map { |e| e.is_a?(String) ? e.downcase : "{}" }.join(' ')
      end

      def slots : Array(Verbs::Slot)
        @elements.compact_map(&.as?(Verbs::Slot))
      end

      # The slot each token fills, when this phrase reads `tokens`; nil
      # when it does not. A slot takes exactly one token, so a value with
      # spaces is written as a link or in quotes.
      def read(tokens : Array(Token)) : Array({Verbs::Slot, Token})?
        return nil unless tokens.size == @elements.size
        filled = [] of {Verbs::Slot, Token}
        @elements.each_with_index do |element, i|
          token = tokens[i]
          case element
          in String
            return nil unless token.kind.word? && token.text.compare(element, case_insensitive: true) == 0
          in Verbs::Slot
            filled << {element, token}
          end
        end
        filled
      end
    end

    # A pattern's literal words and slots, in order. The pattern must
    # already have passed `Verbs.slots`.
    def self.elements(pattern : String) : Array(String | Verbs::Slot)
      slots = Verbs.slots(pattern)
      out = [] of String | Verbs::Slot
      pattern.split(Verbs::SLOT).each_with_index do |piece, i|
        if i.odd?
          out << slots[i // 2]
        else
          piece.split.each { |word| out << word }
        end
      end
      out
    end
  end
end
