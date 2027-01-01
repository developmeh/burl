require "./app"

module Burl
  module UI
    @[Part("window")]
    class App
      # CARETBOUNCE C3 (plan 285, note 1523): when an outside write adds or
      # removes rows above the caret, the view keeps the caret's line where
      # you were looking. C1 and C2 keep the caret on its LINE across the
      # reload; without this the scroll stayed put while that line slid,
      # here ten rows down and off the screen (measured: scroll 20 before
      # and after, the caret's line from row 54 to 64).
      #
      # Only when the caret was on screen: a caret already scrolled out of
      # view has no place on screen to keep, and moving the view to it
      # would be a jump nobody asked for.

      # The caret's visual row in the pane's layout and the layout's row
      # count -- the reading caret in the reading view, the editor's caret
      # in the editor -- or nil when neither is placed. With no reading
      # caret, the dimmed one Escape kept stands in for it, so an outside
      # write keeps that at its height too (plan 285 D1, REVIEW 1539 Q4).
      private def caret_visual_row : {Int32, Int32}?
        if editing_body?
          layout = body_layout
          wrapped = layout.wrapped_lines(@body_wrap)
          rows = body_rows(wrapped)
          index = layout.visual_index_of(display_pos(@body_editor.cursor), wrapped) || return nil
          {rows.visual_of(index), rows.size}
        elsif (offset = read_caret || read_kept) && (lines = read_caret_lines) && (stop = read_caret_stop(lines, offset))
          {stop.row, lines.size}
        end
      end

      # The editor caret's row on screen whichever view is showing, nil when
      # off screen: for a caret taken from the editor while another mode
      # (the merge preview, N3) covers it.
      private def editor_caret_screen_row : Int32?
        layout = body_layout
        wrapped = layout.wrapped_lines(@body_wrap)
        rows = body_rows(wrapped)
        index = layout.visual_index_of(display_pos(@body_editor.cursor), wrapped) || return nil
        screen = rows.visual_of(index) - @body_scroll.offset
        screen >= 0 && screen < body_visible_rows ? screen : nil
      end

      # Where the caret is on screen, in rows from the top of the pane, or
      # nil when it is off screen or not placed.
      private def caret_screen_row : Int32?
        visual = caret_visual_row || return nil
        screen = visual[0] - @body_scroll.offset
        screen >= 0 && screen < body_visible_rows ? screen : nil
      end

      # The reading view's keep, put off to the next body draw
      # (`#apply_deferred_caret_screen_row!`). Its new row needs the new body
      # laid out, and laying the reading view out is not neutral: it is
      # what records what was "drawn" (`@md_question_drawn`, which a "mark
      # stale" link checks against, burl-support's F1). Laid out inside the
      # reload, an agent's heading inserted above counted as drawn before any
      # frame drew it, and a click on the old link closed it
      # (question-stale-moved, measured on a493391c). The draw lays it out
      # anyway, so the keep goes there.
      #
      # Kept with its note. Several writes can be adopted before one draw
      # (each reload measures the screen row afresh), and while a keep is
      # pending the scroll has not moved yet, so a second reload would
      # measure the caret as off screen and drop the keep. So a reload of
      # the same note keeps the pending row: it is still where the person
      # last saw the caret.
      @caret_screen_deferred : {Int64?, Int32}? = nil

      # The screen row a reload of `note` keeps: the one already pending for
      # it, or where the caret is now.
      private def caret_screen_row_to_keep(note : Int64?) : Int32?
        if (pending = @caret_screen_deferred) && pending[0] == note
          return pending[1]
        end
        caret_screen_row
      end

      private def defer_caret_screen_row!(note : Int64?, screen : Int32?) : Nil
        @caret_screen_deferred = screen.try { |row| {note, row} }
      end

      private def apply_deferred_caret_screen_row! : Nil
        return unless pending = @caret_screen_deferred
        @caret_screen_deferred = nil
        keep_caret_screen_row!(pending[1]) if pending[0] == @body_note_id
      end

      # After a reload: scroll so the caret's line is back on `screen`.
      private def keep_caret_screen_row!(screen : Int32?) : Nil
        return unless screen
        visual = caret_visual_row || return
        @body_scroll.update(visual[1], body_visible_rows)
        @body_scroll.scroll_to(visual[0] - screen)
      end
    end
  end
end
