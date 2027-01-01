require "json"
require "./app"

module Burl
  module UI
    # The nav tree's filter box (DESK-TREENAV, plan 285; REVIEW 1681 ruled
    # how it starts and REVIEW 1751, 2026-11-24, what Enter does and what it
    # matches). With the tree focused, typing a letter, digit or space opens
    # a box at the top of the tree holding that character, and the tree
    # narrows to the notes whose title contains the text, in any case, each
    # under its ancestors, the first match selected so the note pane follows
    # it.
    #
    # - **Enter** closes the box, keeps the selected note and shows the whole
    #   tree with that note revealed.
    # - **Esc**, or deleting the text, puts the tree back as it was: the same
    #   rows open, the same note selected, the same scroll.
    # - **Backspace** is the box's while it is open (in the tree it deletes
    #   the note). Up and Down still walk the matches.
    #
    # The box takes the saved-views band's place, and `#views_band_h` says
    # so, which is how the rows below it, a click on one and the scroll
    # math all move down by the box without knowing it is there.
    @[Part("window")]
    class App
      # The box (26 px at 6 px in, from REVIEW 1751's frame) and the gap
      # under it.
      TREE_FILTER_H = 34

      @tree_filter : String? = nil
      # What Esc puts back: the selected note and the tree's scroll.
      @tree_filter_prior : {Int64?, Int32}? = nil
      # The tree revision the filter was last applied to, so a reload under
      # it (an agent's write) narrows again.
      @tree_filter_revision = -1

      def tree_filtering? : Bool
        !@tree_filter.nil?
      end

      # A character typed with the tree focused.
      def tree_filter_type_char(ch : Char) : Nil
        return if ch.ord < 32 || ch.ord == 127
        unless @tree_filter
          @tree_filter_prior = {@tree.selected_row.try(&.item.id), @tree_scroll.offset}
          @tree_filter = ""
        end
        @tree_filter = "#{@tree_filter}#{ch}"
        apply_tree_filter!
      end

      private def apply_tree_filter!(keep : Int64? = nil) : Nil
        needle = (@tree_filter || return).downcase
        @tree.filter_by { |note| note.title.downcase.includes?(needle) }
        @tree.select_item(keep) if keep
        @tree_filter_revision = @tree.revision
      end

      # Deletes the last character; with none left, the tree comes back.
      def tree_filter_backspace! : Nil
        text = @tree_filter || return
        return tree_filter_cancel! if text.size <= 1
        @tree_filter = text[0...-1]
        apply_tree_filter!
      end

      # Enter: leave the narrowed list, keep the selected note, show it in
      # the whole tree.
      def tree_filter_commit! : Nil
        return unless @tree_filter
        id = @tree.selected_row.try(&.item.id)
        close_tree_filter!
        id ? @tree.reveal(id) : restore_tree_filter_prior!
      end

      # Esc: the tree as it was.
      def tree_filter_cancel! : Nil
        return unless @tree_filter
        close_tree_filter!
        restore_tree_filter_prior!
      end

      # Esc from the `escape` action: whether it closed the box.
      private def tree_filter_escape! : Bool
        return false unless tree_filtering?
        tree_filter_cancel!
        true
      end

      private def close_tree_filter! : Nil
        @tree.clear_filter
        @tree_filter = nil
      end

      private def restore_tree_filter_prior! : Nil
        prior = @tree_filter_prior
        @tree_filter_prior = nil
        return unless prior
        id, offset = prior
        @tree.select_item(id) if id
        @tree_scroll.update(@tree.visible_rows.size, @visible_rows)
        @tree_scroll.scroll(offset - @tree_scroll.offset)
      end

      # The keys the box owns, once a frame in the tree. True when it took
      # the frame's key (Esc, Enter or Backspace while it is open).
      private def update_tree_filter_keys : Bool
        return false unless @mode == Mode::Tree
        return false if tree_filter_blocked?
        if tree_filtering? && @tree.revision != @tree_filter_revision
          apply_tree_filter!(@tree.selected_row.try(&.item.id))
        end
        mods = key_input.mods
        return false if mods.accel? || mods.alt?
        if tree_filtering?
          if key_input.pressed?(Keys::Key::Escape)
            tree_filter_cancel!
            return true
          elsif key_input.pressed?(Keys::Key::Enter)
            tree_filter_commit!
            return true
          elsif key_input.pressed?(Keys::Key::Backspace) || key_input.repeated?(Keys::Key::Backspace)
            tree_filter_backspace!
            return true
          end
        end
        while (ch = Raylib.get_char_pressed) != 0
          tree_filter_type_char(ch.chr)
        end
        false
      end

      # Something else holds the tree's keyboard: a drag, the archive
      # question, the search drawer, the saved-view query row and the
      # pickers typing goes to.
      private def tree_filter_blocked? : Bool
        !!(@drag_item_id || @armed_archive || @armed_delete || @search_open || view_query_focused? || recipe_panel_open? ||
          note_find_open? || uconv_picker_open?)
      end

      # The box, and under it a line saying so when nothing matches.
      private def draw_tree_filter : Nil
        text = @tree_filter || return
        w = @tree_pane_width - 12
        x = 6
        y = PANEL_Y - 2
        Raylib.draw_rectangle(x, y, w, 26, RENAME_FIELD_BG)
        draw_thin_outline(x, y, w, 26, Palette.text)
        text_y = y + (26 - MENU_FONT_SIZE) // 2
        draw_text(text, x + 8, text_y, MENU_FONT_SIZE, Chrome.ink)
        Raylib.draw_rectangle(x + 8 + measure_text(text, MENU_FONT_SIZE), text_y, FIND_CARET_W, MENU_FONT_SIZE, Chrome.ink)
        hint = "esc  clear"
        draw_text(hint, x + w - 8 - measure_text(hint, FOOTER_FONT_SIZE), text_y + 1, FOOTER_FONT_SIZE, Palette.muted)
        return unless @tree.visible_rows.empty?
        draw_text("No note matches \"#{text}\"", 14, y + 44, MENU_FONT_SIZE, Palette.text)
        draw_text("Esc shows the whole tree again", 14, y + 66, FOOTER_FONT_SIZE, Palette.muted)
      end

      # The box's text, or "" when it is closed. A golden shows the box is
      # drawn; this says what it holds.
      private def manifest_tree_filter(j : JSON::Builder) : Nil
        j.field "tree_filter", @tree_filter || ""
      end

      # "filter:text" -- typed into the tree's filter box, the characters
      # the real keyboard path hands `#tree_filter_type_char` from
      # `#update_tree_filter_keys`. A separate step from `"type:"` so a
      # scenario names where the text goes. True when `step` was one, and
      # called from `#run_hook_step?` for `#run_script_step`'s cyclomatic
      # budget.
      private def run_filter_step?(step : String) : Bool
        return false unless step.starts_with?("filter:")
        step[7..].each_char { |c| tree_filter_type_char(c) }
        true
      end
    end
  end
end
