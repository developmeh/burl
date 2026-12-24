require "./app"
require "./to_accept_face"

module Burl
  module UI
    # The bell's To accept tab (REVIEW 3022, frame ta-01): what waits for
    # an accept on this computer, listed under three headings.
    #
    # - Nothing here accepts. A row opens its note, and the accept is the
    #   note's own, with its text on screen.
    # - A row is the note's title, cleaned and cut by `Burl::ToAccept`,
    #   and one word of burl's. No other text of the notebook is drawn.
    # - The footer's bell has no number for this tab and is not lit by it;
    #   `Bell::Summary` does not know of it.
    # - The list is read when the popup asks for it and kept until the
    #   notebook is refreshed or the popup opens again, never per frame
    #   and never while the popup is closed.
    class App
      @to_accept : Burl::ToAccept::List? = nil

      def to_accept_list : Burl::ToAccept::List
        @to_accept ||= read_to_accept
      end

      def to_accept_count : Int32
        to_accept_list.count
      end

      private def forget_to_accept! : Nil
        @to_accept = nil
      end

      # A read that is refused lists nothing, as the bell's counts keep
      # their last answer: the list is a way to find notes, not a gate.
      private def read_to_accept : Burl::ToAccept::List
        acceptance = Burl::Recipe::Acceptance.new(@db.db, @notes)
        Burl::ToAccept.read(@notes, @unaccepted_notes, acceptance, schedule_today)
      rescue SQLite3::Exception
        none = [] of Burl::ToAccept::Row
        Burl::ToAccept::List.new(none, none, none)
      end

      private def to_accept_items : Array(ToAcceptFace::Item)
        ToAcceptFace.items(to_accept_list)
      end

      # Under the count line and its rule, as the other tabs' rows are.
      TO_ACCEPT_TOP  = 54
      TO_ACCEPT_HINT = 24
      TO_ACCEPT_FOOT = 40

      private def to_accept_popup_h : Int32
        TO_ACCEPT_TOP + ToAcceptFace.height(to_accept_items) + TO_ACCEPT_HINT + TO_ACCEPT_FOOT
      end

      # Each item with the top of its band, the draw's and the press's one
      # placement.
      private def to_accept_places(y : Int32) : Array({ToAcceptFace::Item, Int32})
        top = y + TO_ACCEPT_TOP
        to_accept_items.map do |item|
          place = {item, top}
          top += item.height
          place
        end
      end

      # A row's band opens its note; a heading and the count of what is
      # not drawn are not targets.
      private def to_accept_targets(x : Int32, y : Int32, w : Int32) : Array({BellTarget, Tuple(Int32, Int32, Int32, Int32), Int64?})
        to_accept_places(y).compact_map do |(item, top)|
          item.open.try { |id| {BellTarget::Row, {x + 5, top, w - 10, ToAcceptFace::ROW_H}, id.as(Int64?)} }
        end
      end

      private def draw_bell_to_accept(x : Int32, y : Int32, w : Int32) : Nil
        bottom = y + TO_ACCEPT_TOP
        to_accept_places(y).each do |(item, top)|
          bottom = top + item.height
          case item.kind
          in .heading?
            bell_text(item.text, x + 10, top + 17, 10, Chrome.hint)
          in .more?
            bell_text(item.text, x + 20, top + 14, BELL_FONT, Chrome.hint)
          in .row?
            word_w = item.word.empty? ? 0 : measure_text(item.word, BELL_FONT) + 12
            room = w - 30 - word_w
            bell_text(Footer.truncate(item.text, room) { |s| measure_text(s, 13) }, x + 20, top + 14, 13, Palette.link)
            bell_text(item.word, x + w - 10 - (word_w - 12), top + 14, BELL_FONT, Chrome.hint) unless item.word.empty?
          end
        end
        hint = Footer.truncate(ToAcceptFace::HINT, w - 20) { |s| measure_text(s, BELL_FONT) }
        bell_text(hint, x + 10, bottom + 16, BELL_FONT, Chrome.hint)
      end
    end
  end
end
