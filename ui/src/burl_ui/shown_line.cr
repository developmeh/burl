require "burl-backend/burl"
require "./fonts_charset"

module Burl
  module UI
    # A line of a notebook's text as the window shows it where a person
    # reads the text before accepting it.
    #
    # The line is drawn as written (`.drawn`): a character the window's font
    # has no glyph for, and a control, format or separator character other
    # than a tab, is drawn as `?`. A line with one of those is marked
    # (`.marked?`): the window says `HIDDEN` at its end.
    #
    # The guidance box and the To accept page draw by the one rule, which is
    # `Burl::ToAccept::PageRead`'s with this window's font. The page takes
    # the line with the words already at its end (`.of`).
    module ShownLine
      HIDDEN = Burl::ToAccept::PageRead::HIDDEN

      DRAWS = ->(char : Char) { Fonts.draws?(char) }

      # The line as the To accept page shows it.
      def self.of(line : String) : String
        Burl::ToAccept::PageRead.clean(line, DRAWS)
      end

      # The line as it is drawn.
      def self.drawn(line : String) : String
        Burl::ToAccept::PageRead.drawn(line, DRAWS)
      end

      # Whether the line holds a character that is not drawn as it is.
      def self.marked?(line : String) : Bool
        Burl::ToAccept::PageRead.marked?(line, DRAWS)
      end
    end
  end
end
