require "./app"

module Burl
  module UI
    # Note ids in the tree (#354; frame 354-2b on note 892): with the
    # `show_note_ids` setting on, each tree row draws its note id
    # right-aligned at the pane's edge, and the row's title is cut 8 px
    # before it. `#draw_tree_row_content` (app_draw.cr) calls in here;
    # the setting is toggled by `"note-ids-toggle"`, which Ctrl/Cmd+J and
    # the File menu's "Show note ids" row both dispatch.
    @[Part("window")]
    class App
      # A tree row's note id as drawn: its text, its rectangle, which ink
      # it took (`"hint"`, or `"row"` on the selection band), and
      # `clip_x`, the x the row's title is cut at.
      record NoteIdLabel,
        text : String,
        x : Int32,
        y : Int32,
        w : Int32,
        h : Int32,
        ink : String,
        clip_x : Int32

      # Space between a clipped title and the note id after it.
      NOTE_ID_GAP = 8_f32

      # The id's right edge sits this far inside the panel, the same
      # inset a title has from the panel's left edge.
      NOTE_ID_RIGHT_INSET = (TEXT_X - PANEL_X).to_f32

      # The translation `#draw_drag_copy` draws its row under. A scissor
      # rectangle is in window pixels and ignores the translation, so
      # `#with_title_clip` adds this to stay on the card.
      @drag_copy_dx : Int32 = 0

      # Where a row's note id starts, right-aligned at the tree's visible
      # edge, or nil when ids are off. Walked with `#pen_advance`, as the
      # gutter is, so the glyphs land on the pixel this says.
      #
      # The visible edge is the panel's. The tree always stops at least
      # 130px short of the CONTEXT column (`Layout.tree_pane_width`), so
      # the column never covers an id; the render rules check on every
      # frame that the tree ends before the column (plan 285, TREEOVERFLOW).
      private def note_id_pen_x(row, font_size : Int32) : Float32?
        return nil unless @settings.show_note_ids
        # A note that waits to be added has no id in the notebook yet, so it
        # shows none (plan 2623 slice 2b).
        return nil if Burl::WriteQueue.provisional?(row.item.id)
        edge = PANEL_X + @panel_w
        right = edge.to_f32 - NOTE_ID_RIGHT_INSET
        right - pen_advance(row.item.id.to_s, font_size)
      end

      # Draws the row's id at `id_x` and says what was drawn. Muted, like
      # a section's count, except on the selection band, where muted ink
      # is too faint to read and the id takes the row's own ink.
      private def draw_note_id(row, id_x : Float32, clip_x : Float32, y : Int32,
                               font_size : Int32, ink : Raylib::Color,
                               selected_band : Bool) : NoteIdLabel
        id_text = row.item.id.to_s
        draw_text_at(id_text, id_x, y, font_size, selected_band ? ink : Chrome.hint)
        NoteIdLabel.new(
          text: id_text, x: id_x.round.to_i, y: y,
          w: pen_advance(id_text, font_size).round.to_i, h: font_size,
          ink: selected_band ? "row" : "hint", clip_x: clip_x.round.to_i)
      end

      # Runs the block with drawing cut at `clip_x`, or uncut when it is
      # nil, then puts back the scissor the caller had: the tree
      # column's, or none for the drag copy, which `#draw_drag_copy`
      # draws translated by `@drag_copy_dx` and outside any scissor.
      private def with_title_clip(clip_x : Float32?, &) : Nil
        unless clip_x
          yield
          return
        end
        right = clip_x.round.to_i
        if @drawing_drag_copy
          Raylib.begin_scissor_mode(0, 0, {right + @drag_copy_dx, 0}.max, @window_h)
          begin
            yield
          ensure
            Raylib.end_scissor_mode
          end
        else
          Raylib.begin_scissor_mode(0, 0, {right, 0}.max, content_h)
          begin
            yield
          ensure
            Raylib.begin_scissor_mode(0, 0, @tree_pane_width, content_h)
          end
        end
      end
    end
  end
end
