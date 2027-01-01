require "./app"
require "./key_bindings"
require "./app_key_bindings_change"

module Burl
  module UI
    # The key bindings view, `Mode::KeyBindings` (plan 1501 slice 3-2,
    # frames KB1, KB2, KB3 and KB8 on note 1520, approved by Paul). It
    # opens from Settings' "Key bindings..." row and lists every key in the
    # live table (`KeyBindings.groups`), filtered as you type and by the
    # All, Reading, Editing and Dialogs chips. Changing a key (KB4 to KB6,
    # slice 3-3) is app_key_bindings_change.cr.
    @[Part("window")]
    class App
      KB_MAX_W   = 880
      KB_MAX_H   = 700
      KB_MARGIN  =   8
      KB_PAD     =  16
      KB_ROW_H   =  26
      KB_FIELD_W = 500
      KB_FIELD_H =  26
      KB_TEXT    =  14
      KB_SMALL   =  13
      KB_KEYS_X  = 400 # KB2's columns at its 880 px width; narrower panels scale them
      KB_FROM_X  = 640
      KB_LIST_Y  = 110
      KB_FOOT_H  =  60 # the message line (KB5, KB6) and the hint below the list
      KB_CHIPS   = {"All" => 42, "Reading" => 74, "Editing" => 74, "Dialogs" => 74}

      @kb_filter = RaylibWidgets::LineEdit.new
      @kb_category = KeyBindings::Category::All
      @kb_selected = 0
      # The selected key within the selected row (slice 3-3, ruling 1).
      @kb_chip = 0
      @kb_top = 0

      def key_bindings_bounds : Tuple(Int32, Int32, Int32, Int32)
        w = {KB_MAX_W, @window_w - 2 * KB_MARGIN}.min
        h = {KB_MAX_H, content_h - 2 * KB_MARGIN}.min
        {(@window_w - w) // 2, (content_h - h) // 2, w, h}
      end

      # The view's state as it opens (KB1): the filter empty, All, the first
      # row selected, every time. `#open_key_bindings!` (app_actions_modes.cr)
      # calls it and sets the mode there, where the mode is written.
      private def kb_start! : Nil
        @settings_menu.close
        @kb_filter.clear
        @kb_category = KeyBindings::Category::All
        kb_select!(0, 0)
        @kb_top = 0
        kb_change_reset!
      end

      # The groups as the filter and the chip narrow them.
      private def kb_groups : Array(KeyBindings::Group)
        overrides = @settings.key_overrides || {} of String => String
        all = KeyBindings.groups(@keymap, Keys::Keymap.default, overrides)
        KeyBindings.filter(all, @kb_filter.text, @kb_category)
      end

      # The list as drawn, one entry per line: a group's title (no row) or
      # a row.
      private def kb_lines(groups : Array(KeyBindings::Group)) : Array({String, KeyBindings::Row?})
        lines = [] of {String, KeyBindings::Row?}
        groups.each do |group|
          lines << {group.title, nil}
          group.rows.each { |row| lines << {row.label, row} }
        end
        lines
      end

      private def kb_row_count(groups : Array(KeyBindings::Group)) : Int32
        groups.sum(&.rows.size)
      end

      private def kb_visible_lines : Int32
        _x, _y, _w, h = key_bindings_bounds
        {(h - KB_LIST_Y - KB_FOOT_H) // KB_ROW_H, 1}.max
      end

      # `"key-bindings-up"` and the other motions: the selection moves by
      # rows (a group's title is not a stop) and the list scrolls to keep
      # it in view.
      private def kb_move!(delta : Int32) : Nil
        groups = kb_groups
        count = kb_row_count(groups)
        return if count == 0
        @kb_selected = (@kb_selected + delta).clamp(0, count - 1)
        @kb_chip = 0
        kb_scroll_to_selection!(groups)
      end

      private def kb_scroll_to_selection!(groups : Array(KeyBindings::Group)) : Nil
        line = kb_line_of_selection(groups)
        visible = kb_visible_lines
        @kb_top = line if line < @kb_top
        @kb_top = line - visible + 1 if line >= @kb_top + visible
        # The group's title above the first row stays in view with it.
        @kb_top = 0 if @kb_top == 1 && line == 1
      end

      private def kb_line_of_selection(groups : Array(KeyBindings::Group)) : Int32
        seen = 0
        kb_lines(groups).each_with_index do |(_text, row), index|
          next unless row
          return index if seen == @kb_selected
          seen += 1
        end
        0
      end

      # `"key-bindings-next-chip"` and `"key-bindings-prev-chip"`.
      private def kb_step_chip!(delta : Int32) : Nil
        values = KeyBindings::Category.values
        @kb_category = values[(values.index!(@kb_category) + delta) % values.size]
        kb_reset_list!
      end

      # A typed character, from the keyboard or a scenario's `type:` step:
      # into the filter, and the list starts over at its first match.
      def kb_type_char(ch : Char) : Nil
        kb_reset_list! if @kb_filter.insert_char(ch)
      end

      # The selection, row and key, written here only (`checks.burl-seams`):
      # app_key_bindings_change.cr picks a key and presses a row's button
      # through it.
      private def kb_select!(row : Int32, chip : Int32) : Nil
        @kb_selected = row
        @kb_chip = chip
      end

      # The filter or the chip changed: the selection and the scroll start
      # over, so the first match is selected.
      private def kb_reset_list! : Nil
        @kb_selected = 0
        @kb_top = 0
        @kb_chip = 0
      end

      private def key_bindings_actions : Hash(String, Proc(Nil))
        verb_table({
          "key-bindings"           => -> { open_key_bindings! },
          "key-bindings-up"        => -> { kb_move!(-1) },
          "key-bindings-down"      => -> { kb_move!(1) },
          "key-bindings-page-up"   => -> { kb_move!(-kb_visible_lines) },
          "key-bindings-page-down" => -> { kb_move!(kb_visible_lines) },
          "key-bindings-next-chip" => -> { kb_step_chip!(1) },
          "key-bindings-prev-chip" => -> { kb_step_chip!(-1) },
        })
      end

      private def update_key_bindings : Nil
        # A key waiting for its press takes every key, Escape included.
        return kb_update_capture if @kb_capture
        return if dispatch_keys(Keys::Chain::KeyBindingsCommit) { |row| fire!(row); true }
        before = @kb_filter.text
        if key_input.mods.accel?
          update_text_field_accel
        else
          # The field router reads Left, Right and Delete too; a frame this
          # chain took is not also the field's (Alt+Left ignores Alt there).
          # Delete puts back a default only while the filter is empty.
          took = dispatch_keys(Keys::Chain::KeyBindingsKeys) do |row|
            next false if row.action == "key-bindings-default" && !@kb_filter.empty?
            fire!(row)
            true
          end
          update_text_field_keys unless took
          while (ch = Raylib.get_char_pressed) != 0
            type_char(ch.chr)
          end
        end
        kb_reset_list! unless @kb_filter.text == before
        kb_wheel!
        key_bindings_click(Raylib.get_mouse_x, Raylib.get_mouse_y) if Raylib::MouseButton::Left.pressed?
      end

      private def kb_wheel! : Nil
        wheel = Raylib.get_mouse_wheel_move
        return if wheel == 0
        lines = kb_lines(kb_groups).size
        # A touchpad sends fractions of a notch; round, so they still scroll.
        @kb_top = (@kb_top - (wheel * 3).round.to_i).clamp(0, {lines - kb_visible_lines, 0}.max)
      end

      # A press on a chip chooses it; a press on a row selects it.
      def key_bindings_click(px : Int32, py : Int32) : Nil
        kb_chip_rects.each do |(category, x, y, w, h)|
          next unless px >= x && px < x + w && py >= y && py < y + h
          @kb_category = category
          kb_reset_list!
          return
        end
        x, y, w, _h = key_bindings_bounds
        return unless px >= x && px < x + w
        line = @kb_top + (py - (y + KB_LIST_Y)) // KB_ROW_H
        return if py < y + KB_LIST_Y || line >= @kb_top + kb_visible_lines
        seen = 0
        kb_lines(kb_groups).each_with_index do |(_text, row), index|
          next unless row
          if index == line
            return if kb_button_click?(px, py, y + KB_LIST_Y + (index - @kb_top) * KB_ROW_H, seen, row)
            @kb_selected = seen
            @kb_chip = 0
            return
          end
          seen += 1
        end
      end

      private def kb_field_w(w : Int32) : Int32
        chips = KB_CHIPS.values.sum + 6 * (KB_CHIPS.size - 1)
        {KB_FIELD_W, w - 2 * KB_PAD - 20 - chips}.min
      end

      private def kb_chip_rects : Array({KeyBindings::Category, Int32, Int32, Int32, Int32})
        x, y, w, _h = key_bindings_bounds
        cx = x + KB_PAD + kb_field_w(w) + 20
        rects = [] of {KeyBindings::Category, Int32, Int32, Int32, Int32}
        KB_CHIPS.each_with_index do |(_label, chip_w), index|
          rects << {KeyBindings::Category.values[index], cx, y + 46, chip_w, 22}
          cx += chip_w + 6
        end
        rects
      end

      private def draw_key_bindings : Nil
        x, y, w, h = key_bindings_bounds
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, Chrome.border)
        record_thin_outline("panel.key_bindings.border", x, y, w, h)
        draw_text_at("Key bindings", (x + KB_PAD).to_f32, y + 16, 18, Chrome.text, Fonts::Face::Bold)
        kb_draw_summary(x, y, w)
        kb_draw_filter(x, y, w)
        groups = kb_groups
        if groups.empty?
          draw_text_at(%(No action or key matches "#{@kb_filter.text}". Backspace widens the filter.),
            (x + KB_PAD + 8).to_f32, y + KB_LIST_Y + 18, KB_TEXT, Chrome.hint)
          kb_draw_footer(x, y, w, h, "Esc closes")
          return
        end
        kb_draw_heads(x, y, w)
        kb_draw_lines(groups, x, y, w)
        if message = @kb_message
          text = Footer.truncate(message, w - 2 * KB_PAD) { |s| measure_text(s, KB_SMALL) }
          draw_text_at(text, (x + KB_PAD + 8).to_f32, y + h - 48, KB_SMALL, Chrome.text)
        end
        kb_draw_footer(x, y, w, h, kb_footer_hint)
      end

      # Top right (KB2): the theme, its key count, and yours when you
      # have any. A theme carries no keys until slice 4.
      private def kb_draw_summary(x : Int32, y : Int32, w : Int32) : Nil
        text = "theme: #{settings_theme.name}  -  0 overrides"
        mine = KeyBindings.yours_count(@settings.key_overrides || {} of String => String, Keys::Keymap.default)
        text += "  -  #{mine} of yours" if mine > 0
        tw = measure_text(text, KB_SMALL)
        draw_text_at(text, (x + w - KB_PAD - tw).to_f32, y + 20, KB_SMALL, Chrome.hint)
      end

      private def kb_draw_filter(x : Int32, y : Int32, w : Int32) : Nil
        fx, fy, fw = x + KB_PAD, y + 44, kb_field_w(w)
        draw_thin_outline(fx, fy, fw, KB_FIELD_H, Chrome.border_quiet)
        record_region("panel.key_bindings.filter", fx, fy, fw, KB_FIELD_H)
        if @kb_filter.empty?
          hint = Footer.truncate("Type to filter by key or action", fw - 20) { |s| measure_text(s, KB_TEXT) }
          draw_text_at(hint, (fx + 8).to_f32, fy + 6, KB_TEXT, Chrome.hint)
          Raylib.draw_rectangle(fx + 8, fy + 6, FIND_CARET_W, KB_TEXT, find_caret_color)
        else
          draw_line_edit(@kb_filter, fx + 8, fy + 6, KB_TEXT, width: fw - 16)
        end
        kb_chip_rects.each_with_index do |(category, cx, cy, cw, ch), index|
          Raylib.draw_rectangle(cx, cy, cw, ch, category == @kb_category ? Chrome.selection : Chrome.control)
          draw_thin_outline(cx, cy, cw, ch, Chrome.border_quiet)
          draw_text_at(KB_CHIPS.keys[index], (cx + 9).to_f32, cy + 4, KB_SMALL, Chrome.text)
        end
      end

      private def kb_draw_heads(x : Int32, y : Int32, w : Int32) : Nil
        keys_x, from_x = kb_columns(w)
        {"ACTION" => KB_PAD + 8, "KEYS" => keys_x, "FROM" => from_x}.each do |label, dx|
          draw_text_at(label, (x + dx).to_f32, y + 82, KB_SMALL, Chrome.hint)
        end
        Raylib.draw_rectangle(x + KB_PAD, y + 98, w - 2 * KB_PAD, 1, Chrome.border_quiet)
      end

      private def kb_draw_lines(groups : Array(KeyBindings::Group), x : Int32, y : Int32, w : Int32) : Nil
        seen = 0
        top = y + KB_LIST_Y
        kb_lines(groups).each_with_index do |(text, row), index|
          selected = !row.nil? && seen == @kb_selected
          seen += 1 if row
          next if index < @kb_top || index >= @kb_top + kb_visible_lines
          ly = top + (index - @kb_top) * KB_ROW_H
          if row
            Raylib.draw_rectangle(x + KB_PAD, ly, w - 2 * KB_PAD, KB_ROW_H, Chrome.selection) if selected
            kb_draw_row(row, x, ly, w, selected)
          else
            draw_text_at(text, (x + KB_PAD + 8).to_f32, ly + 8, KB_TEXT, Chrome.text, Fonts::Face::Bold)
          end
        end
      end

      private def kb_draw_row(row : KeyBindings::Row, x : Int32, ly : Int32, w : Int32, selected : Bool) : Nil
        keys_x, from_x = kb_columns(w)
        label = Footer.truncate(row.label, keys_x - KB_PAD - 16) { |s| measure_text(s, KB_TEXT) }
        draw_text_at(label, (x + KB_PAD + 8).to_f32, ly + 6, KB_TEXT, Chrome.text)
        cx = x + keys_x
        limit = x + from_x - 8
        if selected && @kb_capture
          # KB4: the row waits for one press.
          draw_text_at("press the new key... Esc cancels", cx.to_f32, ly + 6, KB_SMALL, Chrome.text)
        else
          kb_draw_chips(row, cx, limit, ly, selected)
        end
        draw_text_at(row.from, (x + from_x).to_f32, ly + 6, KB_SMALL, Chrome.hint)
        kb_draw_button(row, x, ly, w)
      end

      # A row's keys as chips; the selected key in the selected row is drawn
      # on the panel's own ground, so it stands out of the highlight
      # (burl-coordinator's ruling 1 on slice 3-3).
      private def kb_draw_chips(row : KeyBindings::Row, cx : Int32, limit : Int32, ly : Int32, selected : Bool) : Nil
        if row.chips.empty?
          draw_text_at("unbound", cx.to_f32, ly + 6, KB_SMALL, Chrome.hint)
        end
        row.chips.each_with_index do |chip, index|
          cw = measure_text(chip.text, KB_SMALL) + 14
          break if cx + cw > limit
          picked = selected && index == @kb_chip
          Raylib.draw_rectangle(cx, ly + 3, cw, 20, picked ? Palette.background : Chrome.control)
          draw_thin_outline(cx - 1, ly + 2, cw + 2, 22, Chrome.border) if picked
          draw_thin_outline(cx, ly + 3, cw, 20, Chrome.border_quiet)
          draw_text_at(chip.text, (cx + 7).to_f32, ly + 7, KB_SMALL, Chrome.text)
          cx += cw + 6
        end
      end

      # The KEYS and FROM columns' offsets: KB2's 400 and 640 at its 880 px,
      # and at a narrower panel FROM keeps 80 px for "default" and KEYS keeps
      # the same share of the row.
      private def kb_columns(w : Int32) : {Int32, Int32}
        from_x = {KB_FROM_X, w - 2 * KB_PAD - 64}.min
        {({KB_KEYS_X, from_x * 5 // 8}.min), from_x}
      end

      private def kb_draw_footer(x : Int32, y : Int32, w : Int32, h : Int32, hint : String) : Nil
        text = Footer.truncate(hint, w - 2 * KB_PAD) { |s| measure_text(s, KB_SMALL) }
        draw_text_at(text, (x + KB_PAD + 8).to_f32, y + h - 28, KB_SMALL, Chrome.hint)
      end

      # The render manifest's key bindings view: the selected row by its
      # keymap mode and action names, as `kb_selected Tree next-action`
      # names it. Four scenarios reach their row by counting downs, and a
      # row 4a inserted above theirs moved them onto Tasks while every rule
      # passed (only the goldens differed). Named by action rather than
      # label, because a label repeats across modes ("Find in the note" is
      # in Reading, Editing and the find bar).
      def manifest_key_bindings(j : JSON::Builder) : Nil
        return unless @mode == Mode::KeyBindings
        row = kb_selected_row
        j.field "key_bindings" do
          j.object do
            j.field "selected_mode", row.try(&.mode.to_s) || ""
            j.field "selected", row.try(&.actions.join(",")) || ""
          end
        end
      end
    end
  end
end
