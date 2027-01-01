require "./app"
require "./starter_shaders"

module Burl
  module UI
    # The bind panel's starter shaders (plan 1857 DECOR-STARTERS, Paul
    # 2026-11-26) and the two halves of its drawing: the list, and the
    # buttons with their hint line. Split out of `app_decorate.cr`, which the
    # starter rows would have taken past its file-length limit.
    @[Part("window")]
    class App
      # The starter shaders the panel offers under its label.
      @bind_starters = [] of String

      # The starters, in a file that carries no shaders. The approved frame
      # (Paul, 2026-11-26) is a fresh file's panel, and a file that already
      # has shaders keeps the panel its goldens were drawn for. Once one is
      # in the file it is an ordinary shader and its starter row is gone.
      # The one writer of `@bind_starters` beside its declaration, so the
      # state stays in this file (burl-seams, "app state is written in one
      # file"). A starter is offered only where its `for` line lets it be,
      # so `drift`, made for edges, is not offered for a pane's ground.
      private def load_bind_starters!(names : Array(String)) : Nil
        uses = @decorate_picked.try { |r| bind_uses(r) }
        @bind_starters =
          if names.empty?
            StarterShaders::ALL.select { |_, source| uses.nil? || bind_offers?(uses, source) }.keys
          else
            [] of String
          end
      end

      # The panel's selectable rows in order: "none" and the file's shaders
      # (`@bind_rows`), then the starters, then "+ new shader" when the file
      # has shaders. The starters' label is a slot between them that no
      # selection lands on.
      private def bind_starters_slot : Int32
        @bind_starters.empty? ? 0 : 1
      end

      # The starter the selection is on, or nil.
      def bind_selected_starter : String?
        @bind_starters[@bind_selected - @bind_rows.size]? if @bind_selected >= @bind_rows.size
      end

      # The panel row slot (0 is the first row) a click at `row_slot` means,
      # as a selection index, or nil on the label and past the list.
      private def bind_selection_at_slot(row_slot : Int32) : Int32?
        return nil if row_slot < 0
        rows = @bind_rows.size
        return row_slot if row_slot < rows
        return nil if !@bind_starters.empty? && row_slot == rows
        index = row_slot - bind_starters_slot
        index < bind_selectable_rows ? index : nil
      end

      # The panel's list: "none", the file's shaders, the starters under their
      # label, "+ new shader" when the file has shaders, then the "current" line;
      # or, with nothing to choose, DM8's two lines.
      private def draw_bind_rows(x : Int32, y : Int32, w : Int32) : Nil
        ry = y + 56
        if bind_has_shaders? || !@bind_starters.empty?
          @bind_rows.each_with_index do |row, i|
            label = row || BIND_NONE
            if i == @bind_selected
              Raylib.draw_rectangle(x + 8, ry, w - 16, BIND_ROW_H, Chrome.selection)
            end
            draw_text(label, x + 16, ry + 4, 14, i == @bind_selected ? Chrome.ink : Palette.text)
            draw_bind_hint(x, w, ry) if row && bind_untrusted_hint?
            ry += BIND_ROW_H
          end
          unless @bind_starters.empty?
            draw_text(BIND_STARTERS_LABEL, x + 16, ry + 6, 10, Palette.muted)
            ry += BIND_ROW_H
            @bind_starters.each_with_index do |name, j|
              selected = @bind_selected == @bind_rows.size + j
              Raylib.draw_rectangle(x + 8, ry, w - 16, BIND_ROW_H, Chrome.selection) if selected
              draw_text(name, x + 16, ry + 4, 14, selected ? Chrome.ink : Palette.text)
              if description = StarterShaders::DESCRIPTIONS[name]?
                draw_text(description, x + w - 16 - measure_text(description, 11), ry + 6, 11, Palette.muted)
              end
              ry += BIND_ROW_H
            end
          end
          if bind_has_shaders?
            # SE1: "+ new shader" ends the list.
            if bind_new_row_selected?
              Raylib.draw_rectangle(x + 8, ry, w - 16, BIND_ROW_H, Chrome.selection)
            end
            draw_text(BIND_NEW_SHADER, x + 16, ry + 4, 14, bind_new_row_selected? ? Chrome.ink : Palette.link)
            ry += BIND_ROW_H
          end
          if bind_reach_row?
            draw_bind_reach_row(x, ry)
            ry += BIND_ROW_H
          end
          current = @decorate_picked.try { |r| bound_shader(r) } || "none"
          draw_text("current: #{current}#{bind_preview_note}", x + 16, ry + 5, 12, Palette.muted)
          draw_bind_paints_line(x + 16, ry + 21)
        else
          Raylib.draw_rectangle(x + 8, ry, w - 16, BIND_ROW_H, Chrome.selection)
          draw_text(BIND_NONE, x + 16, ry + 4, 14, Chrome.ink)
          BIND_EMPTY_LINES.each do |line|
            ry += BIND_ROW_H
            draw_text(line, x + 16, ry + 5, 12, Palette.muted)
          end
        end
      end

      # The hint left of Bind for a chosen starter: it names the starter when
      # the sentence fits in `room` pixels and says "it" when not, since a
      # longer name (dusk-wash) would run under the Bind button. The row
      # above already highlights the name (plan 1857 G2b).
      private def bind_starter_hint(starter : String, room : Int32) : String
        named = "Enter adds #{starter} to this file and binds"
        measure_text(named, 12) <= room ? named : "Enter adds it to this file and binds"
      end

      # Bind, Cancel and Edit, and the hint line beside them.
      private def draw_bind_buttons(x : Int32) : Nil
        bx, by, bw, bh = bind_button_rect
        if bind_has_shaders? || bind_selected_starter
          Raylib.draw_rectangle(bx, by, bw, bh, Palette.link)
          draw_text("Bind", bx + (bw - measure_text("Bind", 12)) // 2, by + 4, 12, Palette.background)
        else
          Raylib.draw_rectangle(bx, by, bw, bh, Chrome.rule)
          draw_text("Bind", bx + (bw - measure_text("Bind", 12)) // 2, by + 4, 12, Chrome.hint)
        end
        cx, cy, cw, ch = bind_cancel_rect
        draw_thin_outline(cx, cy, cw, ch, Chrome.border)
        draw_text("Cancel", cx + (cw - measure_text("Cancel", 12)) // 2, cy + 4, 12, Palette.text)
        if bind_has_shaders?
          # SE1: Edit, live on any row but "none".
          ex, ey, ew, eh = bind_edit_rect
          live = bind_new_row_selected? || !bind_selected_shader.nil?
          draw_thin_outline(ex, ey, ew, eh, Chrome.border)
          draw_text("Edit", ex + (ew - measure_text("Edit", 12)) // 2, ey + 4, 12, live ? Palette.text : Chrome.hint)
          draw_text(bind_selected_starter ? "Enter adds #{bind_selected_starter} to this file and binds" : "E edits it",
            x + 12, by + 4, 12, Palette.muted)
        elsif starter = bind_selected_starter
          draw_text(bind_starter_hint(starter, bx - x - 20), x + 12, by + 4, 12, Palette.muted)
        else
          draw_text("Enter binds - Esc cancels", x + 12, by + 4, 12, Palette.muted)
        end
      end
    end
  end
end
