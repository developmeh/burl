require "./app"
require "./to_accept_face"
require "./shown_line"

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
    # - The list is read off the frame when the popup asks for it, and
    #   again after the notebook is refreshed or the popup opens again,
    #   never per frame and never while the popup is closed. Until a read
    #   lands the tab shows the last one and says it is looking.
    # - Not now, at a row's right end, puts the row off on this computer
    #   until what it asks for changes (`Burl::ToAccept::NotNow`). It
    #   writes burl's state folder, never the notebook, and is no accept.
    #   Its place is apart from the row's own, so a press on the row never
    #   puts it off. Show them, in the foot, lists the rows put off until
    #   the popup opens again.
    @[Part("window")]
    class App
      TO_ACCEPT_JOB = "to-accept"

      # What the last read found: the whole list, and what of it is shown.
      # Nil until a read of this notebook has landed.
      @to_accept : {Burl::ToAccept::List, Burl::ToAccept::Visible}? = nil
      # Counts each time the notebook may have moved under the list.
      @to_accept_turn = 0_i64
      # The turn the list was asked at; it is the notebook's as it is now
      # only while this is `@to_accept_turn`.
      @to_accept_read_at : Int64? = nil
      # Show them was pressed in this opening of the popup.
      @to_accept_all = false
      # The last read failed: the list stays as it was, and the read is asked
      # for again by itself, no sooner than `@to_accept_retry_at`.
      @to_accept_unread = false
      @to_accept_retry_at = 0.0
      TO_ACCEPT_RETRY_SECONDS = 1.0
      # The last Not now could not be written, said in the foot.
      @to_accept_failed = false
      # Where a read that failed is said, once per failure: stderr.
      class_property to_accept_log : IO = STDERR

      def to_accept_list : Burl::ToAccept::List
        state = to_accept_state
        return App.to_accept_nothing[0] unless state
        full, seen = state
        @to_accept_all ? full : seen.list
      end

      # How many rows wait, as the last read found; nil before the first.
      def to_accept_count : Int32?
        to_accept_state ? to_accept_list.count : nil
      end

      # Whether a read is out: no list yet, or the one shown was read
      # before the notebook last moved. The tab says so while it is.
      def to_accept_looking? : Bool
        to_accept_state.nil? || @to_accept_read_at != @to_accept_turn
      end

      # How many rows are put off and not shown.
      def to_accept_put_off : Int32
        state = to_accept_state
        state && !@to_accept_all ? state[1].hidden.size : 0
      end

      # The list as last read. Asking for it starts nothing: the popup's
      # draw, a press on the tab and a Not now ask for a read (`#to_accept_ask!`).
      private def to_accept_state : {Burl::ToAccept::List, Burl::ToAccept::Visible}?
        @to_accept
      end

      # The notebook may have moved: the list stays until a new read lands.
      private def forget_to_accept! : Nil
        @to_accept_turn += 1
      end

      # Another notebook is open: its list is not this one's.
      private def drop_to_accept! : Nil
        # The To accept page is the other notebook's too (REVIEW 3101).
        accept_page_other_notebook!
        @to_accept = nil
        @to_accept_read_at = nil
        @to_accept_unread = false
        @to_accept_turn += 1
      end

      private def to_accept_opened! : Nil
        forget_to_accept!
        @to_accept_all = false
        @to_accept_failed = false
      end

      private def to_accept_store : Burl::ToAccept::NotNow
        Burl::ToAccept::NotNow.new
      end

      # Starts a read, off the frame, unless the list shown is current or a
      # read is already out; that one's landing asks again when the notebook
      # moved meanwhile. Between 30 and 90 ms on a notebook of 3,070 notes
      # (measured 2026-12-28, file cache warm), so not work for a frame. A
      # notebook in memory has no file to open a second handle on and is
      # read here.
      #
      # The notes that carry guidance are the window's own set, brought up
      # to date first, since the tab can be asked before the frame that makes
      # it; which of them wait is asked in the read, by the text each holds.
      private def to_accept_ask! : Nil
        return if @to_accept && @to_accept_read_at == @to_accept_turn
        return if @jobs.busy?(TO_ACCEPT_JOB)
        return if @to_accept_unread && elapsed < @to_accept_retry_at
        refresh_guidance_marks_if_moved!
        db, turn, guided, today, store = @db, @to_accept_turn, @guided_notes.dup, schedule_today, to_accept_store
        book = db.notebook_id
        # A read asked again after one that failed says nothing more of it.
        said = @to_accept_unread
        if db.in_memory?
          read = App.to_accept_read_guarded(said) { App.to_accept_read(db.db, guided, today, book, store) }
          return to_accept_landed!(db, turn, read)
        end
        path = db.path
        @jobs.submit(TO_ACCEPT_JOB) do
          read = App.to_accept_job(path, guided, today, book, store, said)
          -> { to_accept_landed!(db, turn, read) }
        end
      rescue ex
        # A read that could not be started is a read that failed: said once,
        # and asked again by itself after its second.
        App.to_accept_log.puts "burl: what waits for an accept could not be asked for: #{ex.class}" unless @to_accept_unread
        @to_accept_unread = true
        @to_accept_retry_at = elapsed + TO_ACCEPT_RETRY_SECONDS
      end

      # The work, off the frame, on a read-only handle of its own (ADR-0050
      # B). A class method, so it cannot reach an `App` ivar by accident:
      # what it reads is the file, and the values copied in when it was
      # asked. Nil when the read failed, which is said once in the log.
      def self.to_accept_job(path : String, guided : Set(Int64), today : String, book : String,
                             store : Burl::ToAccept::NotNow,
                             said : Bool = false) : {Burl::ToAccept::List, Burl::ToAccept::Visible}?
        to_accept_read_guarded(said) do
          reader = Burl::Database.open_reader(path)
          begin
            to_accept_read(reader.db, guided, today, book, store)
          ensure
            reader.close
          end
        end
      end

      def self.to_accept_read_guarded(said : Bool = false, &) : {Burl::ToAccept::List, Burl::ToAccept::Visible}?
        yield
      rescue ex
        App.to_accept_log.puts "burl: what waits for an accept could not be listed: #{ex.class}" unless said
        nil
      end

      # One read: the notes of `guided` whose guidance waits, by the text
      # each holds, the recipes and the dated lines, and which rows are put
      # off in `book` under the name they have now.
      def self.to_accept_read(db, guided : Set(Int64), today : String, book : String,
                              store : Burl::ToAccept::NotNow) : {Burl::ToAccept::List, Burl::ToAccept::Visible}
        notes = Burl::Notes.new(db)
        acceptance = Burl::Recipe::Acceptance.new(db, notes)
        guidance = Burl::Guidance.new(db)
        waiting = Burl::ToAccept.unaccepted_guidance(notes, guidance, guided)
        full = Burl::ToAccept.read(notes, waiting, acceptance, today, ShownLine::DRAWS)
        seen = Burl::ToAccept.visible(full, store, book) do |row|
          Burl::ToAccept.key(row, notes, guidance, acceptance)
        end
        {full, seen}
      end

      # A list that says nothing waits.
      def self.to_accept_nothing : {Burl::ToAccept::List, Burl::ToAccept::Visible}
        none = [] of Burl::ToAccept::Row
        empty = Burl::ToAccept::List.new(none, none, none)
        {empty, Burl::ToAccept::Visible.new(empty, none, [] of Burl::ToAccept::NotNow::Entry)}
      end

      # On the frame. An answer for a notebook that is no longer the open
      # one is dropped, and so is one asked no later than the list shown.
      # A read that failed changes nothing that is shown: the list and the
      # File menu's row stay as they were, the tab says so when it has no
      # list yet, and the read is asked for again by itself. When the
      # notebook moved while the read was out and the
      # popup is open, the next read is asked for at once.
      private def to_accept_landed!(db : Burl::Database, turn : Int64,
                                    read : {Burl::ToAccept::List, Burl::ToAccept::Visible}?) : Nil
        return unless db.same?(@db)
        shown = @to_accept_read_at
        return if @to_accept && shown && turn <= shown
        unless read
          @to_accept_unread = true
          @to_accept_retry_at = elapsed + TO_ACCEPT_RETRY_SECONDS
          return
        end
        @to_accept_unread = false
        @to_accept = read
        @to_accept_read_at = turn
        to_accept_ask! if @mode == Mode::Bell
      end

      # The tab's lines as the manifest names them: its rows, or the one
      # line it says while a read is out and it has no row.
      private def to_accept_row_words : Array(String)
        items = to_accept_items
        return ToAcceptFace::UNREAD.to_a if to_accept_unread?
        return [ToAcceptFace::LOOKING] if items.empty? && to_accept_looking?
        items.map { |item| item.kind.row? ? "#{item.text} #{item.word}".rstrip : item.text }
      end

      # Whether the tab has no list and its last read failed: it says so,
      # where it would say that it is looking.
      private def to_accept_unread? : Bool
        @to_accept.nil? && @to_accept_unread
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
      # same write. The row leaves the list shown at once, and the list is
      # asked for again. A row that is no longer listed is not put off, and
      # neither is another in its place; whatever goes wrong puts nothing
      # off and says so.
      def to_accept_not_now!(carried : Int64) : Nil
        # While a newer read is out, the row may name a text that has changed.
        return if to_accept_looking?
        state = @to_accept || return
        row = ToAcceptFace.rows(to_accept_list).find { |one| to_accept_press_of(one) == carried } || return
        acceptance = Burl::Recipe::Acceptance.new(@db.db, @notes)
        key = Burl::ToAccept.key(row, @notes, Burl::Guidance.new(@db.db), acceptance) || return
        entry = Burl::ToAccept::NotNow::Entry.new(@db.notebook_id, row.stable_id, row.kind, key)
        @to_accept_failed = !to_accept_store.put!(entry, drop: state[1].stale)
        @to_accept = to_accept_less(state, row) unless @to_accept_failed
        forget_to_accept!
        to_accept_ask!
      rescue
        @to_accept_failed = true
      end

      # `state` with `row` among the rows put off and no longer shown.
      private def to_accept_less(state : {Burl::ToAccept::List, Burl::ToAccept::Visible},
                                 row : Burl::ToAccept::Row) : {Burl::ToAccept::List, Burl::ToAccept::Visible}
        full, seen = state
        list = seen.list
        shown = Burl::ToAccept::List.new(list.guidance.reject(&.==(row)), list.recipes.reject(&.==(row)), list.lines.reject(&.==(row)))
        hidden = seen.hidden.includes?(row) ? seen.hidden : seen.hidden + [row]
        {full, Burl::ToAccept::Visible.new(shown, hidden, seen.stale)}
      end

      private def to_accept_hide_put_off! : Nil
        @to_accept_all = false
      end

      # The list held, without `row`, until the next read lands.
      private def to_accept_take_off!(row : Burl::ToAccept::Row) : Nil
        @to_accept.try { |state| @to_accept = to_accept_less(state, row) }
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

      # How many texts the To accept page would list from what is shown:
      # the guidance and recipe rows. The link to the page has a line only
      # while there is one (REVIEW 3101).
      def to_accept_page_count : Int32
        list = to_accept_list
        list.guidance.size + list.recipes.size
      end

      private def to_accept_link_h : Int32
        to_accept_page_count.zero? ? 0 : ToAcceptFace::LINK_H
      end

      private def to_accept_popup_h : Int32
        put_off = to_accept_put_off > 0 ? ToAcceptFace::PUT_OFF_H : 0
        TO_ACCEPT_TOP + ToAcceptFace.height(to_accept_items) + to_accept_hint_h + to_accept_link_h + put_off + TO_ACCEPT_FOOT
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
        if to_accept_link_h > 0
          targets << {BellTarget::OpenToAccept,
                      {x + 10, bottom + to_accept_hint_h, ToAcceptFace::LINK_W, ToAcceptFace::LINK_H}, nil.as(Int64?)}
        end
        if to_accept_put_off > 0
          targets << {BellTarget::ShowPutOff,
                      {x + w - 10 - ToAcceptFace::SHOW_W, bottom + to_accept_hint_h + to_accept_link_h, ToAcceptFace::SHOW_W, ToAcceptFace::PUT_OFF_H}, nil.as(Int64?)}
        end
        targets
      end

      private def draw_bell_to_accept(x : Int32, y : Int32, w : Int32) : Nil
        if to_accept_looking?
          looking_w = measure_text(ToAcceptFace::LOOKING, BELL_FONT)
          bell_text(ToAcceptFace::LOOKING, x + w - 10 - looking_w, y + 40, BELL_FONT, Chrome.hint)
        end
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
        link_h = to_accept_link_h
        if link_h > 0
          bell_text(ToAcceptFace.read_and_accept(to_accept_page_count), x + 10, bottom + hint_h + 13, BELL_FONT, Palette.link)
        end
        put_off = to_accept_put_off
        return if put_off.zero?
        bell_text(ToAcceptFace.put_off(put_off), x + 10, bottom + hint_h + link_h + 13, BELL_FONT, Chrome.hint)
        show_w = measure_text(ToAcceptFace::SHOW, BELL_FONT)
        bell_text(ToAcceptFace::SHOW, x + w - 10 - show_w, bottom + hint_h + link_h + 13, BELL_FONT, Palette.link)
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
