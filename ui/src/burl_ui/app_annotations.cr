require "./app"

module Burl
  module UI
    # Plan 185 S2a: an annotated line carries a **remark mark** in the
    # body gutter, beside #338's conflict bar, and hovering a line in the
    # source editor tints it (frames A2, A3, C1, C4).
    #
    # ## The gutter has two tenants and one width
    #
    # `BODY_GUTTER_W` is 16px. The conflict bar and its digit keep the left
    # half (x 0-7); the remark bar sits at the right edge (x 13-15), where
    # A2/A3 put it. A line can carry both, and neither moves for the
    # other. Clicks are inert in this slice: the card they will open is
    # S2c.
    #
    # ## What a hover shows
    #
    # In edit mode, the line under the pointer is tinted in
    # `Palette.embed_band`, the transclusion card's band, because S2c's
    # expansion will be a card of that colour (C1). A remarked line also
    # shows how many remarks it has, muted, at the right. An unremarked
    # line shows a faint "+" in the remark half of the gutter instead
    # (C4), which S2d makes clickable. "- click to expand" is not
    # drawn until the click does that (coordinator, 2026-10-06).
    #
    # ## Marks are drawn in the source editor only
    #
    # The reading views cannot place a mark yet -- a `StyledLine` has no
    # way back to its block (app_structured_view.cr) -- which is slice 4.
    class App
      # The remark bar's x within the gutter: its right edge, so the
      # conflict bar and digit keep the left half (frame A3).
      REMARK_MARK_DX = BODY_GUTTER_W - BODY_MARK_W
      # Where the faint "+" sits in the gutter (frame C4).
      REMARK_PLUS_DX = 5
      # The "+" is the remark ink at 55% (frame C4's opacity), so it reads
      # as "you could" rather than "there is".
      REMARK_PLUS_ALPHA = 140_u8
      # The count's face size, the transclusion card header's (frame C1).
      REMARK_COUNT_SIZE = 12
      # How far the tint starts left of the text: frame C1's band starts
      # 2px before the line's first glyph.
      REMARK_TINT_LEAD = 2
      # The least room between the end of a hovered line's text and its
      # count; with less, the count is not drawn (D1).
      REMARK_COUNT_GAP = 12

      # Live remarks per line of the open note: line `stable_id` to how
      # many. Retired remarks have no line, so they are not here.
      @body_remarks = {} of String => Int32
      # File-wide lines with a live remark, for the footer (M2: the zone
      # says what the file is).
      @remarked_lines = 0
      # The logical row the pointer rests on in the source editor, or nil.
      @body_line_hover : Int32? = nil
      # A script cannot move the pointer, so `line-hover:N` pins it, on
      # `@body_conflict_hover_pinned`'s pattern.
      @body_line_hover_pinned : Int32? = nil
      # What this frame drew, for the manifest: marks, and whether the
      # hover showed a "+" or a count.
      @drawn_remark_marks = 0
      @drawn_remark_plus = false
      @drawn_remark_count : Int32? = nil

      # Re-asked wherever `#refresh_body_conflicts!` is (selection load,
      # an external write) and after every flush, because a flush that
      # deletes a remarked line retires its remark (the triggers on
      # `blocks`) and the mark has to go with it.
      def refresh_body_remarks! : Nil
        @remarked_lines = @db.remarked_line_count
        counts = {} of String => Int32
        if id = @body_note_id
          @notes.annotations(id).each do |remark|
            next if remark.retired?
            counts[remark.line_stable_id] = counts.fetch(remark.line_stable_id, 0) + 1
          end
        end
        @body_remarks = counts
      end

      def remarked_lines : Int32
        @remarked_lines
      end

      # Whether this note's body reserves the remark half of the gutter.
      # Markdown only, and in **every mode** -- reading views included --
      # not only while editing (Paul, 2026-10-06, "16 px all the time").
      # It keys off the note, never the mode, because `app.cr`'s body
      # click switches to `EditBody` and then positions the caret, which
      # is "safe only because the body pane's origin does not depend on
      # the mode": an edit-only gutter would put that caret two
      # characters out on every click into a markdown note.
      def remark_gutter? : Bool
        @body_format == "markdown"
      end

      # --- hover ----------------------------------------------------------

      # Per frame, beside `#update_body_conflict_hover` and for its
      # reasons: a property of the pointer, not of a mode, and blocked
      # under a modal because the pointer is over the panel.
      private def update_body_line_hover : Nil
        unless editing_body? && remark_gutter? && modal_overlay_bounds.nil?
          @body_line_hover = nil
          return
        end
        if pinned = @body_line_hover_pinned
          @body_line_hover = pinned < @body_editor.line_count ? pinned : nil
          return
        end
        mx = Raylib.get_mouse_x
        my = Raylib.get_mouse_y
        @body_line_hover = @panes.body.contains?(mx, my) ? body_position_at(mx, my).try(&.row) : nil
      end

      # --- drawing --------------------------------------------------------

      # The hover's band, behind everything else on the row. Every
      # wrapped segment of the hovered line is tinted: the frame tints
      # "the WHOLE line".
      private def draw_body_line_tint(wl : RaylibWidgets::TextEditor::WrappedLine, y : Int32) : Nil
        return unless @body_line_hover == wl.logical_row
        x0 = body_text_x - REMARK_TINT_LEAD
        x1 = @body_pane_x + @body_pane_width
        Raylib.draw_rectangle(x0, y - 2, x1 - x0, ROW_HEIGHT, Palette.embed_band)
        record_region("body.line_hover", x0, y - 2, x1 - x0, ROW_HEIGHT)
      end

      # The remark mark, the faint "+", and the hover's count, for one
      # visible row. Only the line's **first** wrapped segment, on
      # `#draw_body_mark`'s reasoning: one line, one mark.
      private def draw_body_remark(wl : RaylibWidgets::TextEditor::WrappedLine, y : Int32) : Nil
        return unless wl.start_col.zero? && remark_gutter? && body_gutter_w > 0
        block = @body_editor.line_id(wl.logical_row)
        count = block.try { |b| @body_remarks[b]? } || 0
        hovered = @body_line_hover == wl.logical_row
        if count > 0
          x = @body_pane_x + REMARK_MARK_DX
          Raylib.draw_rectangle(x, y - 2, BODY_MARK_W, ROW_HEIGHT, Palette.remark)
          record_region("body.remark_mark", x, y - 2, BODY_MARK_W, ROW_HEIGHT)
          @drawn_remark_marks += 1
        end
        return unless hovered
        if count > 0
          label = count == 1 ? "1 remark" : "#{count} remarks"
          w = measure_text(label, REMARK_COUNT_SIZE)
          x = @body_pane_x + @body_pane_width - w - REMARK_TINT_LEAD * 2
          # Only where it clears the line's own text (D1, a state no
          # frame showed: C1 was drawn at 1280, and a narrow pane put the
          # count on top of the words). Dropped rather than drawn over
          # text, because hiding what somebody is editing is worse than
          # hiding a number the mark already implies. `@drawn_remark_count`
          # stays nil, so the manifest reports what was drawn.
          text_end = body_text_x + prefix_width(wl.text, segment_face_ranges(wl), wl.text.size)
          if x >= text_end + REMARK_COUNT_GAP
            draw_text(label, x, y + 2, REMARK_COUNT_SIZE, Palette.muted)
            record_region("body.remark_count", x, y + 2, w, REMARK_COUNT_SIZE)
            @drawn_remark_count = count
          end
        else
          ink = Palette.remark
          faint = Raylib::Color.new(r: ink.r, g: ink.g, b: ink.b, a: REMARK_PLUS_ALPHA)
          x = @body_pane_x + REMARK_PLUS_DX
          draw_text("+", x, y, @settings.font_size, faint)
          record_region("body.remark_plus", x, y - 2, BODY_GUTTER_W - REMARK_PLUS_DX, ROW_HEIGHT)
          @drawn_remark_plus = true
        end
      end

      # Reset at the top of each body draw, with `@drawn_body_marks`.
      private def reset_drawn_remarks! : Nil
        @drawn_remark_marks = 0
        @drawn_remark_plus = false
        @drawn_remark_count = nil
      end

      # --- scripting ------------------------------------------------------

      # `annotate:row:text` -- a remark on line `row` of the open note,
      # through the real `Notes#annotate`, on `remote-write:`'s standing:
      # the corpus needs a state the UI cannot yet produce (S2d adds the
      # gesture). Inserting an `annotations` row by hand would skip the
      # merkle touch and the snapshot the backend takes under its lock.
      #
      # **Flushed first**, because a line typed in this session has no
      # `stable_id` until it is saved, and `annotate` refuses a line that
      # is not in `blocks`. A row past the end is a no-op, so a scenario
      # naming a line the note lacks fails on its `.rules` (no mark), not
      # on a raise inside a frame.
      def script_annotate!(row : Int32, text : String) : Nil
        id = @body_note_id || return
        flush_body!
        return if row < 0 || row >= @body_editor.line_count
        block = @body_editor.line_id(row) || return
        @notes.annotate(id, block, text)
        refresh_body_remarks!
      end

      # `line-hover:row` -- pin the hover on line `row`.
      def script_line_hover!(row : Int32) : Nil
        @body_line_hover_pinned = row
        @body_line_hover = row
      end

      # --- manifest -------------------------------------------------------

      def drawn_remark_marks : Int32
        @drawn_remark_marks
      end

      def drawn_remark_plus? : Bool
        @drawn_remark_plus
      end

      def drawn_remark_count : Int32?
        @drawn_remark_count
      end

      def body_line_hover : Int32?
        @body_line_hover
      end
    end
  end
end
