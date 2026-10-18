require "raylib-cr"
require "./app"
require "./note_find"

module Burl
  module UI
    # Ctrl+F in the open note (plan 410 slice 2), built to the frames Paul
    # approved on 2026-10-14: F1 (reading view), F2 (source view), F3 (no
    # matches), F4 (the query handed to the search drawer), F8 (a match in
    # a hidden done task) and F9 (a bound link's id is not searched), with
    # Revision 1's spacing.
    #
    # The bar is a state laid over the mode the note is in, not a mode of
    # its own: F1 and F2 keep the footer's `nav` and `src` chips, which a
    # mode would have changed. While it is open it has the keyboard
    # (`#host_mode_update` asks it first), and Esc gives the keyboard back
    # to exactly what had it, because nothing else moved.
    class App
      # F1: 36 px across the middle column, and the note moves down under
      # it rather than being covered. The scroll arithmetic counts whole
      # rows, so it gives up two.
      NOTE_FIND_BAR_H    = 36
      NOTE_FIND_BAR_ROWS = (NOTE_FIND_BAR_H + ROW_HEIGHT - 1) // ROW_HEIGHT
      NOTE_FIND_FIELD_W  = 264
      # F12: the Aa toggle between the field and the count. The field gave
      # up 36 px for it (300 in F1 r1), so the count, keys and button stay
      # where F1 r1 put them.
      NOTE_FIND_AA_W     =  28
      NOTE_FIND_FIELD_H  =  23
      NOTE_FIND_BUTTON_W = 104
      NOTE_FIND_HINTS    = "enter  shift+enter  esc"
      NOTE_FIND_BUTTON   = "all notes..."
      # The count, the keys and the button, at the chrome size the frames
      # drew them (13 px of SVG, which raylib's 14 matches).
      NOTE_FIND_CHROME_SIZE = 14

      # Paul, 2026-10-14 (plan 410): case-insensitive, with an Aa toggle in
      # the bar that makes it case-sensitive. This is the toggle's state,
      # off by default; the toggle itself is drawn only once its frame
      # (F12) is approved, so until then nothing turns it on.
      @note_find_case_sensitive = false

      # F1's match colours: every match tinted, the current one amber and
      # outlined.
      NOTE_FIND_MATCH        = Raylib::Color.new(r: 0xFF, g: 0xF0, b: 0x7A, a: 0xFF)
      NOTE_FIND_CURRENT      = Raylib::Color.new(r: 0xFF, g: 0xB9, b: 0x38, a: 0xFF)
      NOTE_FIND_CURRENT_EDGE = Raylib::Color.new(r: 0xB0, g: 0x78, b: 0x00, a: 0xFF)
      NOTE_FIND_BAR_FILL     = Raylib::Color.new(r: 0xEA, g: 0xEA, b: 0xEA, a: 0xFF)
      NOTE_FIND_BAR_RULE     = Raylib::Color.new(r: 0xC4, g: 0xC4, b: 0xC4, a: 0xFF)

      @note_find_open = false
      @note_find_field = RaylibWidgets::LineEdit.new
      @note_find_matches = [] of NoteFind::Match
      @note_find_current = 0
      # What the matches were computed from; a change recomputes them.
      @note_find_key : {String, Int64?, String, Bool, Bool, Bool}? = nil
      # F8. While matching, the reading view is built with every hidden done
      # task shown (`@note_find_reveal_all`), and records where each one it
      # would have hidden lies, as {markdown?, key, first offset, last
      # offset}. Drawing then shows only the current match's task.
      @note_find_reveal_all = false
      @note_find_reveal_md : Int32? = nil
      @note_find_reveal_todo : Int32? = nil
      @note_find_hidden = [] of {Bool, Int32, Int32, Int32}
      # Set by a step or a new query, spent by the next draw: scroll the
      # current match into view once, and leave the wheel alone otherwise.
      @note_find_scroll_pending = false
      @drawn_note_find_bands = [] of DrawnBand
      @drawn_note_find_current : DrawnBand? = nil

      def note_find_open? : Bool
        @note_find_open
      end

      # How far the bar pushes the body's content down (F1).
      def note_find_inset : Int32
        @note_find_open ? NOTE_FIND_BAR_H : 0
      end

      def note_find_rows : Int32
        @note_find_open ? NOTE_FIND_BAR_ROWS : 0
      end

      # Ctrl+F from the tree, the reading view or the editor. With no note
      # open there is nothing to search in, and the drawer opens instead
      # (slice 2's AC), empty, as Shift+Ctrl+F opens it.
      #
      # Only over the tree or the editor, the two modes the bar lives in
      # (`#host_mode_update` closes it in any other). Opened elsewhere, the
      # TASKS view for one, it was open until the next frame's update shut
      # it, and a key typed in between landed in its field, to come back
      # selected at the next Ctrl+F (plan 410's backlog, lane-smallfix).
      def open_note_find! : Nil
        return unless @mode == Mode::Tree || @mode == Mode::EditBody
        unless @body_note_id
          open_search!
          return
        end
        # A second Ctrl+F while the bar is open selects the query, so typing
        # replaces it, as it does in the browsers this is modelled on.
        if @note_find_open
          @note_find_field.select_all
          return
        end
        @note_find_open = true
        @note_find_field.select_all
        @note_find_key = nil
        @note_find_scroll_pending = true
        while Raylib.get_char_pressed != 0
        end
      end

      # Esc: the bar goes, the tints go, a revealed done task hides again
      # (F8), and the keyboard is back where it was. In the editor the caret
      # stays on the match it was moved to (F2).
      def close_note_find! : Nil
        @note_find_open = false
        @note_find_reveal_md = nil
        @note_find_reveal_todo = nil
        @note_find_matches.clear
        @note_find_key = nil
      end

      # Enter and Shift+Enter (F1), wrapping at the ends.
      def step_note_find!(delta : Int32) : Nil
        refresh_note_find!
        return if @note_find_matches.empty?
        @note_find_current = NoteFind.step(@note_find_current, @note_find_matches.size, delta)
        land_note_find!
      end

      # F4: "all notes..." (or Shift+Ctrl+F while the bar is open) hands the
      # query to the search drawer, typed and submitted, and the bar closes.
      def note_find_everywhere! : Nil
        query = @note_find_field.text
        close_note_find!
        open_search!
        @search_field.set(query)
        submit_search!
      end

      def note_find_type_char(ch : Char) : Nil
        return unless @note_find_field.insert_char(ch)
        note_find_changed!
      end

      # The field changed (typed, deleted, pasted): new matches, and the
      # first one current.
      def note_find_changed! : Nil
        @note_find_key = nil
        @note_find_current = 0
        refresh_note_find!
        land_note_find!
      end

      # The keyboard and the mouse while the bar is open. Returns whether it
      # took the frame; a press outside the bar closes it and is answered by
      # the mode underneath, so a click on the tree or the note still does
      # what it always did.
      def update_note_find : Bool
        if Raylib::MouseButton::Left.pressed?
          mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
          if note_find_button_hit?(mx, my)
            @actions["note-find-everywhere"].call
            return true
          end
          if note_find_aa_hit?(mx, my)
            @actions["note-find-case"].call
            return true
          end
          unless note_find_bar_hit?(mx, my)
            @actions["note-find-close"].call
            return false
          end
        end
        wheel = Raylib.get_mouse_wheel_move
        if wheel != 0 && in_body_pane?(Raylib.get_mouse_x, Raylib.get_mouse_y)
          @body_scroll.scroll(-(wheel * 3).to_i)
        end
        if Raylib::KeyboardKey::Escape.pressed?
          @actions["note-find-close"].call
          return true
        end
        if Raylib::KeyboardKey::Enter.pressed? || Raylib::KeyboardKey::KpEnter.pressed?
          @actions[@shift_down.call ? "note-find-prev" : "note-find-next"].call
          return true
        end
        # Alt+C flips Aa (F12; VS Code's key for the same toggle).
        if @alt_down.call && Raylib::KeyboardKey::C.pressed?
          @actions["note-find-case"].call
          return true
        end
        if @accel_down.call
          if Raylib::KeyboardKey::F.pressed?
            @actions[@shift_down.call ? "note-find-everywhere" : "note-find"].call
            return true
          end
          update_text_field_accel
          return true
        end
        update_text_field_keys
        while (code = Raylib.get_char_pressed) != 0
          note_find_type_char(code.chr)
        end
        true
      end

      # Ctrl+G's `:n` (plan 410, frame F11): the caret to the start of line
      # `line` of the open note, counted from 1 over the source, in the view
      # the note is shown in -- the reading caret, scrolled into view, or the
      # editor's.
      def jump_to_line!(line : Int32) : Nil
        offset = body_text.split('\n')[0, line - 1].sum { |l| l.size + 1 }
        if lines = read_caret_lines
          read_focus_at!(offset)
          if stop = read_caret_stop(lines, offset)
            @body_scroll.update(lines.size, body_visible_rows)
            @body_scroll.ensure_visible(stop.row)
          end
        else
          @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(line - 1, 0))
        end
      end

      # --- matching ------------------------------------------------------

      # Recompute the matches when what they were computed from has moved:
      # the query, the note, its text, the view, or the hide-done state.
      # The whole text, never its size: an edit of the same length (an
      # agent's, over the MCP, while the bar is open) left the matches on
      # text that was gone (burl-3a, N1). The cost is one more comparison
      # of the body per frame while the bar is open; `body_text`'s memo
      # (`BodyMemo`) already compares the buffer line by line every frame.
      private def refresh_note_find! : Nil
        return unless @note_find_open
        reading = !editing_body? && !structured_body_lines.nil?
        key = {@note_find_field.text, @body_note_id, body_text, reading,
               hide_completed_tasks?, @note_find_case_sensitive}
        return if key == @note_find_key
        @note_find_key = key
        text = reading ? note_find_reading_text : note_find_source_text
        @note_find_matches = text ? NoteFind.matches(text, @note_find_field.text, @note_find_case_sensitive) : [] of NoteFind::Match
        @note_find_current = @note_find_current.clamp(0, {@note_find_matches.size - 1, 0}.max)
      end

      # The reading view's text: what it draws, every hidden done task
      # included so its matches are counted (F8), never a bound link's id
      # (F9: the renderers never draw one).
      private def note_find_reading_text : NoteFind::Text?
        @note_find_reveal_all = true
        lines = structured_body_lines
        @note_find_reveal_all = false
        return nil unless lines
        drawn = Set(Int32).new
        lines.each { |line| line.spans.each { |span| span.src.try &.each { |o| drawn << o if o >= 0 } } }
        NoteFind.drawn_text(body_text, drawn)
      end

      # The source view's text: the buffer as written, less the ids
      # `BodyDisplay` hides (F2, F9).
      private def note_find_source_text : NoteFind::Text
        start = 0
        lines = (0...@body_editor.line_count).map do |row|
          line = @body_editor.line(row)
          runs = body_hidden_runs[row]? || BodyDisplay::NONE
          shown = BodyDisplay.visible(line, runs)
          offsets = (0...shown.size).map { |col| start + BodyDisplay.buffer_col(runs, col) }
          start += line.size + 1
          {shown, offsets}
        end
        NoteFind.lines_text(lines)
      end

      # The current match is where the reader goes: in the reading view its
      # hidden done task is revealed (F8), in the source view the caret
      # moves to its end (F2), and either way it scrolls into view once.
      private def land_note_find! : Nil
        @note_find_reveal_md = nil
        @note_find_reveal_todo = nil
        @note_find_scroll_pending = true
        return unless match = @note_find_matches[@note_find_current]?
        if !editing_body? && structured_body_lines
          if item = @note_find_hidden.find { |(_, _, lo, hi)| match[0] >= lo && match[0] <= hi }
            markdown, key, _, _ = item
            markdown ? (@note_find_reveal_md = key) : (@note_find_reveal_todo = key)
          end
        else
          @body_editor.move_to(body_pos_of(match[1]))
        end
      end

      # Whether a done task the filter hides is shown anyway: all of them
      # while matching, the current match's one while drawing (F8).
      def note_find_shows_md?(line : Int32) : Bool
        @note_find_reveal_all || @note_find_reveal_md == line
      end

      # A done task Hide done takes out of `#append_list`'s reading view.
      # An embedded one stays: the filter is the host's (plan note 188).
      # Here rather than in `app_markdown.cr`, which is at its 500-line
      # limit.
      def md_done_hidden?(item : Markdown::Node) : Bool
        !@md_embedding && hide_completed_tasks? && item.tasklist_item? && item.tasklist_item_checked?
      end

      # Whether `#append_list` draws an item: always, unless Hide done
      # takes it and find has not asked for it back (F8).
      def note_find_draws_md?(item : Markdown::Node) : Bool
        !md_done_hidden?(item) || note_find_shows_md?(item.tasklist_item_line)
      end

      def note_find_shows_todo?(index : Int32) : Bool
        @note_find_reveal_all || @note_find_reveal_todo == index
      end

      # Called by a renderer for a done task it drew only because find
      # asked: where it lies in the source, from the spans it appended.
      def note_find_record_hidden(markdown : Bool, key : Int32, lines : Array(StyledLine), first : Int32) : Nil
        return unless @note_find_reveal_all
        offsets = lines[first..].flat_map { |l| l.spans.flat_map { |s| s.src || [] of Int32 } }.select(&.>=(0))
        return if offsets.empty?
        @note_find_hidden << {markdown, key, offsets.min, offsets.max}
      end

      # Part of the reading view's memo key: what find shows that the
      # filter would hide.
      def note_find_reveal_key : {Bool, Int32?, Int32?}
        {@note_find_reveal_all, @note_find_reveal_md, @note_find_reveal_todo}
      end

      def note_find_reset_hidden! : Nil
        @note_find_hidden.clear if @note_find_reveal_all
      end

      # --- drawing -------------------------------------------------------

      # Behind the reading view's text (before `#draw_structured`), the
      # rectangles of every match on screen; the current one scrolled to
      # once after a step.
      def draw_note_find_reading(lines : Array(StyledLine)) : Nil
        @drawn_note_find_bands.clear
        @drawn_note_find_current = nil
        return unless @note_find_open
        refresh_note_find!
        if @note_find_scroll_pending && (match = @note_find_matches[@note_find_current]?)
          if first = read_selection_rows(lines, match[0], match[1]).first?
            @body_scroll.update(lines.size, body_visible_rows)
            @body_scroll.ensure_visible(first[0])
          end
          @note_find_scroll_pending = false
        end
        @note_find_matches.each_with_index do |(from, to), i|
          read_selection_rows(lines, from, to).each do |(row, x, w)|
            next unless y = read_row_y(row)
            note_find_band(body_text_x + x, y, w, ROW_HEIGHT, i == @note_find_current)
          end
        end
      end

      # The source view's matches as display ranges, for the row loop that
      # paints the selection (`#draw_body_pane`), current flagged.
      def note_find_display_ranges : Array({RaylibWidgets::TextEditor::Pos, RaylibWidgets::TextEditor::Pos, Bool})
        @drawn_note_find_bands.clear
        @drawn_note_find_current = nil
        ranges = [] of {RaylibWidgets::TextEditor::Pos, RaylibWidgets::TextEditor::Pos, Bool}
        return ranges unless @note_find_open
        refresh_note_find!
        @note_find_scroll_pending = false
        @note_find_matches.each_with_index do |(from, to), i|
          ranges << {display_pos(body_pos_of(from)), display_pos(body_pos_of(to)), i == @note_find_current}
        end
        ranges
      end

      def note_find_band(x : Int32, y : Int32, w : Int32, h : Int32, current : Bool) : Nil
        Raylib.draw_rectangle(x, y, w, h, current ? NOTE_FIND_CURRENT : NOTE_FIND_MATCH)
        band = DrawnBand.new(x: x, y: y, w: w, h: h)
        @drawn_note_find_bands << band
        if current
          draw_thin_outline(x, y, w, h, NOTE_FIND_CURRENT_EDGE)
          @drawn_note_find_current = band
        end
      end

      private def note_find_bar_x : Int32
        @panes.divider.x + @panes.divider.w
      end

      private def note_find_bar_w : Int32
        @panes.context.x - note_find_bar_x
      end

      private def note_find_field_rect : {Int32, Int32, Int32, Int32}
        # At the body pane's own left edge, where F1 r1 draws it (400 at
        # 1280 wide), not the text's inset. Narrower than the frames, the
        # keys go, then the button, then the field shrinks to 60 px (F10);
        # Aa and the count keep their place (F12b).
        room = note_find_avail - 8 - NOTE_FIND_AA_W - 12 - note_find_count_w - 10
        room -= NOTE_FIND_BUTTON_W + 16 if note_find_button?
        {@body_pane_x, 6, room.clamp(60, NOTE_FIND_FIELD_W), NOTE_FIND_FIELD_H}
      end

      private def note_find_avail : Int32
        note_find_bar_w - (@body_pane_x - note_find_bar_x)
      end

      # Aa, then the count: 8 and 12 px after a full-width field (F12), 4
      # and 8 after a shrunk one (F12b).
      private def note_find_aa_rect : {Int32, Int32, Int32, Int32}
        fx, _, fw, _ = note_find_field_rect
        {fx + fw + (fw >= NOTE_FIND_FIELD_W ? 8 : 4), 7, NOTE_FIND_AA_W, 21}
      end

      private def note_find_count_x : Int32
        ax, _, aw, _ = note_find_aa_rect
        _, _, fw, _ = note_find_field_rect
        ax + aw + (fw >= NOTE_FIND_FIELD_W ? 12 : 8)
      end

      private def note_find_aa_hit?(mx : Int32, my : Int32) : Bool
        x, y, w, h = note_find_aa_rect
        mx >= x && mx < x + w && my >= y && my < y + h
      end

      # F12: flip case sensitivity and count again from the first match.
      def toggle_note_find_case! : Nil
        @note_find_case_sensitive = !@note_find_case_sensitive
        note_find_changed!
      end

      # The widest the count gets (`no matches`), so the field never sits
      # under it.
      private def note_find_count_w : Int32
        measure_text(NoteFind.label("x", 0, 0), NOTE_FIND_CHROME_SIZE)
      end

      # Whether `all notes...` fits beside a 60 px field and the count; when
      # it does not, Shift+Ctrl+F still hands the query on (F4). Not drawn
      # in any frame: the frames are 1280 wide.
      private def note_find_button? : Bool
        note_find_avail >= 60 + 8 + NOTE_FIND_AA_W + 12 + note_find_count_w + 16 + NOTE_FIND_BUTTON_W + 10
      end

      private def note_find_button_rect : {Int32, Int32, Int32, Int32}
        {note_find_bar_x + note_find_bar_w - NOTE_FIND_BUTTON_W - 10, 7, NOTE_FIND_BUTTON_W, 21}
      end

      private def note_find_bar_hit?(mx : Int32, my : Int32) : Bool
        mx >= note_find_bar_x && mx < note_find_bar_x + note_find_bar_w && my >= 0 && my < NOTE_FIND_BAR_H
      end

      private def note_find_button_hit?(mx : Int32, my : Int32) : Bool
        return false unless note_find_button?
        x, y, w, h = note_find_button_rect
        mx >= x && mx < x + w && my >= y && my < y + h
      end

      # F1 r1: the field, the count, the keys and "all notes...", across
      # the top of the middle column. The keys are left out when the column
      # is too narrow to hold them clear of the count.
      def draw_note_find_bar : Nil
        return unless @note_find_open
        bx, bw = note_find_bar_x, note_find_bar_w
        Raylib.draw_rectangle(bx, 0, bw, NOTE_FIND_BAR_H, NOTE_FIND_BAR_FILL)
        record_region("body.note_find", bx, 0, bw, NOTE_FIND_BAR_H)
        Raylib.draw_rectangle(bx, NOTE_FIND_BAR_H - 1, bw, 1, NOTE_FIND_BAR_RULE)
        fx, fy, fw, fh = note_find_field_rect
        Raylib.draw_rectangle(fx, fy, fw, fh, Raylib::WHITE)
        draw_thin_outline(fx, fy, fw, fh, Chrome.ink)
        text_y = fy + (fh - @settings.font_size) // 2
        draw_boxed_line_edit(@note_find_field, "body.note_find.field", {fx, fy, fw, fh},
          fx + 6, text_y, @settings.font_size)
        refresh_note_find!
        label = NoteFind.label(@note_find_field.text, @note_find_matches.size, @note_find_current)
        ax, ay, aw, ah = note_find_aa_rect
        Raylib.draw_rectangle(ax, ay, aw, ah, HIGHLIGHT) if @note_find_case_sensitive
        draw_thin_outline(ax, ay, aw, ah, Chrome.ink)
        draw_text("Aa", ax + 5, (NOTE_FIND_BAR_H - NOTE_FIND_CHROME_SIZE) // 2, NOTE_FIND_CHROME_SIZE, Chrome.ink)
        count_x = note_find_count_x
        label_y = (NOTE_FIND_BAR_H - NOTE_FIND_CHROME_SIZE) // 2
        draw_text(label, count_x, label_y, NOTE_FIND_CHROME_SIZE, @note_find_matches.empty? ? Chrome.hint : Chrome.ink)
        return unless note_find_button?
        ux, uy, uw, uh = note_find_button_rect
        hints_x = count_x + 88
        if hints_x + measure_text(NOTE_FIND_HINTS, NOTE_FIND_CHROME_SIZE) + 8 <= ux
          draw_text(NOTE_FIND_HINTS, hints_x, label_y, NOTE_FIND_CHROME_SIZE, Chrome.hint)
        end
        draw_thin_outline(ux, uy, uw, uh, Chrome.ink)
        draw_text(NOTE_FIND_BUTTON, ux + 8, label_y, NOTE_FIND_CHROME_SIZE, Chrome.ink)
      end
    end
  end
end
