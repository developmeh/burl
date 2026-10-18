require "uri"
require "./app"

module Burl
  module UI
    # Export HTML's link paths (#583; Paul, 2026-09-26: relative or
    # absolute, "chosen at export time"; frames E2, E3 and E5 on plan note
    # 188, approved).
    #
    # One row, `Links: [relative] [absolute]`, between the browser's hint
    # and its buttons; choosing absolute adds a `Base URL` field under it;
    # a hint line under both says what the choice writes. The panel grows
    # to hold them rather than shrinking the folder list.
    #
    # - **Relative every time.** The choice is not remembered between
    #   exports (Paul's ruling): opening the browser resets it.
    # - **Absolute with an empty Base URL is not an error** (Paul: "export
    #   absolute to the export location"): the links are written under the
    #   export folder's own absolute path, and the hint says which.
    # - **Keyboard** (the coordinator's ruling): Tab moves Name -> Links ->
    #   Base URL (when absolute) -> Name, Left and Right switch the choice
    #   while it has the keyboard, and it wears a 1px outline in the
    #   panel's border colour then (E5).
    #
    # Named actions for all three, so a scenario reaches every state
    # without a key the script cannot press -- `build_actions`' rule.
    class App
      BROWSE_FOCUS_NAME  = "name"
      BROWSE_FOCUS_LINKS = "links"
      BROWSE_FOCUS_BASE  = "base"

      EXPORT_LINKS_LABEL      = "Links"
      EXPORT_BASE_LABEL       = "Base URL"
      EXPORT_LINKS_ROW_H      =  30
      EXPORT_BASE_ROW_H       =  32
      EXPORT_LINKS_HINT_ROW_H =  30
      EXPORT_CHIP_W           = 120
      EXPORT_CHIP_GAP         =   4
      # Where the chips and the Base URL field start, from the panel's
      # left edge: E2's geometry, a column past the longer label.
      EXPORT_CONTROL_X      =  88
      EXPORT_BASE_MAX_CHARS = 500

      # raygui's own control greys (chrome.cr says why they are not roles):
      # the chips are drawn to match the Export and Cancel buttons beside
      # them, the chosen one in the list's selection blue.
      EXPORT_CHIP_FILL   = Raylib::Color.new(r: 0xc9, g: 0xc9, b: 0xc9, a: 255)
      EXPORT_CHIP_BORDER = Raylib::Color.new(r: 0x83, g: 0x83, b: 0x83, a: 255)

      @export_links_absolute = false
      @export_base_field = RaylibWidgets::LineEdit.new(max_chars: EXPORT_BASE_MAX_CHARS)
      @browse_focus = BROWSE_FOCUS_NAME

      private def export_links? : Bool
        @browse_purpose.export_html?
      end

      # Back to relative, an empty Base URL, and the keyboard on Name:
      # every time the browser opens.
      private def forget_export_links! : Nil
        @export_links_absolute = false
        @export_base_field.clear
        @browse_focus = BROWSE_FOCUS_NAME
      end

      # The height the rows add to the panel, and take from above the
      # buttons.
      private def export_links_h : Int32
        return 0 unless export_links?
        EXPORT_LINKS_ROW_H + EXPORT_LINKS_HINT_ROW_H + (@export_links_absolute ? EXPORT_BASE_ROW_H : 0)
      end

      private def export_links_top : Int32
        _, y, _, h = file_browser_bounds
        y + h - FILE_BROWSER_PAD - FILE_BROWSER_BUTTON_H - export_links_h
      end

      private def export_chip_rect(index : Int32) : {Int32, Int32, Int32, Int32}
        x, _, _, _ = file_browser_bounds
        {x + EXPORT_CONTROL_X + index * (EXPORT_CHIP_W + EXPORT_CHIP_GAP),
         export_links_top + (EXPORT_LINKS_ROW_H - FILE_BROWSER_FIELD_H) // 2,
         EXPORT_CHIP_W, FILE_BROWSER_FIELD_H}
      end

      private def export_base_rect : {Int32, Int32, Int32, Int32}
        x, _, w, _ = file_browser_bounds
        {x + EXPORT_CONTROL_X, export_links_top + EXPORT_LINKS_ROW_H + (EXPORT_BASE_ROW_H - FILE_BROWSER_FIELD_H) // 2,
         {w - EXPORT_CONTROL_X - FILE_BROWSER_PAD, 0}.max, FILE_BROWSER_FIELD_H}
      end

      # What the chosen links look like, as the hint says it: the site's
      # own root, typed or -- when the field is empty -- the export
      # folder's absolute path, which is what `Database#export_html`
      # writes under in that case.
      private def export_links_hint : String
        return "pages link by relative path: the site works from any folder" unless @export_links_absolute
        "links are written as #{export_links_base}notes/…"
      end

      private def export_links_base : String
        typed = @export_base_field.text.strip
        base = typed.empty? ? URI.encode_path(File.expand_path(destination_path || @file_browser.try(&.directory) || ".")) : typed
        base.ends_with?('/') ? base : "#{base}/"
      end

      private def browse_focus_next! : Nil
        return unless export_links?
        @browse_focus = case @browse_focus
                        when BROWSE_FOCUS_NAME  then BROWSE_FOCUS_LINKS
                        when BROWSE_FOCUS_LINKS then @export_links_absolute ? BROWSE_FOCUS_BASE : BROWSE_FOCUS_NAME
                        else                         BROWSE_FOCUS_NAME
                        end
      end

      private def choose_export_links!(absolute : Bool) : Nil
        return unless export_links?
        @export_links_absolute = absolute
        @browse_focus = BROWSE_FOCUS_NAME if @browse_focus == BROWSE_FOCUS_BASE && !absolute
      end

      # The keys and clicks this row owns, asked before the browser's own:
      # Tab always, Left and Right only while the choice has the keyboard
      # (a caret in a field keeps them), and a press on a chip or on the
      # Base URL field.
      private def update_export_links : Nil
        return unless export_links?
        @actions["browse-focus-next"].call if Raylib::KeyboardKey::Tab.pressed?
        if @browse_focus == BROWSE_FOCUS_LINKS
          @actions["browse-links-relative"].call if Raylib::KeyboardKey::Left.pressed?
          @actions["browse-links-absolute"].call if Raylib::KeyboardKey::Right.pressed?
        end
        return unless Raylib::MouseButton::Left.pressed?
        px, py = Raylib.get_mouse_x, Raylib.get_mouse_y
        2.times do |i|
          cx, cy, cw, ch = export_chip_rect(i)
          next unless px >= cx && px < cx + cw && py >= cy && py < cy + ch
          @actions[i.zero? ? "browse-links-relative" : "browse-links-absolute"].call
          @browse_focus = BROWSE_FOCUS_LINKS
          return
        end
        return unless @export_links_absolute
        bx, by, bw, bh = export_base_rect
        @browse_focus = BROWSE_FOCUS_BASE if px >= bx && px < bx + bw && py >= by && py < by + bh
      end

      private def draw_export_links : Nil
        return unless export_links?
        x, _, _, _ = file_browser_bounds
        top = export_links_top
        label_y = ->(row_top : Int32, row_h : Int32) { row_top + (row_h - MENU_FONT_SIZE) // 2 }

        draw_text(EXPORT_LINKS_LABEL, x + FILE_BROWSER_PAD, label_y.call(top, EXPORT_LINKS_ROW_H),
          MENU_FONT_SIZE, file_browser_label_color)
        {"relative", "absolute"}.each_with_index do |label, i|
          cx, cy, cw, ch = export_chip_rect(i)
          chosen = (i == 1) == @export_links_absolute
          Raylib.draw_rectangle(cx, cy, cw, ch, chosen ? HIGHLIGHT : EXPORT_CHIP_FILL)
          draw_thin_outline(cx, cy, cw, ch, EXPORT_CHIP_BORDER)
          tw = measure_text(label, MENU_FONT_SIZE)
          draw_text(label, cx + (cw - tw) // 2, cy + (ch - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, Chrome.ink)
        end
        if @browse_focus == BROWSE_FOCUS_LINKS
          fx, fy, _, _ = export_chip_rect(0)
          lx, _, lw, _ = export_chip_rect(1)
          draw_thin_outline(fx - 3, fy - 3, lx + lw - fx + 6, FILE_BROWSER_FIELD_H + 6, file_browser_border_color)
        end

        hint_top = top + EXPORT_LINKS_ROW_H
        if @export_links_absolute
          draw_text(EXPORT_BASE_LABEL, x + FILE_BROWSER_PAD, label_y.call(hint_top, EXPORT_BASE_ROW_H),
            MENU_FONT_SIZE, file_browser_label_color)
          bx, by, bw, bh = export_base_rect
          Raylib.draw_rectangle(bx, by, bw, bh, RENAME_FIELD_BG)
          draw_thin_outline(bx, by, bw, bh, find_border_color)
          draw_boxed_line_edit(@export_base_field, "panel.file_browser.base_field", {bx, by, bw, bh},
            bx + 4, by + (bh - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, caret: @browse_focus == BROWSE_FOCUS_BASE)
          hint_top += EXPORT_BASE_ROW_H
        end
        _, _, w, _ = file_browser_bounds
        hint = SearchDrawer.elide_left(export_links_hint, w - 2 * FILE_BROWSER_PAD) { |s| measure_text(s, MENU_FONT_SIZE) }
        draw_text(hint, x + FILE_BROWSER_PAD, hint_top + (FILE_BROWSER_HINT_H - MENU_FONT_SIZE) // 2,
          MENU_FONT_SIZE, file_browser_label_color)
      end

      # Export HTML's confirm, with the choice.
      private def export_html_with_links!(path : String) : Nil
        base = @export_base_field.text.strip
        @db.export_html(path, absolute: @export_links_absolute, base_url: base.empty? ? nil : base)
      end
    end
  end
end
