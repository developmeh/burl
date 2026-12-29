require "./fonts_charset"

module Burl
  module UI
    # A line of a notebook's text as the window shows it where a person
    # reads the text before accepting it.
    #
    # The line is drawn as written. A character the window's font has no
    # glyph for, and a control, format or separator character other than a
    # tab, is drawn as `?`. A line with one of those is marked: the window
    # says `HIDDEN` at its end.
    module ShownLine
      HIDDEN = "(this line has characters burl cannot draw)"

      # Control, format, line separator and paragraph separator characters,
      # the tab apart.
      UNSEEN = /(?!\t)[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/

      # The line as it is drawn.
      def self.drawn(line : String) : String
        line.scrub.gsub { |char| draws?(char) ? char : '?' }
      end

      # Whether the line holds a character that is not drawn as it is.
      def self.marked?(line : String) : Bool
        whole = line.scrub
        whole != line || whole.each_char.any? { |char| !draws?(char) }
      end

      private def self.draws?(char : Char) : Bool
        char == '\t' || (Fonts.draws?(char) && !UNSEEN.matches?(char.to_s))
      end
    end
  end
end
