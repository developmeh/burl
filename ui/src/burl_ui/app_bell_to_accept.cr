require "./app"
require "./to_accept_face"

module Burl
  module UI
    # The bell's To accept tab (REVIEW 3022, frames ta-01 and ta-02): what
    # waits for an accept on this computer, listed under three headings.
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
    # - Not now, at a row's right end, puts the row off on this computer
    #   until what it asks for changes (`Burl::ToAccept::NotNow`). It
    #   writes burl's state folder, never the notebook, and is no accept.
    #   Its place is apart from the row's own, so a press on the row never
    #   puts it off. Show them, in the foot, lists the rows put off until
    #   the popup opens again.
    class App
      # The whole list, and what of it is shown.
      @to_accept : {Burl::ToAccept::List, Burl::ToAccept::Visible}? = nil
      # Show them was pressed in this opening of the popup.
      @to_accept_all = false
      # The last Not now could not be written, said in the foot.
      @to_accept_failed = false

      def to_accept_list : Burl::ToAccept::List
        full, seen = to_accept_state
        @to_accept_all ? full : seen.list
      end

      def to_accept_count : Int32
        to_accept_list.count
      end

      # How many rows are put off and not shown.
      def to_accept_put_off : Int32
        @to_accept_all ? 0 : to_accept_state[1].hidden.size
      end

      private def to_accept_state : {Burl::ToAccept::List, Burl::ToAccept::Visible}
        @to_accept ||= read_to_accept
      end

      private def forget_to_accept! : Nil
        @to_accept = nil
      end

      private def to_accept_opened! : Nil
        forget_to_accept!
        @to_accept_all = false
        @to_accept_failed = false
      end

      private def to_accept_store : Burl::ToAccept::NotNow
        Burl::ToAccept::NotNow.new
      end

      # Whatever goes wrong while reading lists nothing and says so once
      # in the log: the list is a way to find notes, not a gate, and it is
      # read from the popup's draw.
      #
      # The notes that carry guidance are the window's own set, brought up
      # to date first, since the tab can be asked before the frame that makes
      # it; which of them wait is asked here by the text each holds.
      private def read_to_accept : {Burl::ToAccept::List, Burl::ToAccept::Visible}
        refresh_guidance_marks_if_moved!
        acceptance = Burl::Recipe::Acceptance.new(@db.db, @notes)
        guidance = Burl::Guidance.new(@db.db)
        waiting = Burl::ToAccept.unaccepted_guidance(@notes, guidance, @guided_notes)
        full = Burl::ToAccept.read(@notes, waiting, acceptance, schedule_today)
        seen = Burl::ToAccept.visible(full, to_accept_store, @db.notebook_id) do |row|
          Burl::ToAccept.key(row, @notes, guidance, acceptance)
        end
        {full, seen}
      rescue ex
        STDERR.puts "burl: what waits for an accept could not be listed: #{ex.class}"
        none = [] of Burl::ToAccept::Row
        empty = Burl::ToAccept::List.new(none, none, none)
        {empty, Burl::ToAccept::Visible.new(empty, none, [] of Burl::ToAccept::NotNow::Entry)}
      end

      private def to_accept_items : Array(ToAcceptFace::Item)
        ToAcceptFace.items(to_accept_list)
      end

      # What a Not now target carries: its row, as the note and the kind.
      private def to_accept_press_of(row : Burl::ToAccept::Row) : Int64
        row.note * 4 + row.kind.value
      end

      # Not now on the row a target carried: the row is put off under the
      # name it has now, and entries whose rows changed since go with the
      # same write. The list is read again for the next draw. A row that is
      # no longer listed is not put off, and neither is another in its
      # place; whatever goes wrong puts nothing off and says so.
      def to_accept_not_now!(carried : Int64) : Nil
        row = ToAcceptFace.rows(to_accept_list).find { |one| to_accept_press_of(one) == carried } || return
        acceptance = Burl::Recipe::Acceptance.new(@db.db, @notes)
        key = Burl::ToAccept.key(row, @notes, Burl::Guidance.new(@db.db), acceptance) || return
        entry = Burl::ToAccept::NotNow::Entry.new(@db.notebook_id, row.stable_id, row.kind, key)
        @to_accept_failed = !to_accept_store.put!(entry, drop: to_accept_state[1].stale)
        forget_to_accept!
      rescue
        @to_accept_failed = true
      end

      def to_accept_show_put_off! : Nil
        @to_accept_all = true
      end

      # Under the count line and its rule, as the other tabs' rows are.
      TO_ACCEPT_TOP  = 54
      TO_ACCEPT_HINT = 24
      TO_ACCEPT_FOOT = 40

      # The hint speaks of a row, so it has a line only while one is drawn.
      private def to_accept_hint_h : Int32
        ToAcceptFace.rows(to_accept_list).empty? ? 0 : TO_ACCEPT_HINT
      end

      private def to_accept_popup_h : Int32
        put_off = to_accept_put_off > 0 ? ToAcceptFace::PUT_OFF_H : 0
        TO_ACCEPT_TOP + ToAcceptFace.height(to_accept_items) + to_accept_hint_h + put_off + TO_ACCEPT_FOOT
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

      # A row's band opens its note and its right end is Not now, the two
      # apart by a gap that is neither; a heading and the count of what is
      # not drawn are not targets. Show them is in the foot while rows are
      # put off.
      private def to_accept_targets(x : Int32, y : Int32, w : Int32) : Array({BellTarget, Tuple(Int32, Int32, Int32, Int32), Int64?})
        targets = [] of {BellTarget, Tuple(Int32, Int32, Int32, Int32), Int64?}
        rows = ToAcceptFace.rows(to_accept_list)
        index = 0
        bottom = y + TO_ACCEPT_TOP
        to_accept_places(y).each do |(item, top)|
          bottom = top + item.height
          id = item.open || next
          button_x = x + w - 10 - ToAcceptFace::NOT_NOW_W
          targets << {BellTarget::Row, {x + 5, top, button_x - 8 - (x + 5), ToAcceptFace::ROW_H}, id.as(Int64?)}
          carried = rows[index]?.try { |row| to_accept_press_of(row) }
          targets << {BellTarget::NotNow, {button_x, top + 1, ToAcceptFace::NOT_NOW_W, ToAcceptFace::ROW_H - 2}, carried}
          index += 1
        end
        if to_accept_put_off > 0
          targets << {BellTarget::ShowPutOff,
                      {x + w - 10 - ToAcceptFace::SHOW_W, bottom + to_accept_hint_h, ToAcceptFace::SHOW_W, ToAcceptFace::PUT_OFF_H}, nil.as(Int64?)}
        end
        targets
      end

      private def draw_bell_to_accept(x : Int32, y : Int32, w : Int32) : Nil
        px, py = @body_pointer_pinned || {Raylib.get_mouse_x, Raylib.get_mouse_y}
        bottom = y + TO_ACCEPT_TOP
        to_accept_places(y).each do |(item, top)|
          bottom = top + item.height
          case item.kind
          in .heading?
            bell_text(item.text, x + 10, top + 17, 10, Chrome.hint)
          in .more?
            bell_text(item.text, x + 20, top + 14, BELL_FONT, Chrome.hint)
          in .row?
            under = px >= x + 5 && px < x + w - 5 && py >= top && py < top + ToAcceptFace::ROW_H
            draw_to_accept_row(item, x, top, w, under)
          end
        end
        hint_h = to_accept_hint_h
        hint = @to_accept_failed ? ToAcceptFace::FAILED : ToAcceptFace::HINT
        hint = Footer.truncate(hint, w - 20) { |s| measure_text(s, BELL_FONT) }
        bell_text(hint, x + 10, bottom + 16, BELL_FONT, @to_accept_failed ? Chrome.error : Chrome.hint) if hint_h > 0
        put_off = to_accept_put_off
        return if put_off.zero?
        bell_text(ToAcceptFace.put_off(put_off), x + 10, bottom + hint_h + 13, BELL_FONT, Chrome.hint)
        show_w = measure_text(ToAcceptFace::SHOW, BELL_FONT)
        bell_text(ToAcceptFace::SHOW, x + w - 10 - show_w, bottom + hint_h + 13, BELL_FONT, Palette.link)
      end

      # A row: its title, and at its right end burl's word, or Not now
      # while the pointer is on the row.
      private def draw_to_accept_row(item : ToAcceptFace::Item, x : Int32, top : Int32, w : Int32, under : Bool) : Nil
        button_x = x + w - 10 - ToAcceptFace::NOT_NOW_W
        Raylib.draw_rectangle(x + 5, top, w - 10, ToAcceptFace::ROW_H, cleared_band) if under
        room = button_x - 8 - (x + 20)
        bell_text(Footer.truncate(item.text, room) { |s| measure_text(s, 13) }, x + 20, top + 14, 13, Palette.link)
        if under
          draw_thin_outline(button_x, top + 1, ToAcceptFace::NOT_NOW_W, ToAcceptFace::ROW_H - 2, Palette.link)
          label_w = measure_text(ToAcceptFace::NOT_NOW, BELL_FONT)
          bell_text(ToAcceptFace::NOT_NOW, button_x + (ToAcceptFace::NOT_NOW_W - label_w) // 2, top + 13, BELL_FONT, Palette.link)
        elsif !item.word.empty?
          bell_text(item.word, x + w - 10 - measure_text(item.word, BELL_FONT), top + 14, BELL_FONT, Chrome.hint)
        end
      end
    end
  end
end
