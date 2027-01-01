require "./app"
require "./updates_face"
require "./updates_convert"
require "./updates_who"

module Burl
  module UI
    # The full-page Updates view (plan 369 slice 3, REVIEW 1135; frames U6,
    # U8, U9, U10, U11, U12 and U12b), in the main pane where a note would
    # be. Each piece to its frame:
    #
    # - **U6**: "UPDATES  esc", then the window tabs and the '? open
    #   questions' filter, then the count line, then the rows: by default
    #   every note changed since you looked, newest first, its title over
    #   when · lines added, changed and removed.
    # - **U9**: under day, week or all, every note changed in that window,
    #   read ones too; a row says "changed", or "new note" for one created
    #   in the window, and no line counts.
    # - **U8**: the filter on lists the notes holding open questions,
    #   however old, and dims the window tabs.
    # - **U10**: empty, it says so and offers the wider windows.
    # - **U11**: a row clicked opens the note -- in the changes view, or at
    #   its first open question with the filter on -- with a '← Updates'
    #   link at the top right. The link, or Esc, comes back to the list
    #   with its window and filter kept.
    # - **U12 / U12b**: with tracking off the change list is the strip, and
    #   the filter still works.
    #
    # Opened only from the bell's popup (item 10). The rulings for what no
    # frame drew are plan 369's, slice 3, 2026-11-06.
    #
    # **Not a mode.** The frames keep the footer's 'nav' lit, and the tree
    # keeps its keys: the view is a fourth thing the main pane can show, as
    # a held reference is the third (`#host_body_region_name`). A click in
    # the tree, or the selection moving, closes it.
    #
    # Every rectangle is computed, never kept from a draw, for the bell's
    # reason: a script's `click:` runs before the first frame.
    @[Part("window")]
    class App
      @updates_open = false
      @updates_window = Burl::Updates::Window::Looked
      @updates_filter = false
      # The remarks chip (REVIEW 1522 item 3), on only while the questions
      # chip is off: each narrows the list to its own notes.
      @updates_remarks = false
      @updates_rows = [] of Burl::Updates::Row
      @updates_remarked = [] of Burl::Updates::Row
      @updates_asking = [] of Burl::Updates::Asking
      @updates_asking_memo = Burl::Updates::AskingMemo.new
      @updates_tracking = false
      # The first row drawn, in rows, by the wheel.
      @updates_scroll = 0
      # The note a row opened, while '← Updates' is offered on it (U11).
      @updates_back : Int64? = nil
      # The sort (plan 369 slice 4, W-3): kept across '← Updates', back to time when the
      # view is opened again.
      @updates_sort = UpdatesWho::Sort::Time
      # Each listed row's writers, and under sort by who the headings and rows
      # laid out in `@updates_slots` (a section's heading, or one of its entries).
      @updates_who = {} of Int64 => Array(UpdatesWho::Share)
      @updates_who_memo = {} of {Int64, String, Bool} => Array(UpdatesWho::Share)
      @updates_sections = [] of UpdatesWho::Section
      @updates_slots = [] of {Int32, Int32?}
      @updates_ticker = UpdatesTicker.new
      # Time a script's `wait:` has passed (`#script_updates_wait!`).
      @updates_waited = Time::Span.zero

      enum UpdatesTarget
        Tab
        Filter
        RemarksFilter
        Row
        Further
        TurnOn
        # Clear all on the "you looked" count line, and the strip's Undo
        # (REVIEW 1522 S4, 369-R3b/R4b).
        ClearAll
        Undo
        # The convert strip's "Open it" (plan 369 slice 5, frame C4).
        ConvertOpen
        # The sort control at the header row's right end (slice 4, W-3).
        SortTime
        SortWho
      end

      # A target's payload: the window a tab or a wider window picks, or the
      # note and question line a row opens.
      record UpdatesHit, target : UpdatesTarget, rect : Tuple(Int32, Int32, Int32, Int32),
        window : Burl::Updates::Window? = nil, note_id : Int64? = nil, line : Int32? = nil,
        remark_line : String? = nil

      # U6-U12's geometry, read off the frames' generator
      # (`U-frames-generator-r2.sh`, attached to REVIEW 1135), with the
      # header and tabs the search's own (`#draw_virtual_header`).
      UPDATES_COUNT_Y    =  88
      UPDATES_ROWS_Y     = 112
      UPDATES_WRAP_DY    =  24
      UPDATES_ROW_PITCH  =  50
      UPDATES_ROW_H      =  44
      UPDATES_TITLE_PX   =  17
      UPDATES_META_PX    =  15
      UPDATES_LINE_PX    =  16
      UPDATES_SINCE_PX   =  13
      UPDATES_MARK_PX    =  14
      UPDATES_RIGHT      =  16
      UPDATES_FILTER_GAP =  24

      def updates_shown? : Bool
        @updates_open
      end

      # --- opening and closing ---------------------------------------------

      # The popup's 'Open Updates': the popup closes, a shown reference is
      # hidden (it stays held), and the view opens on the window last
      # chosen in this notebook (ruled 2026-11-06, P10). The filter follows
      # the popup's tab: on from Questions, off from Changes (REVIEW 1165
      # item 4). Off with tracking off is the strip (P1).
      def open_updates!(filter : Bool = false, remarks : Bool = false) : Nil
        close_bell!
        hide_reference!
        @updates_filter = filter
        close_to_accept_page!
        @updates_remarks = remarks && !filter
        @updates_window = remembered_updates_window
        @updates_sort = UpdatesWho::Sort::Time
        @updates_scroll = 0
        @updates_back = nil
        @updates_open = true
        uconv_close_all!
        uconv_forget_strip!
        forget_cleared!
        refresh_updates!
      end

      def close_updates! : Nil
        uconv_close_all!
        uconv_forget_strip!
        @updates_open = false
      end

      # The selection moved to `id` by any route: the view closes, and the
      # way back is offered only on the note a row opened.
      def updates_selection_moved!(id : Int64?) : Nil
        @updates_open = false
        @updates_back = nil unless @updates_back == id
      end

      # Esc (`"escape"`): closes the view, or, on a note a row opened, goes
      # back to it. True when it did either. Only from the tree with nothing
      # nearer to close: a reading caret gives the keys back first, the
      # drawer closes first, and a panel's own Esc closes the panel.
      def updates_escape! : Bool
        return false if @mode != Mode::Tree || read_focus? || @search_open
        # The picker or the menu closes before the view does.
        if uconv_picker_open? || uconv_menu_open?
          uconv_cancel!
          return true
        end
        if @updates_open
          @updates_open = false
          return true
        end
        return false unless updates_back_offered?
        back_to_updates!
        true
      end

      # '← Updates' or Esc: leaving the note counts as looking at it, so it
      # drops out of "since you looked" as U11's caption says, and the list
      # comes back as it was left.
      private def back_to_updates! : Nil
        record_note_seen!(@updates_back)
        @updates_back = nil
        @updates_open = true
        refresh_seen!
        refresh_updates!
      end

      # --- the rows ----------------------------------------------------------

      # Called by `#refresh_bell!` after every refresh, while the view is up,
      # and by every control here. The open questions are the bell's own
      # last answer, so both count one set (item 2).
      def refresh_updates!(seen : Burl::Seen? = nil) : Nil
        return unless @updates_open
        seen ||= Burl::Seen.new(@db.db, @notes, memo: @seen_memo)
        questions = @bell_engine.try(&.last) || [] of {Int64, Array(Int32)}
        @updates_tracking = seen.enabled?
        # The open-questions rows only while the filter shows them, and read
        # again only for a note whose hash moved (burl-support's F4).
        @updates_asking = if @updates_filter && (engine = @bell_engine)
                            Burl::Updates.asking(@notes, questions, @updates_asking_memo, ->engine.hash_of(Int64))
                          else
                            [] of Burl::Updates::Asking
                          end
        news = remark_news.lines
        @updates_remarked = @updates_remarks ? Burl::Updates.remarked(@notes, news, questions) : [] of Burl::Updates::Row
        @updates_rows = if @updates_tracking || !@updates_window.looked?
                          Burl::Updates.changes(@db.db, @notes, seen, @updates_window, updates_now, questions, news)
                        else
                          [] of Burl::Updates::Row
                        end
        refresh_updates_who!(seen)
        @updates_scroll = @updates_scroll.clamp(0, {updates_row_count - 1, 0}.max)
      rescue SQLite3::Exception
      end

      # With tracking off the change list is the strip (U12), whatever the
      # window: 1135 item 9's option C.
      private def updates_strip? : Bool
        !@updates_tracking && !@updates_filter && !@updates_remarks
      end

      private def updates_row_count : Int32
        return @updates_asking.size if @updates_filter
        return @updates_remarked.size if @updates_remarks
        return 0 if updates_strip?
        @updates_sort.who? ? @updates_slots.size : @updates_rows.size
      end

      # --- who (plan 369 slice 4, REVIEW 1587) -----------------------------

      # Each listed row's writers (W-1, W-2), and under sort by who the
      # headings laid out. Kept by note, its time and the window's kind, so
      # a refresh after an autosave asks the database only for a note that
      # moved. A "you looked" row counts its changed lines' writers; any
      # other row has no counts and names its note's newest writer; a row
      # whose only news is remarks names its newest remark's author.
      private def refresh_updates_who!(seen : Burl::Seen) : Nil
        @updates_who_memo.clear if @updates_who_memo.size > 4000
        looked = @updates_window.looked?
        @updates_who = {} of Int64 => Array(UpdatesWho::Share)
        @updates_rows.each do |row|
          @updates_who[row.note_id] = if row.said.remarked?
                                        [UpdatesWho.remark_share(row.remark_author, row.updated_at)]
                                      else
                                        key = {row.note_id, row.updated_at, looked}
                                        @updates_who_memo[key] ||= if looked && (changes = seen.changes(row.note_id))
                                                                     UpdatesWho.shares(@db.db, @notes, row.note_id, changes)
                                                                   else
                                                                     UpdatesWho.newest(@db.db, @notes, row.note_id)
                                                                   end
                                      end
        end
        @updates_sections = @updates_sort.who? ? UpdatesWho.sections(@updates_rows, @updates_who) : [] of UpdatesWho::Section
        @updates_slots = [] of {Int32, Int32?}
        @updates_sections.each_with_index do |section, s|
          @updates_slots << {s, nil.as(Int32?)}
          section.entries.size.times { |e| @updates_slots << {s, e.as(Int32?)} }
        end
      end

      # Whether the sort control is offered: on the change list, where there
      # are rows to sort (not the chips' lists, the strip or the empty state).
      def updates_sort_offered? : Bool
        !@updates_filter && !@updates_remarks && !updates_strip? && !@updates_rows.empty?
      end

      # The control, 'sort  time | who', at the right end of the header row
      # (W-3): the two chips, each with its x and width, ending at the
      # pane's right inset.
      private def each_updates_sort_chip(& : UpdatesTarget, String, Int32, Int32, Int32 ->) : Nil
        who_w = measure_text(UpdatesFace::SORT_WHO, MENU_FONT_SIZE) + 2 * TASKS_CHIP_PAD
        time_w = measure_text(UpdatesFace::SORT_TIME, MENU_FONT_SIZE) + 2 * TASKS_CHIP_PAD
        y = virtual_header_top + (TASKS_HEADER_H - TASKS_CHIP_H) // 2
        who_x = updates_right - who_w
        time_x = who_x - TASKS_CHIP_GAP - time_w
        yield UpdatesTarget::SortTime, UpdatesFace::SORT_TIME, time_x, y, time_w
        yield UpdatesTarget::SortWho, UpdatesFace::SORT_WHO, who_x, y, who_w
      end

      private def pick_updates_sort!(sort : UpdatesWho::Sort) : Nil
        return if sort == @updates_sort
        uconv_close_all!
        uconv_forget_strip!
        @updates_sort = sort
        @updates_scroll = 0
        refresh_updates!
      end

      # The heights of what sort by who lays out: a writer's heading, with a
      # divider above it after the first, and a row's own pitch.
      UPDATES_HEAD_H       = 24
      UPDATES_HEAD_DIVIDED = 38

      # The slots on screen under sort by who, from `@updates_scroll`: each
      # slot's index and top. A heading is `{section, nil}`, a row
      # `{section, entry}`.
      private def each_updates_who_band(& : Int32, Int32 ->) : Nil
        y = UPDATES_ROWS_Y + updates_dy
        (@updates_scroll...@updates_slots.size).each do |i|
          s, e = @updates_slots[i]
          height = e ? UPDATES_ROW_PITCH : (s.zero? ? UPDATES_HEAD_H : UPDATES_HEAD_DIVIDED)
          break if y + (e ? UPDATES_ROW_H : height) > content_h
          yield i, y
          y += height
        end
      end

      # --- the window, remembered per notebook (M1) ------------------------

      private def remembered_updates_window : Burl::Updates::Window
        return Burl::Updates::Window::Looked unless db_on_disk?
        @settings.updates_windows[@db.path]?.try { |key| Burl::Updates::Window.parse?(key) } ||
          Burl::Updates::Window::Looked
      end

      # A tab, or a wider window under the empty state: the filter goes off
      # (P8: a dimmed tab is live), and the choice is kept for this notebook.
      private def pick_updates_window!(window : Burl::Updates::Window) : Nil
        uconv_close_all!
        uconv_forget_strip!
        @updates_window = window
        @updates_filter = false
        @updates_remarks = false
        @updates_scroll = 0
        if db_on_disk?
          @settings.updates_windows[@db.path] = window.key
          @settings.save
        end
        refresh_updates!
      end

      private def toggle_updates_filter! : Nil
        uconv_close_all!
        uconv_forget_strip!
        @updates_filter = !@updates_filter
        @updates_remarks = false
        @updates_scroll = 0
        refresh_updates!
      end

      private def toggle_updates_remarks! : Nil
        uconv_close_all!
        uconv_forget_strip!
        @updates_remarks = !@updates_remarks
        @updates_filter = false
        @updates_scroll = 0
        refresh_updates!
      end

      # --- geometry ----------------------------------------------------------

      private def updates_right : Int32
        @body_pane_x + @body_pane_width - UPDATES_RIGHT
      end

      # The tabs dim while the filter is on (item 6), and with tracking off
      # (U12): there is no change list for them to choose.
      private def updates_tabs_dim? : Bool
        @updates_filter || @updates_remarks || !@updates_tracking
      end

      # The control row, left to right: "since", the four tabs, the filter,
      # each with its x, y and width. Yielded to the draw and the targets
      # alike. When the filter does not fit before the pane's right inset it
      # takes a line of its own under the tabs, at the first tab's x
      # (burl-support's F1; Paul, 2026-11-06: "Wrap the filter below").
      private def each_updates_control(& : UpdatesTarget, Burl::Updates::Window?, String, Int32, Int32, Int32 ->) : Nil
        first_x = x = updates_tabs_x
        y = virtual_lens_y
        UpdatesFace::TABS.each do |(window, label)|
          w = measure_text(label, MENU_FONT_SIZE) + 2 * TASKS_CHIP_PAD
          yield UpdatesTarget::Tab, window, label, x, y, w
          x += w + TASKS_CHIP_GAP
        end
        # The two chips, questions then remarks (369-R2), on the tabs' line
        # or wrapped together under it.
        fx, fy = updates_filter_wrapped? ? {first_x, y + UPDATES_WRAP_DY} : {x + UPDATES_FILTER_GAP, y}
        yield UpdatesTarget::Filter, nil, UpdatesFace::FILTER, fx, fy, updates_filter_w
        yield UpdatesTarget::RemarksFilter, nil, UpdatesFace::REMARKS, fx + updates_filter_w + UPDATES_FILTER_GAP, fy, updates_remarks_w
      end

      private def updates_tabs_x : Int32
        body_text_x + measure_text(UpdatesFace::SINCE, UPDATES_SINCE_PX) + 2 * TASKS_CHIP_PAD
      end

      private def updates_filter_w : Int32
        measure_text(UpdatesFace::FILTER, MENU_FONT_SIZE) + 2 * TASKS_CHIP_PAD
      end

      private def updates_remarks_w : Int32
        measure_text(UpdatesFace::REMARKS, MENU_FONT_SIZE) + 2 * TASKS_CHIP_PAD
      end

      # Whether the chips would end past the pane's right inset on the
      # tabs' line.
      def updates_filter_wrapped? : Bool
        tabs_w = UpdatesFace::TABS.sum { |(_, label)| measure_text(label, MENU_FONT_SIZE) + 2 * TASKS_CHIP_PAD + TASKS_CHIP_GAP }
        updates_tabs_x + tabs_w + UPDATES_FILTER_GAP + updates_filter_w + UPDATES_FILTER_GAP + updates_remarks_w > updates_right
      end

      # How far everything under the control row moves down: the wrapped
      # filter's line, or nothing.
      private def updates_dy : Int32
        updates_filter_wrapped? ? UPDATES_WRAP_DY : 0
      end

      # The row bands on screen, from `@updates_scroll`, each with what it
      # opens.
      private def each_updates_row_band(& : Int32, Int32 ->) : Nil
        (@updates_scroll...updates_row_count).each do |i|
          y = UPDATES_ROWS_Y + updates_dy + (i - @updates_scroll) * UPDATES_ROW_PITCH
          break if y + UPDATES_ROW_H > content_h
          yield i, y
        end
      end

      # Everything a press can land on, where the draw puts it.
      private def updates_targets : Array(UpdatesHit)
        hits = [] of UpdatesHit
        each_updates_control do |target, window, _, x, y, w|
          hits << UpdatesHit.new(target, {x, y, w, TASKS_CHIP_H}, window: window)
        end
        x = body_text_x
        if updates_sort_offered?
          each_updates_sort_chip { |target, _, cx, cy, cw| hits << UpdatesHit.new(target, {cx, cy, cw, TASKS_CHIP_H}) }
        end
        if @updates_sort.who? && updates_sort_offered?
          each_updates_who_band do |i, y|
            s, e = @updates_slots[i]
            e || next
            row = @updates_sections[s].entries[e][0]
            remark = row.said.remarked? ? row.remark_line : nil
            hits << UpdatesHit.new(UpdatesTarget::Row, {x - 6, y, updates_right - x + 6, UPDATES_ROW_H}, note_id: row.note_id, remark_line: remark)
          end
        else
          updates_row_targets(hits, x)
        end
        updates_further_targets(hits)
        updates_turn_on_target(hits)
        updates_clear_targets(hits)
        updates_convert_targets(hits)
        hits
      end

      private def updates_row_targets(hits : Array(UpdatesHit), x : Int32) : Nil
        each_updates_row_band do |i, y|
          rect = {x - 6, y, updates_right - x + 6, UPDATES_ROW_H}
          if @updates_filter
            row = @updates_asking[i]
            hits << UpdatesHit.new(UpdatesTarget::Row, rect, note_id: row.note_id, line: row.line)
          else
            # A remark row lands on its newest remarked line (1522 item 3's
            # Fails): the remarks chip's rows, and since you looked a note
            # whose only news is remarks.
            row = @updates_remarks ? @updates_remarked[i] : @updates_rows[i]
            remark = row.said.remarked? ? row.remark_line : nil
            hits << UpdatesHit.new(UpdatesTarget::Row, rect, note_id: row.note_id, remark_line: remark)
          end
        end
      end

      # Clear all, only on the "you looked" list with no chip on (item 4:
      # the other windows list by time, not by what you have seen), at the
      # count line's right end; and the strip's Undo once it has cleared.
      def updates_clear_offered? : Bool
        @updates_window.looked? && !@updates_filter && !@updates_remarks && !updates_strip? && !@updates_rows.empty?
      end

      private def updates_clear_targets(hits : Array(UpdatesHit)) : Nil
        if updates_clear_offered?
          w = measure_text(CLEAR_ALL, UPDATES_LINE_PX)
          hits << UpdatesHit.new(UpdatesTarget::ClearAll, {updates_right - w, UPDATES_COUNT_Y + updates_dy - UPDATES_LINE_PX, w, UPDATES_LINE_PX + 4})
        end
        if cleared_at(ClearPlace::Updates)
          w = measure_text(UNDO, UPDATES_META_PX, Fonts::Face::Bold)
          hits << UpdatesHit.new(UpdatesTarget::Undo, {updates_right - 10 - w, 134 + updates_dy, w + 10, 30})
        end
      end

      # U10's "Look further back:" links, when the list is empty.
      private def updates_further_targets(hits : Array(UpdatesHit)) : Nil
        return if !updates_row_count.zero? || @updates_filter || @updates_remarks || updates_strip?
        x = body_text_x + measure_text(UpdatesFace::FURTHER, UPDATES_LINE_PX) + 12
        UpdatesFace.wider(@updates_window).each do |window|
          w = measure_text(window.key, UPDATES_LINE_PX)
          hits << UpdatesHit.new(UpdatesTarget::Further, {x, 104 + updates_dy, w, 18}, window: window)
          x += w + 10
        end
      end

      # U12's strip's 'Turn it on'.
      private def updates_turn_on_target(hits : Array(UpdatesHit)) : Nil
        return unless updates_strip?
        x = body_text_x + 2 + measure_text(UpdatesFace::STRIP, UPDATES_LINE_PX) + 10
        hits << UpdatesHit.new(UpdatesTarget::TurnOn, {x, 104 + updates_dy, measure_text(UpdatesFace::TURN_ON, UPDATES_LINE_PX), 18})
      end

      # --- input ---------------------------------------------------------------

      # A press `#handle_click` offers here before the guidance box and every
      # body arm, real or scripted. In the tree while the view is up, it
      # closes the view, even on the note already selected, and is then a
      # tree click. In the main pane it is the view's. On '← Updates' it goes
      # back, before a line or a remark mark under the link takes it. False
      # for a press none of these want.
      def updates_press!(px : Int32, py : Int32) : Bool
        return true if @updates_open && in_body_pane?(px, py) && uconv_press!(px, py)
        if @updates_open && @panes.tree.contains?(px, py)
          @updates_open = false
          handle_tree_click(px, py)
        elsif @updates_open && in_body_pane?(px, py)
          updates_click(px, py)
        elsif updates_back_at?(px, py)
          back_to_updates!
        else
          return false
        end
        true
      end

      # A press in the main pane while the view is up, real or scripted
      # (`#handle_click`). Anywhere that is not a target does nothing.
      def updates_click(px : Int32, py : Int32) : Nil
        hit = updates_targets.find do |h|
          x, y, w, h2 = h.rect
          px >= x && px < x + w && py >= y && py < y + h2
        end
        return unless hit
        press_updates_target!(hit)
      end

      # What a press on `hit` does, apart from the hit test for the bell's
      # reason (`#press_bell_target!`).
      def press_updates_target!(hit : UpdatesHit) : Nil
        case hit.target
        in .tab?, .further? then hit.window.try { |w| pick_updates_window!(w) }
        in .filter?         then toggle_updates_filter!
        in .remarks_filter? then toggle_updates_remarks!
        in .clear_all?      then clear_all!(ClearPlace::Updates, @updates_rows.size)
        in .undo?           then undo_clear_all!
        in .convert_open?   then uconv_open_strip_note!
        in .sort_time?      then pick_updates_sort!(UpdatesWho::Sort::Time)
        in .sort_who?       then pick_updates_sort!(UpdatesWho::Sort::Who)
        in .row?            then open_updates_row!(hit.note_id, hit.line, hit.remark_line)
        in .turn_on?
          # As the popup's strip does (Paul, 2026-11-05: "Open Settings").
          @actions["settings"].call
        end
      end

      # A note the view opened without a row to say where: the way back to the view is offered on it.
      def open_updates_note!(id : Int64) : Nil
        @updates_open = false
        navigate_to!(id)
        @updates_back = id
      end

      # U11: the note opened, in the changes view; with the filter on, in
      # the reading view at its first open question, as a question result
      # opens (U8's caption). '← Updates' is offered on it either way (P5).
      #
      # A remark row lands on its remarked line with the card open, as a
      # bell Remarks row does (REVIEW 1522 item 3), and not on a changes
      # view with no changed line to mark.
      private def open_updates_row!(note_id : Int64?, line : Int32?, remark_line : String? = nil) : Nil
        id = note_id || return
        @updates_open = false
        navigate_to!(id)
        if remark_line
          open_remark_line!(id, remark_line)
        elsif line
          open_results_question!(line)
        else
          show_changes_view!
        end
        @updates_back = id
      end

      # The `remote-age:<days>` script step, or `remote-age:<n>m` in minutes:
      # every note's created and updated times set that far back, as a
      # notebook last touched then would have them. The column trigger that
      # moves `updated_at` fires on a note's own columns, not on these. A
      # fixture, so a window tab has notes outside it; then the refresh the
      # counts read from.
      def script_remote_age!(age : Time::Span) : Nil
        flush_body!
        at = Burl::Updates.stamp(Time.utc - age)
        @db.db.exec("UPDATE notes SET created_at = ?, updated_at = ?", at, at)
        refresh_seen!
      end

      # The once-a-minute refresh while 'day' or 'week' is shown (F3),
      # beside the tree's other per-frame ticks in `#update_tree`.
      private def tick_updates(seconds : Float64) : Nil
        return unless @updates_ticker.tick(seconds, @updates_open, @updates_window, @updates_filter || @updates_remarks)
        refresh_updates!
        # Plan 1509 IDLECPU: a refresh on the clock, with no key behind it.
        async_changed!
      end

      # A script's `wait:` passes time the windows must see too: the rows
      # are asked at the wall clock plus what scripts have waited, which is
      # always zero outside a script (as `Autosaver#tick`'s seconds are).
      def script_updates_wait!(seconds : Float64) : Nil
        @updates_waited += seconds.seconds
        tick_updates(seconds)
      end

      private def updates_now : Time
        Time.utc + @updates_waited
      end

      # The wheel over the view scrolls its rows, a row a notch, and at least
      # a row for a touchpad's fraction of one.
      def handle_updates_wheel(mx : Int32, my : Int32, wheel : Float32) : Bool
        return false unless @updates_open && wheel != 0 && in_body_pane?(mx, my)
        rows = {wheel.abs.round.to_i, 1}.max * wheel.sign.to_i
        @updates_scroll = (@updates_scroll - rows).clamp(0, {updates_row_count - 1, 0}.max)
        true
      end
    end
  end
end
