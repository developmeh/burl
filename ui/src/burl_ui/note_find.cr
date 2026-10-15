module Burl
  module UI
    # Ctrl+F in the open note (plan 410 slice 2, frames F1-F4, F8, F9):
    # the query model, raylib-free and `App`-free so it is specced directly
    # (`note_find_spec.cr`) on the pattern `find.cr` set for the tree's
    # find.
    #
    # Every view searches a *text* -- the characters a person can see --
    # paired with the source offset each character came from, so a match
    # found in what is drawn is painted, stepped to and revealed through
    # the source offsets the rest of the pane already speaks:
    #
    # - the reading view searches what it draws (Paul, 2026-10-14: "find
    #   searches only what is drawn"): markup the renderer consumed is not
    #   in the text, so `**bold**` is found as `bold`;
    # - the source view searches the buffer as written, markup included
    #   (frame F2), less a bound link's id, which no view draws (F9).
    #
    # A newline is a hard break in both: no match runs from one source
    # line into the next.
    module NoteFind
      # A searchable text and, per character, the source offset it was
      # read from (-1 for a break this module inserted).
      record Text, chars : Array(Char), offsets : Array(Int32)

      # One match, as source offsets `from...to`.
      alias Match = {Int32, Int32}

      # **The case rule, in one place.** Insensitive unless the bar's Aa
      # toggle asks otherwise (Paul, 2026-10-14, plan 410); every comparison
      # goes through this.
      # Per character, so a fold never changes a text's length and the
      # offsets above stay aligned (`Char#downcase` is the simple mapping).
      def self.fold(c : Char, case_sensitive : Bool) : Char
        case_sensitive ? c : c.downcase
      end

      # What the reading view draws, from the source and the set of source
      # offsets its spans drew (`StyledSpan#src`). A drawn character is
      # kept; an undrawn space or tab is kept as a space, so a phrase the
      # renderer wrapped or whose markup it consumed still reads as
      # written; an undrawn newline is a break; anything else undrawn (the
      # `**` of bold, a link's brackets) is dropped.
      def self.drawn_text(source : String, drawn : Set(Int32)) : Text
        chars = [] of Char
        offsets = [] of Int32
        source.each_char_with_index do |c, i|
          if drawn.includes?(i)
            chars << c
            offsets << i
          elsif c == '\n'
            chars << '\n'
            offsets << -1
          elsif c == ' ' || c == '\t'
            chars << ' '
            offsets << i
          end
        end
        Text.new(chars, offsets)
      end

      # What the source view draws: each line as it is shown (a bound
      # link's id gone, `BodyDisplay.visible`) with the source offset of
      # each of its characters, lines joined by a break.
      def self.lines_text(lines : Array({String, Array(Int32)})) : Text
        chars = [] of Char
        offsets = [] of Int32
        lines.each_with_index do |(text, offs), n|
          if n > 0
            chars << '\n'
            offsets << -1
          end
          text.each_char_with_index do |c, i|
            chars << c
            offsets << (offs[i]? || -1)
          end
        end
        Text.new(chars, offsets)
      end

      # Every match of `query` in `text`, left to right and not
      # overlapping, as source ranges: from the first character's offset to
      # one past the last's. Empty for an empty query, and for a query
      # containing a newline, which no line can hold.
      def self.matches(text : Text, query : String, case_sensitive : Bool) : Array(Match)
        found = [] of Match
        q = query.chars.map { |c| fold(c, case_sensitive) }
        return found if q.empty? || q.includes?('\n')
        hay = text.chars.map { |c| fold(c, case_sensitive) }
        i = 0
        while i + q.size <= hay.size
          if (0...q.size).all? { |k| hay[i + k] == q[k] }
            from, last = text.offsets[i], text.offsets[i + q.size - 1]
            found << {from, last + 1} if from >= 0 && last >= 0
            i += q.size
          else
            i += 1
          end
        end
        found
      end

      # Enter and Shift+Enter: the next or previous match, wrapping at the
      # ends (frame F1: "wrapping at the ends").
      def self.step(current : Int32, count : Int32, delta : Int32) : Int32
        return 0 if count <= 0
        (current + delta) % count
      end

      # The count beside the field: `1 of 2`; `no matches` once a query has
      # found nothing (F3); nothing before one is typed.
      def self.label(query : String, count : Int32, current : Int32) : String
        return "" if query.empty?
        return "no matches" if count.zero?
        "#{current + 1} of #{count}"
      end

      # The match to make current after the query changed: the first one at
      # or after where the reader is (`from`), else the first.
      def self.first_from(matches : Array(Match), from : Int32) : Int32
        matches.index { |m| m[0] >= from } || 0
      end
    end
  end
end
