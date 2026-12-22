module Burl
  module UI
    # Which source character each drawn character came from (#476).
    #
    # The reading view draws a markdown body that is not its source:
    # markers are gone, `&amp;` is `&`, `\*` is `*`, a bound link's id is
    # hidden. cmark says which *range* of the source a text node came
    # from (`Markdown::Node#source_start`) and says nothing about the
    # characters inside it, so this does the inside: it walks the drawn
    # text against that range and hands back one source offset per drawn
    # character.
    #
    # Greedy, and that is enough because of what can differ. Everything
    # the renderer does to a range's text is *remove* characters -- an
    # escape's backslash, an entity's tail, a hidden `::id`, the newline
    # a soft break becomes a space for -- so the drawn text is a
    # subsequence of its source, and the first match is the right one
    # for every case above. A drawn character with no match at all (an
    # entity that decodes to a character its spelling does not contain,
    # `&#42;` for `*`) takes the offset the walk has reached and does not
    # advance, so one miss cannot drag every character after it to the
    # end of the range.
    #
    # Raylib-free and App-free, so `source_align_spec.cr` runs it under a
    # bare `crystal spec`.
    module SourceAlign
      # A body's characters, readable by character index in constant
      # time (#574). Build one per body, not one per call: `String#[]` on
      # a body that is not pure ASCII walks from its first byte to find
      # character `j`, and `.align` asks that once per character it
      # tries, so a 1,080-line note took seconds to lay out. The table
      # holds the characters `String#[]` returns, in order and decoded
      # the same way, invalid bytes included, so an offset names the
      # same character either way.
      class Source
        getter string : String
        getter size : Int32

        def initialize(@string : String)
          # `nil` for pure ASCII, whose bytes are its characters already.
          @chars = @string.ascii_only? ? nil : @string.chars
          @size = @string.size
        end

        def [](index : Int32) : Char
          if chars = @chars
            chars[index]
          else
            @string.byte_at(index).unsafe_chr
          end
        end

        # `String#index(char, from)` for a `from` in `0..size`, in time
        # proportional to the distance searched rather than to `from`.
        def index(char : Char, from : Int32) : Int32?
          (from...@size).each { |i| return i if self[i] == char }
          nil
        end

        # The 0-based line the character at `index` is on.
        def row_of(index : Int32) : Int32
          (0...{index, @size}.min).count { |i| self[i] == '\n' }
        end

        # The whole line the character at `index` is on, without its newline.
        def line_at(index : Int32) : String
          return "" unless 0 <= index < @size
          from = index
          while from > 0 && self[from - 1] != '\n'
            from -= 1
          end
          String.build { |io| (from...(index('\n', index) || @size)).each { |i| io << self[i] } }
        end

        # Whether `string[from...to].lstrip(' ')` starts with ``` or ~~~:
        # the reading view's test for a code block's opening fence line
        # (`App#attach_code_block_source`), without slicing the string.
        def fence?(from : Int32, to : Int32) : Bool
          to = {to, @size}.min
          i = from
          while i < to && self[i] == ' '
            i += 1
          end
          return false unless i + 3 <= to
          c = self[i]
          (c == '`' || c == '~') && self[i + 1] == c && self[i + 2] == c
        end
      end

      # One offset per character of `drawn`, each in `from...to` of
      # `source`. Whitespace matches whitespace, which is what lets a soft
      # break's `' '` land on the `'\n'` it was drawn for.
      def self.align(drawn : String, source : String, from : Int32, to : Int32) : Array(Int32)
        align(drawn, Source.new(source), from, to)
      end

      # The same over a `Source`, for a caller aligning many ranges of one
      # body: the `String` overload above builds a `Source` per call, which
      # is linear in the whole body each time.
      def self.align(drawn : String, source : Source, from : Int32, to : Int32) : Array(Int32)
        to = to.clamp(0, source.size)
        from = from.clamp(0, to)
        at = from
        offsets = Array(Int32).new(drawn.size)
        drawn.each_char do |c|
          j = at
          while j < to && !same?(c, source[j])
            j += 1
          end
          if j < to
            offsets << j
            at = j + 1
          else
            offsets << {at, to - 1}.min.clamp(from, to)
          end
        end
        offsets
      end

      private def self.same?(a : Char, b : Char) : Bool
        a == b || (a.whitespace? && b.whitespace?)
      end
    end
  end
end
