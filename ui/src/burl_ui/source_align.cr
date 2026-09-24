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
      # One offset per character of `drawn`, each in `from...to` of
      # `source`. Whitespace matches whitespace, which is what lets a soft
      # break's `' '` land on the `'\n'` it was drawn for.
      def self.align(drawn : String, source : String, from : Int32, to : Int32) : Array(Int32)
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
