module Burl
  module UI
    @[Part("window")]
    class App
      # The history panel (plan 285 HV2, REVIEW 2138): the CONTEXT
      # column's other side. Its header is a switch, `CONTEXT | HISTORY`
      # (item 1), remembered in settings; on the HISTORY side the column
      # lists the selected note's changes (`Burl::NoteHistory`) under a
      # "with the notes under it" switch, on by default (item 4), in the
      # words frames 1 to 4 drew (item 5).

      HISTORY_HEADER_LABEL = "HISTORY"
      HISTORY_HEADER_BAR   = "|"
      HISTORY_HEADER_SIZE  = 12
      HISTORY_UNDER_LABEL  = "with the notes under it"
      HISTORY_EMPTY        = "(none yet)"
      HISTORY_EMPTY_HINT   = "Each change from now on is listed here, newest first."
      HISTORY_ROLL_BACK    = "Roll back"
      HISTORY_RESTORE      = "Restore"

      HISTORY_DAY_H       = 24
      HISTORY_DAY_GAP     =  8
      HISTORY_ENTRY_H     = 48
      HISTORY_TITLE_SIZE  = 13
      HISTORY_SMALL_SIZE  = 11
      HISTORY_BUTTON_SIZE = 12
      HISTORY_BUTTON_H    = 18
      HISTORY_BOX         = 10
      HISTORY_EMPTY_H     = 64

      # One row of the list: a day heading (`item` nil) or an entry, at
      # `y` below the list's top.
      record HistoryRow, y : Int32, day : String?, item : Int32?

      @history_items = [] of Burl::NoteHistory::Item
      @history_key : {Int64, Int64, Bool, String}? = nil
      @drawn_history = [] of String

      def history_side? : Bool
        @settings.context_side == Settings::CONTEXT_SIDE_HISTORY
      end

      # Turns the column to `side` and writes it down, as the column's
      # width is (`#remember_context_pane_width!`).
      def show_context_side!(side : String) : Nil
        return if @settings.context_side == side
        @settings.set_context_side!(side)
        @context_scroll.scroll_to(0)
        save_history_settings!
        update_context_scroll!
      end

      def toggle_history_with_children! : Nil
        @settings.history_with_children = !@settings.history_with_children
        save_history_settings!
        update_context_scroll!
      end

      private def save_history_settings! : Nil
        return if ENV["BURL_UI_WINDOW"]?
        @settings.save
      rescue
        # A preferences file that cannot be written costs the remembered
        # side and nothing else, as for `#remember_context_pane_width!`.
      end

      # Reads the list again on the next frame: a script step that rewrote
      # log rows in place (their `at`, their version) leaves MAX(seq) as it
      # was, so the key alone would not see it.
      def forget_history_items! : Nil
        @history_key = nil
      end

      # The selected note's list, read again when the log, the note, the
      # switch or the day moved.
      def history_items : Array(Burl::NoteHistory::Item)
        id = @body_note_id || return [] of Burl::NoteHistory::Item
        now = history_now
        newest = @db.db.scalar("SELECT IFNULL(MAX(seq), 0) FROM note_log").as(Int64)
        # Plan 1509 IDLECPU: the list is read again when the day moves.
        redraw_at_midnight(now)
        key = {id, newest, @settings.history_with_children, now.to_s("%F")}
        return @history_items if key == @history_key
        stable_id = @notes.find(id).try(&.stable_id) || return [] of Burl::NoteHistory::Item
        @history_items = Burl::NoteHistory.list(@db.db, @db.merkle, stable_id,
          @settings.history_with_children, now: now, location: now.location)
        @history_key = key
        @history_items
      end

      # This instant, or the harness's pinned day and clock
      # (`BURL_UI_TODAY`, `BURL_UI_CLOCK`), so a golden does not depend
      # on when it was drawn.
      def history_now : Time
        if (today = TODAY_OVERRIDE) && (clock = CLOCK_OVERRIDE)
          Time.parse("#{today} #{clock}", "%F %H:%M", Time::Location.local)
        else
          Time.local
        end
      end

      def history_rows : Array(HistoryRow)
        rows = [] of HistoryRow
        y = 0
        day = nil
        history_items.each_with_index do |item, i|
          unless item.day == day
            y += HISTORY_DAY_GAP if day
            rows << HistoryRow.new(y, item.day, nil)
            y += HISTORY_DAY_H
            day = item.day
          end
          rows << HistoryRow.new(y, nil, i)
          y += HISTORY_ENTRY_H
        end
        rows
      end

      # The HISTORY side's height below `CONTEXT_ORIGIN_Y`: the switch
      # row, then the list or the empty words.
      def history_content_h : Int32
        rows = history_rows
        list = rows.empty? ? HISTORY_EMPTY_H : rows.last.y + (rows.last.item ? HISTORY_ENTRY_H : HISTORY_DAY_H)
        ROW_HEIGHT + list
      end

      private def history_top : Int32
        CONTEXT_ORIGIN_Y - @context_scroll.offset
      end

      private def history_list_top : Int32
        history_top + ROW_HEIGHT
      end

      # --- the header switch ----------------------------------------------

      # Where each word of `CONTEXT | HISTORY` is, at the column's `x`:
      # `{x, width}` for CONTEXT, the bar and HISTORY.
      def context_switch_words(x : Int32) : { {Int32, Int32}, {Int32, Int32}, {Int32, Int32} }
        cx = x + CONTEXT_PAD
        cw = measure_text(CONTEXT_HEADER_LABEL, HISTORY_HEADER_SIZE)
        bx = cx + cw + 6
        bw = measure_text(HISTORY_HEADER_BAR, HISTORY_HEADER_SIZE)
        hx = bx + bw + 6
        hw = measure_text(HISTORY_HEADER_LABEL, HISTORY_HEADER_SIZE)
        { {cx, cw}, {bx, bw}, {hx, hw} }
      end

      private def draw_context_switch(x : Int32) : Nil
        context, bar, history = context_switch_words(x)
        ty = (ROW_HEIGHT - HISTORY_HEADER_SIZE) // 2
        on = history_side? ? history : context
        draw_text(CONTEXT_HEADER_LABEL, context[0], ty, HISTORY_HEADER_SIZE,
          history_side? ? Chrome.hint : context_header_color)
        draw_text(HISTORY_HEADER_BAR, bar[0], ty, HISTORY_HEADER_SIZE, Chrome.hint)
        draw_text(HISTORY_HEADER_LABEL, history[0], ty, HISTORY_HEADER_SIZE,
          history_side? ? context_header_color : Chrome.hint)
        Raylib.draw_rectangle(on[0], ROW_HEIGHT - 4, on[1], 2, Chrome.control_on)
        record_region("context.switch", context[0], 0, history[0] + history[1] - context[0], ROW_HEIGHT)
      end

      # A press on the header: true when it turned the column.
      def handle_context_switch_click(px : Int32, py : Int32) : Bool
        return false unless py < ROW_HEIGHT && @panes.context.contains_x?(px)
        context, _, history = context_switch_words(@context_pane_x)
        if px >= context[0] - 3 && px < context[0] + context[1] + 3
          show_context_side!(Settings::CONTEXT_SIDE_CONTEXT)
          true
        elsif px >= history[0] - 3 && px < history[0] + history[1] + 3
          show_context_side!(Settings::CONTEXT_SIDE_HISTORY)
          true
        else
          false
        end
      end

      # --- the list ---------------------------------------------------------

      # Each entry button's rectangle and the item it acts on, from state
      # alone, so a scripted click before the first frame finds it.
      def history_buttons(x : Int32) : Array({Int32, Int32, Int32, Int32, Int32, String})
        right = @window_w - CONTEXT_PAD
        top = history_list_top
        items = history_items
        history_rows.compact_map do |row|
          i = row.item || next
          item = items[i]
          label = item.restore ? HISTORY_RESTORE : (item.roll_back ? HISTORY_ROLL_BACK : nil)
          next unless label
          w = measure_text(label, HISTORY_BUTTON_SIZE) + 12
          {right - w, top + row.y + 20, w, HISTORY_BUTTON_H, i, label}
        end
      end

      # The entry under `(px, py)`, as an index into `#history_items`.
      def history_entry_at(px : Int32, py : Int32) : Int32?
        return nil unless @panes.context.contains_x?(px) && py >= context_view_top
        top = history_list_top
        history_rows.each do |row|
          i = row.item || next
          return i if py >= top + row.y && py < top + row.y + HISTORY_ENTRY_H
        end
        nil
      end

      # A press on the HISTORY side: the switch, an entry's Roll back or
      # Restore, or the entry itself, which shows its version (item 2).
      def handle_history_click(px : Int32, py : Int32) : Nil
        if history_toggle_hit?(px, py)
          toggle_history_with_children!
          return
        end
        hit = history_buttons(@context_pane_x).find do |b|
          px >= b[0] && px < b[0] + b[2] && py >= b[1] && py < b[1] + b[3]
        end
        if hit
          item = history_items[hit[4]]
          item.restore ? restore_history_entry!(item) : roll_back_history_entry!(item)
          return
        end
        if i = history_entry_at(px, py)
          view_history_entry!(history_items[i])
        end
      end

      def history_toggle_hit?(px : Int32, py : Int32) : Bool
        @panes.context.contains_x?(px) && py >= {history_top, context_view_top}.max && py < history_top + ROW_HEIGHT
      end

      private def draw_history_side(x : Int32) : Nil
        @drawn_history.clear
        top = history_top
        bx = x + CONTEXT_PAD + 3
        by = top + (ROW_HEIGHT - HISTORY_BOX) // 2
        if @settings.history_with_children
          Raylib.draw_rectangle(bx, by, HISTORY_BOX, HISTORY_BOX, Chrome.text)
        else
          draw_thin_outline(bx, by, HISTORY_BOX, HISTORY_BOX, Chrome.text)
        end
        draw_text(HISTORY_UNDER_LABEL, bx + HISTORY_BOX + 6, top + (ROW_HEIGHT - HISTORY_SMALL_SIZE) // 2,
          HISTORY_SMALL_SIZE, Chrome.text)
        record_region("context.history.under", x, top, @window_w - x, ROW_HEIGHT)
        @drawn_history << "#{@settings.history_with_children ? "[x]" : "[ ]"} #{HISTORY_UNDER_LABEL}"

        list = top + ROW_HEIGHT
        rows = history_rows
        if rows.empty?
          draw_history_empty(x, list)
        else
          draw_history_rows(x, list, rows)
        end
        record_region("context.history", x, list, @window_w - x, history_content_h - ROW_HEIGHT)
      end

      private def draw_history_empty(x : Int32, list : Int32) : Nil
        draw_text(HISTORY_EMPTY, x + CONTEXT_PAD, list + 10, HISTORY_BUTTON_SIZE, Chrome.hint)
        lines = wrap_history_words(HISTORY_EMPTY_HINT, context_row_width(x))
        lines.each_with_index do |line, i|
          draw_text(line, x + CONTEXT_PAD, list + 32 + i * 16, HISTORY_SMALL_SIZE, Chrome.hint)
        end
        @drawn_history << HISTORY_EMPTY
        @drawn_history << HISTORY_EMPTY_HINT
      end

      private def draw_history_rows(x : Int32, list : Int32, rows : Array(HistoryRow)) : Nil
        items = history_items
        buttons = history_buttons(x).to_h { |b| {b[4], b} }
        rows.each do |row|
          y = list + row.y
          if day = row.day
            draw_text(day, x + CONTEXT_PAD, y + 7, HISTORY_SMALL_SIZE, Chrome.hint)
            @drawn_history << day
            next
          end
          i = row.item.not_nil!
          item = items[i]
          button = buttons[i]?
          # The entry whose version the reading view shows (frame 5).
          if history_view_key == item.entry.seq
            Raylib.draw_rectangle(x + 1, y, @window_w - x - 1, HISTORY_ENTRY_H - 2, Palette.embed_band)
          end
          title = Footer.truncate("#{item.time}  #{item.title}", context_row_width(x)) { |s| measure_text(s, HISTORY_TITLE_SIZE) }
          draw_text(title, x + CONTEXT_PAD, y + 4, HISTORY_TITLE_SIZE, Chrome.text)
          room = (button ? button[0] - 4 : @window_w - CONTEXT_PAD) - (x + CONTEXT_PAD)
          detail = Footer.truncate(item.detail, room) { |s| measure_text(s, HISTORY_SMALL_SIZE) }
          draw_text(detail, x + CONTEXT_PAD, y + 24, HISTORY_SMALL_SIZE, Chrome.hint)
          line = "#{item.time} #{item.title} / #{item.detail}"
          if button
            draw_history_button(button)
            line += " [#{button[5]}]"
          end
          @drawn_history << line
        end
      end

      private def draw_history_button(button : {Int32, Int32, Int32, Int32, Int32, String}) : Nil
        bx, by, bw, bh, _, label = button
        Raylib.draw_rectangle(bx, by, bw, bh, Chrome.control)
        lw = measure_text(label, HISTORY_BUTTON_SIZE)
        draw_text(label, bx + (bw - lw) // 2, by + (bh - HISTORY_BUTTON_SIZE) // 2, HISTORY_BUTTON_SIZE, Chrome.text)
      end

      # `text` broken at spaces into lines no wider than `width`.
      private def wrap_history_words(text : String, width : Int32) : Array(String)
        lines = [] of String
        line = ""
        text.split(' ').each do |word|
          candidate = line.empty? ? word : "#{line} #{word}"
          if !line.empty? && measure_text(candidate, HISTORY_SMALL_SIZE) > width
            lines << line
            line = word
          else
            line = candidate
          end
        end
        lines << line unless line.empty?
        lines
      end
    end
  end
end
