require "./app"

module Burl
  module UI
    @[Part("window")]
    class App
      # Plan 285 D1 (note 1496; Paul's rulings on REVIEW 1539): the reading
      # caret Escape leaves behind, drawn dimmed where the editor's caret
      # was, until Ctrl+E picks it up, a click places a live caret, another
      # note is shown, or its line is deleted. Its own file because every
      # write to its state is here; the geometry it stands on is
      # `app_read_caret.cr`'s.

      # Coming back from the editor with Escape: the tree takes the keys,
      # in one press as it always has (Paul, #476), and the position the
      # editor was at is kept for the next time the editor is entered from
      # here. It is drawn, dimmed (`#draw_read_kept`), which revises #476's
      # "kept -- not drawn" (Paul, plan 285 D1, REVIEW 1539).
      #
      # Kept by its line's stable id and a column, not as an offset: the
      # reading view rewrites the buffer in place without a reload (a table
      # cell's commit, "+ row", a question's field, a board or table drag,
      # a todo.txt tick), and an offset kept across one of those lands
      # wherever the text slid to (burl-support2's F1, measured: a longer
      # cell above moved it to another line). An offset is kept only for a
      # line with no id to find again.
      @read_kept_line : {String, Int32}? = nil
      @read_kept : Int32? = nil
      @read_kept_note : Int64? = nil

      private def read_take_from_editor! : Nil
        read_blur!
        read_keep_at!(body_offset_of(@body_editor.cursor))
      end

      # The kept position as an offset into the body as it is now, or nil
      # when it belongs to another note or its line is gone.
      private def read_kept : Int32?
        return nil unless @read_kept_note == @body_note_id
        if at = @read_kept_line
          read_offset_of(at)
        else
          @read_kept
        end
      end

      # Keeps `offset` in the shown note, as an Escape would have; also N3's
      # Apply putting the dimmed caret back after `#reset_to!`.
      private def read_keep_at!(offset : Int32) : Nil
        @read_kept_line = read_line_of(offset)
        @read_kept = @read_kept_line ? nil : offset
        @read_kept_note = @body_note_id
      end

      private def read_forget_kept! : Nil
        @read_kept_line = nil
        @read_kept = nil
        @read_kept_note = nil
      end

      # After a reload (plan 285 D1, Paul's Q4 on REVIEW 1539). Another
      # note's body clears the kept position, so coming back shows none
      # (Q3). A line that is gone clears it too (Q4), unlike the live
      # caret, which keeps its offset: a dimmed caret on a line nobody
      # wrote is a place the note no longer has. A position kept by line
      # needs nothing else here; `#read_kept` finds the line afresh.
      #
      # The first line is the Q3 rule as such. The second would also clear a
      # position kept by line on a note switch, since a stable id is unique
      # across the file and the other note has no such line; so removing
      # only the first changes nothing a spec can see (measured: that mutant
      # survives, and removing both turns Q3's example red). It stays for a
      # position kept as an offset, for a line with no id: `#read_kept`'s
      # note compare hides that one while another note is shown, and would
      # show it again on the way back.
      private def restore_read_kept!(prior_note : Int64?) : Nil
        return read_forget_kept! unless prior_note == @body_note_id
        if (at = @read_kept_line) && read_offset_of(at).nil?
          read_forget_kept!
        end
      end

      # The position the last Escape out of the editor kept, drawn as the
      # same caret in a lighter grey (plan 285 D1; Paul, REVIEW 1539 Q1:
      # "The same 1 px caret in a lighter grey"). Never beside a live caret
      # (`#read_kept_stop`), so exactly one caret is ever drawn.
      #
      # The frames used (196,196,196); this is `Chrome.selection_dim`,
      # (200,200,200) under `Theme::BURL`, so the colour follows a scheme
      # switch like every other chrome grey. It is also what the tree's
      # dimmed row uses, which is the same idea: a place that is not live.
      private def read_kept_color : Raylib::Color
        Chrome.selection_dim
      end

      # Where the dimmed caret stands in `lines`, or nil when none is to be
      # drawn: nothing kept for this note, not the reading view (the editor
      # draws its own caret, and a shown reference or the calendar has no
      # `#read_caret_lines`), or the matrix, which has no caret (#476).
      #
      # No live caret can be standing beside it: `#read_move_to` is the one
      # way a live caret is placed, and it forgets the kept position.
      private def read_kept_stop(lines : Array(StyledLine)) : ReadStop?
        kept = read_kept
        return nil unless kept && read_caret_lines.same?(lines)
        return nil if matrix_view?
        read_caret_stop(lines, kept)
      end

      private def draw_read_kept(lines : Array(StyledLine)) : Nil
        return unless stop = read_kept_stop(lines)
        return unless y = read_row_y(stop.row)
        Raylib.draw_rectangle(body_text_x + stop.x, y, READ_CARET_WIDTH, ROW_HEIGHT, read_kept_color)
        @drawn_read_kept = {body_text_x + stop.x, y}
      end

      # Where the dimmed caret was drawn this frame, for the manifest and
      # the caret trace; nil when it was not.
      @drawn_read_kept : {Int32, Int32}? = nil

      # Cleared with the pane's other per-frame records (`#forget_read_caret_frame!`).
      private def forget_read_kept_frame! : Nil
        @drawn_read_kept = nil
      end

      # Puts back the dimmed caret a same-note follow left
      # (`app_nav_place.cr`'s `NavPlace`), as `#restore_read_caret!` puts
      # back the live one. Here for the same `checks.burl-seams` reason.
      private def restore_read_kept!(line : {String, Int32}?, kept : Int32?, note : Int64?) : Nil
        @read_kept_line, @read_kept, @read_kept_note = line, kept, note
      end
    end
  end
end
