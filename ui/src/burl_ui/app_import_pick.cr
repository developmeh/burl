require "raylib-cr/raygui"
require "./app"
require "./footer"

module Burl
  module UI
    # The import picker (#520 S3): an import link arrived and no burl was
    # running, so this one started with no notebook, and the person names
    # the one to import into. Paul's ruling 1 ("launch, then let the
    # person pick") and his choice of a recent-notebooks list with Browse
    # under it; frames (A) and (B) as he approved them on 2026-09-23.
    #
    # Rows are the recent notebooks -- `Settings#existing_recent_paths`,
    # the list File > Open recent shows, snapshotted when the picker
    # opened -- and then Browse. With no recents there is one muted line
    # and Browse is the selection, so Enter goes straight to it; no row is
    # invented. Choosing a notebook opens it the way File > Open does and
    # then runs the link through `#start_link_pull!`, which only ever
    # ends at the "Import from a copy" preview. Nothing here merges.
    #
    # The transitions (open, browse, cancel) are in `app_file_menu.cr`
    # beside the browser they hand off to; this file draws the panel,
    # reads its keys, and is the only writer of the selection.
    class App
      IMPORT_PICK_BROWSE = "Browse..."
      IMPORT_PICK_EMPTY  = "no recent notebooks"
      IMPORT_PICK_HINT   = "Enter or double-click to choose, Esc to cancel"

      # Which row is selected; `@import_pick_rows.size` is Browse.
      @import_pick_index : Int32 = 0

      # The picker's own action names, merged into `@actions` by
      # `App#initialize` so a script can drive it without a pixel.
      private def import_pick_actions : Hash(String, Proc(Nil))
        verb_table({
          "import-pick-up"     => -> { move_import_pick(-1); nil },
          "import-pick-down"   => -> { move_import_pick(1); nil },
          "import-pick-open"   => -> { import_pick_choose!(@import_pick_index); nil },
          "import-pick-cancel" => -> { import_pick_cancel!; nil },
          # What Esc and Cancel in the file browser call. A scripted
          # `escape` dispatches the app-wide escape action and never
          # reaches the browser's own key handling, so the browser's
          # back-to-the-picker arm needs a name to be photographed.
          "browse-back" => -> { browse_escape!; nil },
        } of String => Proc(Nil))
      end

      private def reset_import_pick_selection! : Nil
        @import_pick_index = 0
      end

      private def move_import_pick(delta : Int32) : Nil
        @import_pick_index = (@import_pick_index + delta).clamp(0, @import_pick_rows.size)
      end

      # The panel sits where the file browser does and is the same size,
      # so Browse replaces it in place rather than jumping.
      def import_pick_bounds : Tuple(Int32, Int32, Int32, Int32)
        file_browser_bounds
      end

      private def update_import_pick : Nil
        if Raylib::KeyboardKey::Escape.pressed?
          @actions["import-pick-cancel"].call
          return
        end
        @actions["import-pick-up"].call if Raylib::KeyboardKey::Up.pressed?
        @actions["import-pick-down"].call if Raylib::KeyboardKey::Down.pressed?
        if Raylib::KeyboardKey::Enter.pressed? || Raylib::KeyboardKey::KpEnter.pressed?
          @actions["import-pick-open"].call
          return
        end
        return unless Raylib::MouseButton::Left.pressed?
        return unless index = import_pick_row_at(Raylib.get_mouse_x, Raylib.get_mouse_y)
        @import_pick_index = index
        @actions["import-pick-open"].call if double_click?("import-pick:#{index}")
      end

      # Where the first row starts, below the title and the source line.
      private def import_pick_list_top : Int32
        _, y, _, _ = import_pick_bounds
        y + FILE_BROWSER_TITLE_H + FILE_BROWSER_HINT_H + FILE_BROWSER_PAD
      end

      # The rows' y positions: one per recent notebook, then (when there
      # are none) the muted empty line, then Browse.
      private def import_pick_row_y(index : Int32) : Int32
        empty_line = @import_pick_rows.empty? ? 1 : 0
        import_pick_list_top + (index + empty_line) * ROW_HEIGHT
      end

      private def import_pick_row_at(px : Int32, py : Int32) : Int32?
        x, _, w, _ = import_pick_bounds
        return nil unless x <= px < x + w
        (0..@import_pick_rows.size).find do |index|
          top = import_pick_row_y(index) - 2
          top <= py < top + ROW_HEIGHT
        end
      end

      private def draw_import_pick : Nil
        x, y, w, h = import_pick_bounds
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, file_browser_border_color)
        record_thin_outline("panel.import_pick.border", x, y, w, h)
        draw_text(IMPORT_PICK_TITLE, x + FILE_BROWSER_PAD,
          y + (FILE_BROWSER_TITLE_H - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, Chrome.ink)
        draw_hrule(x + 1, y + FILE_BROWSER_TITLE_H, w - 2, file_browser_border_color)
        if address = import_link_address
          draw_text("from #{address}", x + FILE_BROWSER_PAD, y + FILE_BROWSER_TITLE_H + 2,
            MENU_FONT_SIZE, Palette.muted)
        end

        inner_x = x + FILE_BROWSER_PAD
        inner_w = w - 2 * FILE_BROWSER_PAD
        name_w = inner_w * 45 // 100
        if @import_pick_rows.empty?
          draw_text(IMPORT_PICK_EMPTY, inner_x + FILE_BROWSER_PAD, import_pick_list_top,
            @settings.font_size, Palette.muted)
        end
        @import_pick_rows.each_with_index do |path, index|
          row_y = import_pick_row_y(index)
          draw_import_pick_highlight(inner_x, row_y, inner_w, index)
          name = Footer.truncate(File.basename(path), name_w - FILE_BROWSER_PAD) { |s| measure_text(s, @settings.font_size) }
          draw_text(name, inner_x + FILE_BROWSER_PAD, row_y, @settings.font_size, Chrome.ink)
          folder = Footer.truncate(import_pick_folder(path), inner_w - name_w - FILE_BROWSER_PAD) { |s| measure_text(s, @settings.font_size) }
          draw_text(folder, inner_x + name_w, row_y, @settings.font_size, Palette.muted)
        end
        browse_y = import_pick_row_y(@import_pick_rows.size)
        draw_import_pick_highlight(inner_x, browse_y, inner_w, @import_pick_rows.size)
        draw_text(IMPORT_PICK_BROWSE, inner_x + FILE_BROWSER_PAD, browse_y, @settings.font_size, Chrome.ink)

        hint = @import_pick_error || IMPORT_PICK_HINT
        hint_y = y + h - FILE_BROWSER_PAD - FILE_BROWSER_BUTTON_H - FILE_BROWSER_HINT_H
        draw_text(hint, inner_x, hint_y + 4, MENU_FONT_SIZE, @import_pick_error ? Raylib::RED : file_browser_label_color)

        open_clicked = Raygui.button(file_browser_button_bounds(0), "Open") != 0
        cancel_clicked = Raygui.button(file_browser_button_bounds(1), "Cancel") != 0
        if cancel_clicked
          @actions["import-pick-cancel"].call
        elsif open_clicked
          @actions["import-pick-open"].call
        end
      end

      private def draw_import_pick_highlight(x : Int32, row_y : Int32, w : Int32, index : Int32) : Nil
        Raylib.draw_rectangle(x, row_y - 2, w, ROW_HEIGHT, HIGHLIGHT) if index == @import_pick_index
      end

      # A notebook's folder, with the home directory shown as `~` so two
      # notebooks of one name stay distinguishable in the narrow column.
      private def import_pick_folder(path : String) : String
        folder = File.dirname(path)
        home = Path.home.to_s
        folder == home || folder.starts_with?("#{home}/") ? "~#{folder[home.size..]}" : folder
      end
    end
  end
end
