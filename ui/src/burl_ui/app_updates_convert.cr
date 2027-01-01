require "./app_updates"
require "./updates_convert"

module Burl
  module UI
    # "Convert to task..." on an Updates row (plan 369 slice 5, REVIEW 1587;
    # frames C2, C3a, C3b and C4), in the main pane over the list. A
    # right-click on a row opens burl's context menu; "Convert to task..."
    # opens a picker of todo.txt notes; Enter writes one dated line, linked
    # back to the question, and the view stays with a strip that offers
    # "Open it". Not a mode, as the view is not one: the menu and the picker
    # are sub-states of the view, drawn last inside its pane, and the
    # picker's field takes the keys through the `inline-*` family
    # (`app_inline_field.cr`, field `:convert`) while it is up.
    #
    # Ruled by Paul on REVIEW 1587, 2026-11-22:
    # - **C-1** the picker selects the note you last converted into,
    #   remembered per notebook on this machine, and nothing the first time;
    # - **C-2** only the open-questions rows offer "Convert to task...", and
    #   every other row's menu is "Open" alone;
    # - **C-3** you stay in the view, and a strip names the note.
    #
    # Mechanics REVIEW 1587 left to the lane, chosen here: typing selects
    # the first match (a person who types has chosen to pick); "+ New todo
    # note..." makes a todo.txt note titled "Todo" beside the question's
    # note, and converts into it.
    @[Part("window")]
    class App
      UCONV_PICKER_W       = 380
      UCONV_PICKER_ROWS    =   3
      UCONV_PICKER_ROW_H   =  22
      UCONV_PICKER_HEAD    =  62
      UCONV_PICKER_FOOT    =  60
      UCONV_PICKER_FIELD_H =  24
      UCONV_STRIP_H        =  24
      UCONV_NEW_TITLE      = "Todo"
      UCONV_OPEN           = "uconv-open"
      UCONV_CONVERT        = "uconv-convert"

      @uconv_menu : RaylibWidgets::PopupMenu = RaylibWidgets::PopupMenu.new(row_height: CONTEXT_MENU_ROW_H, width: CONTEXT_MENU_WIDTH)
      # What the menu was opened on: the row's note, its question's line and
      # the question's words. Held from the menu to the picker to the write.
      @uconv_target : {Int64, Int32, String}? = nil
      @uconv_origin = {0, 0}
      @uconv_editor : RaylibWidgets::TextEditor? = nil
      @uconv_rows = [] of Burl::Note
      # An index into `@uconv_rows`, or `@uconv_rows.size` for "+ New todo
      # note...", or nil for nothing.
      @uconv_sel : Int32? = nil
      @uconv_top = 0
      @uconv_remembered : String? = nil
      # The note the last conversion wrote into, while its strip shows (C4).
      @uconv_strip : Burl::Note? = nil

      def uconv_menu_open? : Bool
        @uconv_menu.open?
      end

      def uconv_picker_open? : Bool
        !@uconv_editor.nil?
      end

      # Whatever of this is up goes with the view, the filter or a window.
      private def uconv_close_all! : Nil
        @uconv_menu.close
        @uconv_editor = nil
        @uconv_target = nil
        @uconv_rows = [] of Burl::Note
        @uconv_sel = nil
      end

      private def uconv_forget_strip! : Nil
        @uconv_strip = nil
      end

      # --- the menu (C2) -------------------------------------------------------

      # A right-click while the view is up (`#handle_right_click`): on a row
      # it opens the menu at the pointer, and anywhere else in the pane it
      # closes whatever was open. True when the view took the press, so the
      # spelling menu (`#open_spell_menu_at`, which opens only while a note
      # is edited) is not asked.
      def updates_right_click(px : Int32, py : Int32) : Bool
        return false unless @updates_open && in_body_pane?(px, py)
        uconv_close_all!
        hit = updates_targets.find do |h|
          next false unless h.target.row?
          x, y, w, h2 = h.rect
          px >= x && px < x + w && py >= y && py < y + h2
        end
        return true unless hit
        entries = [RaylibWidgets::PopupMenu::Entry.new("Open", UCONV_OPEN)]
        question = hit.line ? @updates_asking.find { |r| r.note_id == hit.note_id && r.line == hit.line }.try(&.question) : nil
        if (note_id = hit.note_id) && (line = hit.line) && question
          @uconv_target = {note_id, line, question}
          entries << RaylibWidgets::PopupMenu::Entry.new("Convert to task...", UCONV_CONVERT)
        end
        @uconv_origin = {px, py}
        @uconv_menu.open_at(px, py, entries)
        @uconv_hit = hit
        true
      end

      @uconv_hit : UpdatesHit? = nil

      # A press while the menu or the picker is up, offered before the
      # view's own targets. True when it was theirs, which is every press
      # while either is up: a press outside closes it and does nothing else.
      def uconv_press!(px : Int32, py : Int32) : Bool
        if @uconv_menu.open?
          hit = @uconv_hit
          action = @uconv_menu.click(px, py)
          @uconv_hit = nil
          case action
          when UCONV_OPEN
            hit.try { |h| open_updates_row!(h.note_id, h.line, h.remark_line) }
          when UCONV_CONVERT
            open_uconv_picker!
          else
            @uconv_target = nil
          end
          return true
        end
        if uconv_picker_open?
          row = uconv_picker_row_at(px, py)
          if row
            @uconv_sel = row
            uconv_commit!
          elsif !uconv_picker_bounds.try { |(x, y, w, h)| px >= x && px < x + w && py >= y && py < y + h }
            uconv_cancel!
          end
          return true
        end
        false
      end

      # --- the picker (C3a, C3b) ----------------------------------------------

      private def open_uconv_picker! : Nil
        @uconv_remembered = db_on_disk? ? UpdatesConvert.remembered(@settings, @db.path) : nil
        @uconv_editor = RaylibWidgets::TextEditor.new("")
        uconv_refilter!
        # C-1: the note last converted into, preselected when it is listed.
        remembered = @uconv_remembered
        @uconv_sel = remembered ? @uconv_rows.index { |n| n.stable_id == remembered } : nil
        uconv_keep_selection_visible!
      end

      # The rows for what has been typed. Typing selects the first match.
      private def uconv_refilter!(typed : Bool = false) : Nil
        text = @uconv_editor.try(&.text) || ""
        @uconv_rows = UpdatesConvert.todo_notes(@notes, text)
        @uconv_top = 0
        @uconv_sel = @uconv_rows.empty? ? nil : 0 if typed
      end

      private def uconv_visible_rows : Int32
        {@uconv_rows.size, UCONV_PICKER_ROWS}.min
      end

      private def uconv_keep_selection_visible! : Nil
        sel = @uconv_sel || return
        return if sel >= @uconv_rows.size
        @uconv_top = sel if sel < @uconv_top
        @uconv_top = sel - UCONV_PICKER_ROWS + 1 if sel >= @uconv_top + UCONV_PICKER_ROWS
        @uconv_top = @uconv_top.clamp(0, {@uconv_rows.size - UCONV_PICKER_ROWS, 0}.max)
      end

      # The box's top-left, kept inside the pane: it hangs where the menu was.
      private def uconv_picker_bounds : Tuple(Int32, Int32, Int32, Int32)?
        return nil unless uconv_picker_open?
        h = UCONV_PICKER_HEAD + (uconv_visible_rows) * UCONV_PICKER_ROW_H + UCONV_PICKER_FOOT
        ox, oy = @uconv_origin
        x = ox.clamp(@body_pane_x + 4, {@body_pane_x + @body_pane_width - UCONV_PICKER_W - 4, @body_pane_x + 4}.max)
        y = oy.clamp(4, {content_h - h - 4, 4}.max)
        {x, y, UCONV_PICKER_W, h}
      end

      # The list's slot under (`px`, `py`): a row's index into `@uconv_rows`,
      # or `@uconv_rows.size` for "+ New todo note...".
      private def uconv_picker_row_at(px : Int32, py : Int32) : Int32?
        x, y, w, _ = uconv_picker_bounds || return nil
        return nil unless px >= x && px < x + w
        slot = (py - (y + UCONV_PICKER_HEAD)) // UCONV_PICKER_ROW_H
        return nil if py < y + UCONV_PICKER_HEAD || slot > uconv_visible_rows
        slot == uconv_visible_rows ? @uconv_rows.size : @uconv_top + slot
      end

      # Up and Down (`inline-up`, `inline-down`): the selection moves one
      # slot, from nothing to the first, and stops at either end.
      private def uconv_step!(delta : Int32) : Nil
        last = @uconv_rows.size
        @uconv_sel = case sel = @uconv_sel
                     when nil then delta > 0 ? 0 : last
                     else          (sel + delta).clamp(0, last)
                     end
        uconv_keep_selection_visible!
      end

      def uconv_type_char(ch : Char) : Nil
        editor = @uconv_editor || return
        return if ch == '\n' || ch == '\r'
        editor.insert_char(ch)
        uconv_refilter!(typed: true)
      end

      # Backspace and Delete through the inline verbs change the text under
      # `#uconv_refilter!`'s feet; called after any frame that did.
      private def uconv_text_changed!(before : String) : Nil
        uconv_refilter!(typed: true) if (@uconv_editor.try(&.text) || "") != before
      end

      def uconv_cancel! : Nil
        uconv_close_all!
      end

      # Enter, or a press on a row. Nothing selected does nothing (C3a).
      def uconv_commit! : Nil
        sel = @uconv_sel || return
        target = @uconv_target || return
        todo = if sel < @uconv_rows.size
                 @uconv_rows[sel]
               else
                 uconv_new_todo_note(target[0])
               end
        uconv_close_all!
        uconv_write!(target, todo) if todo
      end

      private def uconv_new_todo_note(beside : Int64) : Burl::Note?
        parent = @notes.find(beside).try(&.parent_id)
        @notes.create(parent, UCONV_NEW_TITLE, format: Burl::Tasks::FORMAT)
      rescue Burl::Notes::TooManyNotesError
        nil
      end

      # C4: one line to the end of the todo note, and the strip.
      private def uconv_write!(target : {Int64, Int32, String}, todo : Burl::Note) : Nil
        note_id, line, question = target
        source = @notes.find(note_id) || return
        line_id = @notes.blocks.of(note_id)[line]?.try(&.stable_id) || return
        flush_body!
        @notes.append_body(todo.id, UpdatesConvert.line(question, source.stable_id, line_id, updates_now))
        reload_from_disk!
        if db_on_disk?
          UpdatesConvert.remember(@settings, @db.path, todo.stable_id)
          @settings.save
        end
        @uconv_strip = @notes.find(todo.id) || todo
        refresh_seen!
        refresh_updates!
      end

      # "Open it": the todo note, with '← Updates' on it as a row has.
      private def uconv_open_strip_note! : Nil
        note = @uconv_strip || return
        @uconv_strip = nil
        open_updates_note!(note.id)
      end

      # --- the keys -------------------------------------------------------------

      # The picker's keyboard, the table filter's way: Enter and Esc
      # through the inline chains, then the motions and deletion, then the
      # typed characters. True while the picker is up, so nothing else in
      # the tree answers.
      private def update_uconv_keys : Bool
        return false unless uconv_picker_open?
        unless @updates_open && @mode == Mode::Tree
          uconv_close_all!
          return false
        end
        before = @uconv_editor.try(&.text) || ""
        return dispatch_inline(Keys::Chain::InlineAccel, :convert) if key_input.mods.accel?
        return true if dispatch_inline(Keys::Chain::InlineCommit, :convert)
        dispatch_inline(Keys::Chain::InlineMotion, :convert)
        while (ch = Raylib.get_char_pressed) != 0
          uconv_type_char(ch.chr)
        end
        uconv_text_changed!(before)
        true
      end

      # --- the draw -------------------------------------------------------------

      # The strip under the last row (C4): a band holding where the task
      # went and "Open it" at the right. Its hit target is the link.
      private def uconv_strip_rect : Tuple(Int32, Int32, Int32, Int32)?
        return nil unless @uconv_strip
        x = body_text_x - 6
        rows = {updates_row_count - @updates_scroll, 0}.max
        shown = 0
        each_updates_row_band { |_, _| shown += 1 }
        y = UPDATES_ROWS_Y + updates_dy + {shown, rows}.min * UPDATES_ROW_PITCH + 2
        {x, y, updates_right - x, UCONV_STRIP_H}
      end

      private def uconv_open_link_rect : Tuple(Int32, Int32, Int32, Int32)?
        x, y, w, h = uconv_strip_rect || return nil
        lw = measure_text(UpdatesFace::OPEN_IT, UPDATES_LINE_PX)
        {x + w - 6 - lw, y, lw + 6, h}
      end

      private def updates_convert_targets(hits : Array(UpdatesHit)) : Nil
        if rect = uconv_open_link_rect
          hits << UpdatesHit.new(UpdatesTarget::ConvertOpen, rect)
        end
      end

      private def draw_updates_convert : Nil
        draw_uconv_strip
        draw_uconv_menu
        draw_uconv_picker
      end

      private def draw_uconv_strip : Nil
        note = @uconv_strip || return
        x, y, w, h = uconv_strip_rect || return
        Raylib.draw_rectangle(x, y, w, h, cleared_band)
        said = Footer.truncate(UpdatesFace.converted(note.title), w - 12 - measure_text(UpdatesFace::OPEN_IT, UPDATES_LINE_PX)) { |s| measure_text(s, UPDATES_LINE_PX) }
        updates_text(said, x + 6, y + 17, UPDATES_LINE_PX, Palette.text)
        lw = measure_text(UpdatesFace::OPEN_IT, UPDATES_LINE_PX)
        updates_text(UpdatesFace::OPEN_IT, x + w - 6 - lw, y + 17, UPDATES_LINE_PX, Palette.link)
        record_region("body.updates.convert_strip", x, y, w, h)
      end

      private def draw_uconv_menu : Nil
        return unless @uconv_menu.open?
        mx, my = @body_pointer_pinned || {Raylib.get_mouse_x, Raylib.get_mouse_y}
        @uconv_menu.clear_highlight
        if hover = @uconv_menu.index_at(mx, my)
          (hover + 1).times { @uconv_menu.move_highlight(1) }
        end
        draw_popup_menu(@uconv_menu)
        b = @uconv_menu.menu_bounds
        record_region("body.updates.menu", b.x, b.y, b.w, b.h)
      end

      private def draw_uconv_picker : Nil
        x, y, w, h = uconv_picker_bounds || return
        editor = @uconv_editor || return
        target = @uconv_target || return
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, Chrome.border)
        head = Footer.truncate(UpdatesFace.convert_head(target[2]), w - 20) { |s| measure_text(s, 12) }
        updates_text(head, x + 10, y + 20, 12, Chrome.hint)
        # The field: placeholder while empty, then what is typed and a caret.
        fx, fy, fw = x + 10, y + 30, w - 20
        Raylib.draw_rectangle(fx, fy, fw, UCONV_PICKER_FIELD_H, Palette.background)
        draw_thin_outline(fx, fy, fw, UCONV_PICKER_FIELD_H, Chrome.border)
        if editor.text.empty?
          updates_text(UpdatesFace::CONVERT_FIND, fx + 6, fy + 17, 13, Chrome.hint)
        else
          tw = updates_text(editor.text, fx + 6, fy + 17, 13, Palette.text)
          Raylib.draw_rectangle(fx + 6 + tw, fy + 4, 1, UCONV_PICKER_FIELD_H - 8, Palette.text)
        end
        ry = y + UCONV_PICKER_HEAD
        shown = uconv_visible_rows
        shown.times do |slot|
          i = @uconv_top + slot
          note = @uconv_rows[i]
          Raylib.draw_rectangle(x + 1, ry, w - 2, UCONV_PICKER_ROW_H, Chrome.selection) if @uconv_sel == i
          nw = updates_text(note.title, x + 10, ry + 16, 14, Palette.text)
          where = note.parent_id.try { |pid| @notes.find(pid).try(&.title) }
          if where
            tag = "in #{where}"
            tw = measure_text(tag, 11)
            updates_text(tag, x + w - 10 - tw, ry + 16, 11, Chrome.hint)
          end
          if @uconv_sel == i && note.stable_id == @uconv_remembered
            updates_text(UpdatesFace::LAST_USED, x + 10 + nw + 8, ry + 16, 11, Chrome.hint)
          end
          ry += UCONV_PICKER_ROW_H
        end
        Raylib.draw_rectangle(x + 1, ry, w - 2, UCONV_PICKER_ROW_H, Chrome.selection) if @uconv_sel == @uconv_rows.size
        updates_text(UpdatesFace::CONVERT_NEW, x + 10, ry + 16, 14, Palette.link)
        Raylib.draw_rectangle(x + 10, ry + 28, w - 20, 1, Chrome.border)
        hint = UpdatesFace::CONVERT_HINT
        updates_text(hint, x + w - 10 - measure_text(hint, 12), ry + 44, 12, Chrome.hint)
        record_region("body.updates.picker", x, y, w, h)
      end

      # --- script steps -----------------------------------------------------------
      #
      # `uconv-up`, `uconv-down` and `uconv-enter` call the verbs the
      # keyboard reaches through `inline-*`, so a scenario can press them.

      # The Updates view's fixtures: `remote-create-todo:<title>[:body]`, the
      # `uconv-*` steps and `attribute-last:`, and beside the first its sibling
      # `remote-create-as:<stable id>:<title>:<body>`; false for any other step.
      def run_updates_step?(step : String) : Bool
        if step.starts_with?("remote-create-todo:")
          # Plan 369 slice 5: a todo.txt note, the picker's fixture -- see
          # `#script_remote_create_todo!`.
          title, _, body = step[19..].partition(':')
          script_remote_create_todo!(title, body.gsub("\\n", "\n"))
        elsif step.starts_with?("remote-create-as:")
          # Plan 280 PREVIEWGAPS: a note created under a given id -- see
          # `#script_remote_create_as!`.
          stable_id, _, rest = step[17..].partition(':')
          title, _, body = rest.partition(':')
          script_remote_create_as!(stable_id, title, body.gsub("\\n", "\n"))
        elsif step.starts_with?("uconv-")
          script_uconv!(step)
        elsif step.starts_with?("attribute-last:")
          # Plan 369 slice 4: the last n writes re-attributed and re-timed, so
          # one note has several writers -- see `#script_attribute_last!`.
          script_attribute_last!(step[15..])
        else
          return false
        end
        true
      end

      def script_uconv!(step : String) : Nil
        case step
        when "uconv-up"    then uconv_step!(-1)
        when "uconv-down"  then uconv_step!(1)
        when "uconv-enter" then uconv_commit!
        else                    raise "unknown convert step #{step}"
        end
      end
    end
  end
end
