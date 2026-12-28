require "burl-backend/burl"
require "./fonts_charset"

module Burl
  module UI
    # A line of a notebook's text as the window shows it where a person
    # reads the text before accepting it.
    #
    # The guidance box draws the line as written (`.drawn`): a character the
    # window's font has no glyph for, and a control, format or separator
    # character other than a tab, is drawn as `?`. A line with one of those
    # is marked (`.marked?`): the window says `HIDDEN` at its end.
    #
    # The To accept page takes the line with the words already at its end
    # (`.of`).
    module ShownLine
      HIDDEN = Burl::ToAccept::PageRead::HIDDEN

      # Control, format, line separator and paragraph separator characters,
      # the tab apart.
      UNSEEN = /(?!\t)[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/

      DRAWS = ->(char : Char) { Fonts.draws?(char) }

      # The line as the To accept page shows it.
      def self.of(line : String) : String
        Burl::ToAccept::PageRead.clean(line, DRAWS)
      end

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
