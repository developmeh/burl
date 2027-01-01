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
    @[Part("window")]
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
      # What the last press or Not now said, and whether in the error ink.
      @accept_page_said : {String, Bool}? = nil
      # How many texts the last press wrote, while what it said ends with
      # "burl is reading the list again."; nil otherwise.
      @accept_page_wrote : Int32? = nil
      # The last read failed: it is asked for again by itself, no sooner than
      # `@accept_page_retry_at`, as a held notebook is probed.
      @accept_page_failed = false
      @accept_page_retry_at = 0.0
      ACCEPT_PAGE_RETRY_SECONDS = 1.0
      # Counts each change of what the list draws, for `#accept_page_layout`.
      @accept_page_version = 0_i64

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
        @accept_page_failed = false
        @accept_page_opened.clear
        @accept_page_changed.clear
        accept_page_top_unseen!
        @accept_page_said = nil
        @accept_page_version += 1
        to_accept_hide_put_off!
        @accept_page_open = true
        accept_page_ask!
      end

      # Another notebook is open: the page was the other one's.
      private def accept_page_other_notebook! : Nil
        @accept_page_open = false
        @accept_page = nil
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
      # moved since the page was last compared with it, or the last read
      # failed.
      def accept_page_looking? : Bool
        @accept_page.nil? || @accept_page_failed || @accept_page_turn != @to_accept_turn
      end

      # Starts a read, off the frame, unless the page is current or a read
      # is already out. A notebook in memory is read here.
      private def accept_page_ask! : Nil
        return unless @accept_page_open && accept_page_looking?
        return if @jobs.busy?(ACCEPT_PAGE_JOB)
        return if @accept_page_failed && elapsed < @accept_page_retry_at
        refresh_guidance_marks_if_moved!
        db, turn, guided, today, store = @db, @to_accept_turn, @guided_notes.dup, schedule_today, to_accept_store
        book, all = db.notebook_id, @to_accept_all
        # Whether this read may add rows goes with the read, so an earlier
        # one that lands after Show adds none and does not take Show back.
        # It is taken from the page only once the read is on its way.
        adds = @accept_page_adds
        # A read asked again after one that failed says nothing more of it.
        said = @accept_page_failed
        if db.in_memory?
          read = App.accept_page_read_guarded(said) { App.accept_page_read(db.db, guided, today, book, store, all) }
          @accept_page_adds = false
          return accept_page_landed!(db, turn, read, adds)
        end
        path = db.path
        @jobs.submit(ACCEPT_PAGE_JOB) do
          read = App.accept_page_read_guarded(said) do
            reader = Burl::Database.open_reader(path)
            begin
              App.accept_page_read(reader.db, guided, today, book, store, all)
            ensure
              reader.close
            end
          end
          -> { accept_page_landed!(db, turn, read, adds) }
        end
        @accept_page_adds = false
      rescue ex
        accept_page_not_started!(ex)
      end

      # A read that could not be started is a read that failed: said once,
      # and asked again by itself after its second.
      private def accept_page_not_started!(ex : Exception) : Nil
        App.to_accept_log.puts "burl: the texts to accept could not be asked for: #{ex.class}" unless @accept_page_failed
        @accept_page_failed = true
        @accept_page_retry_at = elapsed + ACCEPT_PAGE_RETRY_SECONDS
        @accept_page_version += 1
      end

      alias AcceptPageRead = { {Burl::ToAccept::List, Burl::ToAccept::Visible}, Burl::ToAccept::Page }

      def self.accept_page_read_guarded(said : Bool = false, &) : AcceptPageRead?
        yield
      rescue ex
        App.to_accept_log.puts "burl: the texts to accept could not be read: #{ex.class}" unless said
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
      # A read that failed leaves the page as it was, says so when nothing
      # was read yet, and is asked again by itself.
      private def accept_page_landed!(db : Burl::Database, turn : Int64, read : AcceptPageRead?, adds : Bool) : Nil
        return unless db.same?(@db) && @accept_page_open
        @accept_page_turn = turn
        if read
          state, fresh = read
          to_accept_landed!(db, turn, state)
          @accept_page = accept_page_merge(@accept_page, fresh, adds)
          accept_page_read_again!
          @accept_page_failed = false
        else
          @accept_page_failed = true
          @accept_page_retry_at = elapsed + ACCEPT_PAGE_RETRY_SECONDS
          @accept_page_adds ||= adds
        end
        @accept_page_version += 1
        accept_page_clamp!
        accept_page_ask!
      end

      # The list has been read after a press that could not count what it
      # wrote: what the press said stays, without "burl is reading the list
      # again.", unless something else was said since.
      private def accept_page_read_again! : Nil
        wrote = @accept_page_wrote || return
        @accept_page_wrote = nil
        return unless @accept_page_said == {ToAcceptPageFace.done_unread(wrote), false}
        @accept_page_said = {ToAcceptPageFace.done(wrote), false}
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
          accept_page_say!(ToAcceptFace::FAILED)
          return
        end
        to_accept_take_off!(row)
        accept_page_drop!([key])
        forget_to_accept!
        accept_page_ask!
      rescue
        accept_page_say!(ToAcceptFace::FAILED)
      end

      # Says why nothing was done, where the page says what a press did,
      # and brings that line into view.
      private def accept_page_say!(words : String) : Nil
        @accept_page_said = {words, true}
        accept_page_to_top!
      end

      # Show: the rows put off join the list, for this opening of the page.
      def accept_page_show_put_off! : Nil
        to_accept_show_put_off!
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
      # the page says why where the result would be. In a pane where the
      # yellow band scrolls, the button accepts nothing until every piece
      # of the band has been in the pane: a press then goes to the band.
      def accept_page_press! : Nil
        entries = accept_page_button_entries
        return if entries.empty?
        return accept_page_to_band! unless accept_page_band_seen?
        flush_body! if @body_autosaver.dirty?
        pressed = begin
          Burl::ToAccept::Press.new(@db.db, @notes).accept!(entries.map(&.shown))
        rescue ex : Burl::AcceptSignature::NoKey
          accept_page_say!(ex.message || "Not accepted")
          return
        rescue ex : Burl::WriteRefused | Burl::Database::CheckpointBusy
          refuse_write!("accept these texts", cause: ex)
          accept_page_say!(Footer.write_refused("accept these texts"))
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
        held = entries.map { |entry| accept_page_accepted_now?(entry) }
        # The press wrote, and what the notebook holds now could not be read
        # or shows none of it: the page says what was written and reads the
        # list again, which takes the accepted rows off.
        if !pressed.accepted.empty? && (held.includes?(nil) || held.none?(&.itself))
          @accept_page_said = {ToAcceptPageFace.done_unread(pressed.accepted.size), false}
          @accept_page_wrote = pressed.accepted.size
          accept_page_to_top!
          forget_to_accept!
          return accept_page_ask!
        end
        accepted = entries.zip(held).select { |_, mine| mine }.map(&.first)
        @accept_page_said = {ToAcceptPageFace.done(accepted.size, entries.size - accepted.size), false}
        accept_page_drop!(accepted.map { |entry| to_accept_press_of(entry.row) })
        (entries - accepted).each { |entry| @accept_page_changed[to_accept_press_of(entry.row)] ||= nil }
        accept_page_to_top!
        forget_to_accept!
        accept_page_ask!
      end

      # Whether the notebook now holds this computer's accept of the text
      # the note has now, or nil when that could not be read.
      private def accept_page_accepted_now?(entry : Burl::ToAccept::Entry) : Bool?
        accept_page_holds_accept?(entry)
      rescue ex
        App.to_accept_log.puts "burl: what was accepted could not be read: #{ex.class}"
        nil
      end

      private def accept_page_holds_accept?(entry : Burl::ToAccept::Entry) : Bool
        row = entry.row
        if row.kind.recipe?
          Burl::Recipe::Acceptance.new(@db.db, @notes).accepted?(row.note)
        else
          guidance = Burl::Guidance.new(@db.db)
          hash = guidance.hash_for(row.note) || return false
          guidance.accepted?(row.stable_id, hash)
        end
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
        accept_page_scroll_by!(-lines)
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
