require "burl-backend/burl"

module Burl
  module UI
    # The bell's To accept tab, as words and rows (REVIEW 3022, frames
    # ta-01 and ta-02): what waits for an accept on this computer, under
    # three headings. Every word but a note's title is burl's, and the
    # title comes cleaned and cut from `Burl::ToAccept`. Nothing here
    # accepts: a row opens its note.
    module ToAcceptFace
      # The most rows the popup draws; the rest are counted in one line.
      ROWS = 12

      GUIDANCE = "GUIDANCE"
      RECIPES  = "RECIPES THAT START BY THEMSELVES"
      LINES    = "DATED TODO LINES"
      EMPTY    = "Nothing waits for your accept on this computer."
      # Said while a read of what waits is out.
      LOOKING = "Looking..."
      # In place of rows when the list could not be read at all, a line each.
      UNREAD  = {"burl could not read what waits for your accept.", "It is trying again."}
      HINT    = "A row opens its note. You accept there, with the text on screen."
      NOT_NOW = "Not now"
      SHOW    = "Show them"
      FAILED  = "Not put off: burl could not write its state folder."

      # The width kept for Not now at a row's right end, and for Show them
      # in the foot: fixed, so the press and the draw agree without a font.
      NOT_NOW_W = 62
      SHOW_W    = 70
      PUT_OFF_H = 18
      # The link to the To accept page, under the hint: a line of its own,
      # and the width kept for it, fixed as Not now's is.
      LINK_H =  18
      LINK_W = 170

      HEADING_H = 24
      ROW_H     = 19
      MORE_H    = 19

      enum Kind
        Heading
        Row
        More
      end

      # `open` is the note a press on a row shows; nil on a heading and on
      # the count of what is not drawn.
      record Item, kind : Kind, text : String, word : String = "", open : Int64? = nil do
        def height : Int32
          case kind
          in .heading? then HEADING_H
          in .row?     then ROW_H
          in .more?    then MORE_H
          end
        end
      end

      # `waiting` is nil before the first read: no number then.
      def self.label(waiting : Int32?) : String
        waiting.nil? || waiting.zero? ? "To accept" : "To accept #{waiting}"
      end

      def self.line(waiting : Int32) : String
        return EMPTY if waiting.zero?
        waiting == 1 ? "1 waits for your accept on this computer" : "#{waiting} wait for your accept on this computer"
      end

      # The foot, while rows are put off: when one comes back.
      def self.put_off(count : Int32) : String
        count == 1 ? "1 put off until its text changes." : "#{count} put off until their text changes."
      end

      # The link to the To accept page, and the File menu's row: how many
      # texts the page lists (REVIEW 3101).
      def self.read_and_accept(count : Int32) : String
        "Read and accept (#{count})..."
      end

      # The rows the tab draws, in the order it draws them.
      def self.rows(list : Burl::ToAccept::List, cap : Int32 = ROWS) : Array(Burl::ToAccept::Row)
        (list.guidance + list.recipes + list.lines).first(cap)
      end

      def self.more(count : Int32) : String
        "and #{count} more"
      end

      # The tab's lines, top to bottom: a heading over each kind that has
      # rows, in the list's order, `cap` rows at most, then how many more.
      def self.items(list : Burl::ToAccept::List, cap : Int32 = ROWS) : Array(Item)
        items = [] of Item
        room = cap
        { {GUIDANCE, list.guidance}, {RECIPES, list.recipes}, {LINES, list.lines} }.each do |(heading, rows)|
          next if rows.empty? || room <= 0
          items << Item.new(Kind::Heading, heading)
          rows.first(room).each { |row| items << Item.new(Kind::Row, row.title, row.word, row.open) }
          room -= rows.size
        end
        hidden = list.count - items.count(&.kind.row?)
        items << Item.new(Kind::More, more(hidden)) if hidden > 0
        items
      end

      def self.height(items : Array(Item)) : Int32
        items.sum(&.height)
      end
    end
  end
end
