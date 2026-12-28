require "./app"
require "./app_bell_to_accept"
require "./to_accept_page_face"

module Burl
  module UI
    # The To accept page (REVIEW 3101, frames au-03 to au-07), in the main
    # pane where a note would be: every text that waits for an accept on
    # this computer, and one button that accepts them as they read here.
    #
    # - **Nothing opens it by itself.** It opens from the File menu's row
    #   and from the bell's To accept tab, and only on a press.
    # - **The button accepts what the page read, and nothing else.** Each
    #   text is read once, when the page opens, with what a press would
    #   accept for it (`Burl::ToAccept::PageRead`). The notebook is read
    #   again whenever it may have moved, off the frame. A text that reads
    #   differently then is marked and left out of the button until its
    #   row is opened, which shows the new text. A text that starts to
    #   wait while the page is open is not added. The press itself reads
    #   each text once more inside its write window
    #   (`Burl::ToAccept::Press`), and leaves out what differs.
    # - **No key presses the button.** Enter, Delete and Tab do nothing
    #   while the page is shown (`READ_CARET_SWALLOWS`), and the button has
    #   no chord.
    # - **Not a mode**, as the Updates view is not: the tree keeps its
    #   arrows, and a click in the tree, the selection moving, or Esc
    #   closes the page.
    # - A row's key is its note and kind (`#to_accept_press_of`), so the
    #   rows a person opened stay open when the list is read again.
    #
    # Every rectangle is computed, never kept from a draw, for the bell's
    # reason: a script's `click:` runs before the first frame.
    class App
      ACCEPT_PAGE_JOB = "to-accept-page"

      @accept_page_open = false
      # The texts as the page read them, nil until the first read lands.
      @accept_page : Burl::ToAccept::Page? = nil
      # The turn of `@to_accept_turn` the page was last compared at.
      @accept_page_turn : Int64? = nil
      # The next read may add rows: the first one, and after Show.
      @accept_page_adds = true
      @accept_page_opened = Set(Int64).new
      # Rows that read differently now, each with the text it has now, or
      # nil while that is not read yet.
      @accept_page_changed = {} of Int64 => Burl::ToAccept::Entry?
      # The first line of the list drawn, by the wheel.
      @accept_page_scroll = 0
      # What the last press or Not now said, and whether in the error ink.
      @accept_page_said : {String, Bool}? = nil
      # Counts each change of what the list draws, for `#accept_page_lines`.
      @accept_page_version = 0_i64
      @accept_page_lines : {Int64, Int32, Array(ToAcceptPageFace::Line)}? = nil

      enum AcceptPageTarget
        Row
        NotNow
        Show
        Accept
      end

      record AcceptPageHit, target : AcceptPageTarget, rect : Tuple(Int32, Int32, Int32, Int32), key : Int64? = nil

      def to_accept_page_shown? : Bool
        @accept_page_open
      end

      # --- opening and closing ---------------------------------------------

      def open_to_accept_page! : Nil
        close_bell!
        hide_reference!
        close_updates!
        @accept_page = nil
        @accept_page_turn = nil
        @accept_page_adds = true
        @accept_page_opened.clear
        @accept_page_changed.clear
        @accept_page_scroll = 0
        @accept_page_said = nil
        @accept_page_version += 1
        @to_accept_all = false
        @accept_page_open = true
        accept_page_ask!
      end

      def close_to_accept_page! : Nil
        @accept_page_open = false
      end

      # Esc, from the tree with nothing nearer to close. True when it closed
      # the page.
      def accept_page_escape! : Bool
        return false if !@accept_page_open || @mode != Mode::Tree || read_focus? || @search_open
        @accept_page_open = false
        true
      end

      # --- reading -----------------------------------------------------------

      # Whether a read is out: nothing read yet, or the notebook may have
      # moved since the page was last compared with it.
      def accept_page_looking? : Bool
        @accept_page.nil? || @accept_page_turn != @to_accept_turn
      end

      # Starts a read, off the frame, unless the page is current or a read
      # is already out. A notebook in memory is read here.
      private def accept_page_ask! : Nil
        return unless @accept_page_open && accept_page_looking?
        return if @jobs.busy?(ACCEPT_PAGE_JOB)
        refresh_guidance_marks_if_moved!
        db, turn, guided, today, store = @db, @to_accept_turn, @guided_notes.dup, schedule_today, to_accept_store
        # Whether this read may add rows goes with the read, so an earlier
        # one that lands after Show adds none and does not take Show back.
        adds = @accept_page_adds
        @accept_page_adds = false
        book, all = db.notebook_id, @to_accept_all
        if db.in_memory?
          read = App.accept_page_read_guarded { App.accept_page_read(db.db, guided, today, book, store, all) }
          return accept_page_landed!(db, turn, read, adds)
        end
        path = db.path
        @jobs.submit(ACCEPT_PAGE_JOB) do
          read = App.accept_page_read_guarded do
            reader = Burl::Database.open_reader(path)
            begin
              App.accept_page_read(reader.db, guided, today, book, store, all)
            ensure
              reader.close
            end
          end
          -> { accept_page_landed!(db, turn, read, adds) }
        end
      rescue ex
        STDERR.puts "burl: the texts to accept could not be asked for: #{ex.class}"
      end

      alias AcceptPageRead = { {Burl::ToAccept::List, Burl::ToAccept::Visible}, Burl::ToAccept::Page }

      def self.accept_page_read_guarded(&) : AcceptPageRead?
        yield
      rescue ex
        STDERR.puts "burl: the texts to accept could not be read: #{ex.class}"
        nil
      end

      # One read: the list as the bell's tab reads it, and the page for the
      # rows shown, with the rows put off when `all`.
      def self.accept_page_read(db, guided : Set(Int64), today : String, book : String,
                                store : Burl::ToAccept::NotNow, all : Bool) : AcceptPageRead
        state = to_accept_read(db, guided, today, book, store)
        full, seen = state
        page = Burl::ToAccept::PageRead.new(db, Burl::Notes.new(db), draws: ShownLine::DRAWS).read(all ? full : seen.list)
        {state, page}
      end

      # On the frame. The list is the bell's tab's too. The first read is
      # the page; a later one is compared with it (`#accept_page_merge`).
      # A read that failed leaves the page as it was and is asked again
      # when the notebook next moves.
      private def accept_page_landed!(db : Burl::Database, turn : Int64, read : AcceptPageRead?, adds : Bool) : Nil
        return unless db.same?(@db) && @accept_page_open
        @accept_page_turn = turn
        if read
          state, fresh = read
          to_accept_landed!(db, turn, state)
          @accept_page = accept_page_merge(@accept_page, fresh, adds)
        else
          @accept_page ||= Burl::ToAccept::Page.new([] of Burl::ToAccept::Entry, 0, 0)
          @accept_page_adds ||= adds
        end
        @accept_page_version += 1
        accept_page_clamp!
        accept_page_ask!
      end

      # `fresh` as the page keeps it. A text the page already has stays as
      # it was read, and is marked when it reads differently now; one that
      # no longer waits goes; one the page does not have is added only on
      # the first read and after Show.
      private def accept_page_merge(old : Burl::ToAccept::Page?, fresh : Burl::ToAccept::Page, adds : Bool) : Burl::ToAccept::Page
        held = {} of Int64 => Burl::ToAccept::Entry
        old.try(&.entries.each { |entry| held[to_accept_press_of(entry.row)] = entry })
        was = @accept_page_changed
        @accept_page_changed = {} of Int64 => Burl::ToAccept::Entry?
        entries = fresh.entries.compact_map do |now|
          key = to_accept_press_of(now.row)
          kept = held[key]?
          next (adds ? now : nil) unless kept
          @accept_page_changed[key] = now if kept.shown != now.shown || (was.has_key?(key) && was[key].nil?)
          kept
        end
        @accept_page_opened.select! { |key| entries.any? { |entry| to_accept_press_of(entry.row) == key } }
        Burl::ToAccept::Page.new(entries, fresh.removed, fresh.dated)
      end

      # --- what the page holds -----------------------------------------------

      private def accept_page_entries : Array(Burl::ToAccept::Entry)
        @accept_page.try(&.entries) || [] of Burl::ToAccept::Entry
      end

      # The texts the button accepts: those that read as the page read them.
      def accept_page_button_entries : Array(Burl::ToAccept::Entry)
        accept_page_entries.reject { |entry| @accept_page_changed.has_key?(to_accept_press_of(entry.row)) }
      end

      # The titles of the rows the button leaves out.
      def accept_page_left_titles : Array(String)
        accept_page_entries.select { |entry| @accept_page_changed.has_key?(to_accept_press_of(entry.row)) }.map(&.row.title)
      end

      def accept_page_banner : String?
        entries = accept_page_button_entries
        ToAcceptPageFace.banner(entries.count { |entry| !entry.about.known }, entries.size)
      end

      # The foot's line about rows put off, and its link, or nil.
      def accept_page_put_off : {String, String}?
        count = to_accept_put_off
        return nil if count.zero?
        words = accept_page_entries.empty? ? ToAcceptFace.put_off(count) : ToAcceptPageFace.put_off(count)
        {words, ToAcceptPageFace.show(count)}
      end

      def accept_page_also : String?
        page = @accept_page || return nil
        ToAcceptPageFace.also(page.removed, page.dated)
      end

      # --- presses -----------------------------------------------------------

      # A row: it opens or closes in place. Opening one that changed shows
      # the text it has now, which the button then counts again.
      def accept_page_toggle!(key : Int64) : Nil
        if @accept_page_changed.has_key?(key)
          now = @accept_page_changed[key] || return
          page = @accept_page || return
          entries = page.entries.map { |entry| to_accept_press_of(entry.row) == key ? now : entry }
          @accept_page = Burl::ToAccept::Page.new(entries, page.removed, page.dated)
          @accept_page_changed.delete(key)
          @accept_page_opened << key
        elsif !@accept_page_opened.delete(key)
          @accept_page_opened << key
        end
        @accept_page_version += 1
        accept_page_clamp!
      end

      # Not now on an opened row: the row is put off under the name it has
      # now, as the bell's tab does, and leaves the page. No accept.
      def accept_page_not_now!(key : Int64) : Nil
        page = @accept_page || return
        entry = page.entries.find { |one| to_accept_press_of(one.row) == key } || return
        row = entry.row
        acceptance = Burl::Recipe::Acceptance.new(@db.db, @notes)
        name = Burl::ToAccept.key(row, @notes, Burl::Guidance.new(@db.db), acceptance) || return
        put = Burl::ToAccept::NotNow::Entry.new(@db.notebook_id, row.stable_id, row.kind, name)
        stale = @to_accept.try(&.[1].stale) || [] of Burl::ToAccept::NotNow::Entry
        unless to_accept_store.put!(put, drop: stale)
          @accept_page_said = {ToAcceptFace::FAILED, true}
          return
        end
        @to_accept.try { |state| @to_accept = to_accept_less(state, row) }
        accept_page_drop!([key])
        forget_to_accept!
        accept_page_ask!
      rescue
        @accept_page_said = {ToAcceptFace::FAILED, true}
      end

      # Show: the rows put off join the list, for this opening of the page.
      def accept_page_show_put_off! : Nil
        @to_accept_all = true
        @accept_page_adds = true
        forget_to_accept!
        accept_page_ask!
      end

      private def accept_page_drop!(keys : Array(Int64)) : Nil
        page = @accept_page || return
        entries = page.entries.reject { |entry| keys.includes?(to_accept_press_of(entry.row)) }
        @accept_page = Burl::ToAccept::Page.new(entries, page.removed, page.dated)
        keys.each do |key|
          @accept_page_opened.delete(key)
          @accept_page_changed.delete(key)
        end
        @accept_page_version += 1
        accept_page_clamp!
      end

      # The button. Edits not yet saved are written first, so a text being
      # typed reads as it is. Every text the button counts goes to one
      # press, which writes them together or not at all and leaves out any
      # that no longer reads as the page read it. With no key, or a notebook
      # that cannot be written, nothing is accepted, the list stays, and
      # the page says why where the result would be.
      def accept_page_press! : Nil
        entries = accept_page_button_entries
        return if entries.empty?
        flush_body! if @body_autosaver.dirty?
        pressed = begin
          Burl::ToAccept::Press.new(@db.db, @notes).accept!(entries.map(&.shown))
        rescue ex : Burl::AcceptSignature::NoKey
          @accept_page_said = {ex.message || "Not accepted", true}
          return
        rescue ex : Burl::WriteRefused | Burl::Database::CheckpointBusy
          refuse_write!("accept these texts", cause: ex)
          @accept_page_said = {Footer.write_refused("accept these texts"), true}
          return
        end
        accept_page_pressed!(entries, pressed)
      end

      # After the write. A recipe that starts on a change is told of its
      # accept, so nothing starts for what changed before the press
      # (`#recipe_accept_triggered!`). What the page says is counted from
      # the notebook as it reads now.
      private def accept_page_pressed!(entries : Array(Burl::ToAccept::Entry), pressed : Burl::ToAccept::Pressed) : Nil
        refusing("accept these texts") do
          entries.each do |entry|
            recipe_accept_triggered!(entry.row.note) if entry.row.kind.recipe? && pressed.accepted.includes?(entry.row.note)
          end
        end
        @tail_autosaver.edited
        refresh_guidance_marks!
        accepted = entries.select { |entry| accept_page_accepted_now?(entry) }
        @accept_page_said = {ToAcceptPageFace.done(accepted.size, entries.size - accepted.size), false}
        accept_page_drop!(accepted.map { |entry| to_accept_press_of(entry.row) })
        (entries - accepted).each { |entry| @accept_page_changed[to_accept_press_of(entry.row)] ||= nil }
        @accept_page_scroll = 0
        forget_to_accept!
        accept_page_ask!
      end

      # Whether the notebook now holds this computer's accept of the text
      # the note has now.
      private def accept_page_accepted_now?(entry : Burl::ToAccept::Entry) : Bool
        row = entry.row
        if row.kind.recipe?
          Burl::Recipe::Acceptance.new(@db.db, @notes).accepted?(row.note)
        else
          guidance = Burl::Guidance.new(@db.db)
          hash = guidance.hash_for(row.note) || return false
          guidance.accepted?(row.stable_id, hash)
        end
      rescue
        false
      end

      # --- geometry ----------------------------------------------------------

      ACCEPT_PAGE_TITLE_DY  =  28
      ACCEPT_PAGE_INTRO_DY  =  52
      ACCEPT_PAGE_BAND_DY   =  84
      ACCEPT_PAGE_BAND_H    =  48
      ACCEPT_PAGE_LIST_DY   =  88
      ACCEPT_PAGE_FOOT_H    =  84
      ACCEPT_PAGE_BUTTON_W  = 160
      ACCEPT_PAGE_BUTTON_H  =  26
      ACCEPT_PAGE_TEXT_PX   =  13
      ACCEPT_PAGE_META_PX   =  13
      ACCEPT_PAGE_TEXT_X    =  30
      ACCEPT_PAGE_VERB_STEP =  14

      private def accept_page_right : Int32
        @body_pane_x + @body_pane_width - UPDATES_RIGHT
      end

      # The list's top: under the yellow band when there is one.
      private def accept_page_list_top : Int32
        top = virtual_header_top + ACCEPT_PAGE_LIST_DY
        accept_page_banner ? top + ACCEPT_PAGE_BAND_H + 6 : top
      end

      private def accept_page_list_bottom : Int32
        content_h - ACCEPT_PAGE_FOOT_H - 6
      end

      # The room an opened row's line has, at `indent` steps.
      private def accept_page_text_room(indent : Int32) : Int32
        accept_page_right - (body_text_x + ACCEPT_PAGE_TEXT_X + indent * ACCEPT_PAGE_VERB_STEP) - 8
      end

      # `text` in the pieces that fit `room`: broken at spaces, its indent
      # kept on every piece, and a word wider than the room broken where it
      # stops fitting, so every character of a line is on the page.
      private def accept_page_wrap(text : String, room : Int32) : Array(String)
        lead = text[0, text.size - text.lstrip.size]
        measure = ->(s : String) { measure_text(s, ACCEPT_PAGE_TEXT_PX) }
        inner = room - measure.call(lead)
        pieces = [] of String
        App.wrap_words(text.lstrip, inner) { |s| measure.call(s) }.each do |piece|
          while piece.size > 1 && measure.call(piece) > inner
            cut = (1..piece.size).find { |n| measure.call(piece[0, n]) > inner } || piece.size
            cut = {cut - 1, 1}.max
            pieces << lead + piece[0, cut]
            piece = piece[cut..]
          end
          pieces << lead + piece
        end
        pieces
      end

      # The list's lines, wrapped for the pane as it is. Kept until the
      # list or the pane's width changes: an opened text can be thousands
      # of lines.
      private def accept_page_lines : Array(ToAcceptPageFace::Line)
        room = accept_page_text_room(0)
        if (memo = @accept_page_lines) && memo[0] == @accept_page_version && memo[1] == room
          return memo[2]
        end
        entries = accept_page_entries
        opened = Set(Int32).new
        entries.each_with_index { |entry, i| opened << i if @accept_page_opened.includes?(to_accept_press_of(entry.row)) }
        lines = ToAcceptPageFace.lines(entries, opened) { |text, indent| accept_page_wrap(text, accept_page_text_room(indent)) }
        @accept_page_lines = {@accept_page_version, room, lines}
        lines
      end

      # The last value the scroll can have: the first line from which the
      # rest fits the list's room.
      private def accept_page_last_first : Int32
        lines = accept_page_lines
        room = accept_page_list_bottom - accept_page_list_top
        used = 0
        first = lines.size
        (lines.size - 1).downto(0) do |i|
          used += lines[i].height
          break if used > room
          first = i
        end
        {first, {lines.size - 1, 0}.max}.min
      end

      private def accept_page_clamp! : Nil
        @accept_page_scroll = @accept_page_scroll.clamp(0, accept_page_last_first)
      end

      # The lines on screen, from the scroll, each with its top.
      private def each_accept_page_line(& : ToAcceptPageFace::Line, Int32 ->) : Nil
        lines = accept_page_lines
        y = accept_page_list_top
        bottom = accept_page_list_bottom
        (@accept_page_scroll...lines.size).each do |i|
          line = lines[i]
          break if y + line.height > bottom
          yield line, y
          y += line.height
        end
      end

      private def accept_page_button_rect : Tuple(Int32, Int32, Int32, Int32)
        {accept_page_right - ACCEPT_PAGE_BUTTON_W, content_h - 42, ACCEPT_PAGE_BUTTON_W, ACCEPT_PAGE_BUTTON_H}
      end

      # Everything a press can land on, where the draw puts it.
      private def accept_page_targets : Array(AcceptPageHit)
        hits = [] of AcceptPageHit
        x = body_text_x
        right = accept_page_right
        entries = accept_page_entries
        each_accept_page_line do |line, y|
          key = line.entry.try { |i| entries[i]?.try { |entry| to_accept_press_of(entry.row) } } || next
          if line.kind.row?
            hits << AcceptPageHit.new(AcceptPageTarget::Row, {x - 6, y, right - x + 6, ToAcceptPageFace::ROW_H}, key)
          elsif line.kind.end?
            w = ToAcceptPageFace::NOT_NOW_W
            hits << AcceptPageHit.new(AcceptPageTarget::NotNow, {right - w, y + 2, w, ToAcceptPageFace::END_H - 6}, key)
          end
        end
        if put_off = accept_page_put_off
          w = measure_text(put_off[1], ACCEPT_PAGE_META_PX)
          hits << AcceptPageHit.new(AcceptPageTarget::Show, {right - w, content_h - ACCEPT_PAGE_FOOT_H + 6, w, 18})
        end
        hits << AcceptPageHit.new(AcceptPageTarget::Accept, accept_page_button_rect) unless accept_page_button_entries.empty?
        hits
      end

      # --- input -------------------------------------------------------------

      # A press `#handle_click` offers here before the body's arms. In the
      # tree it closes the page and is then a tree click; in the main pane
      # it is the page's. False for a press that is neither.
      def accept_page_press_at!(px : Int32, py : Int32) : Bool
        return false unless @accept_page_open
        if @panes.tree.contains?(px, py)
          @accept_page_open = false
          handle_tree_click(px, py)
        elsif in_body_pane?(px, py)
          accept_page_click(px, py)
        else
          return false
        end
        true
      end

      def accept_page_click(px : Int32, py : Int32) : Nil
        hit = accept_page_targets.find do |h|
          x, y, w, h2 = h.rect
          px >= x && px < x + w && py >= y && py < y + h2
        end
        return unless hit
        press_accept_page_target!(hit.target, hit.key)
      end

      # What a press on a target does, apart from the hit test, so a
      # headless spec can press one by its kind.
      def press_accept_page_target!(target : AcceptPageTarget, key : Int64? = nil) : Nil
        case target
        in .row?     then key.try { |k| accept_page_toggle!(k) }
        in .not_now? then key.try { |k| accept_page_not_now!(k) }
        in .show?    then accept_page_show_put_off!
        in .accept?  then accept_page_press!
        end
      end

      # The wheel over the page scrolls the list, a line a notch.
      def handle_accept_page_wheel(mx : Int32, my : Int32, wheel : Float32) : Bool
        return false unless @accept_page_open && wheel != 0 && in_body_pane?(mx, my)
        lines = {wheel.abs.round.to_i, 1}.max * 3 * wheel.sign.to_i
        @accept_page_scroll = (@accept_page_scroll - lines).clamp(0, accept_page_last_first)
        true
      end

      private def to_accept_page_actions : Hash(String, Proc(Nil))
        {
          "open-to-accept" => -> { open_to_accept_page!; nil },
        } of String => Proc(Nil)
      end
    end
  end
end
