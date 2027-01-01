require "./app"

module Burl
  module UI
    @[Part("window")]
    class App
      # Plan 285 N1 (note 1523, part two): when the open note is laid out
      # again without being reloaded, the caret's line stays at its height
      # on screen. A re-layout can come from a window resize, a divider
      # drag, a font size, wrap or tab-size change, an image scale, an
      # embedded card or view whose source changed, or an image that
      # arrived. Measured on 52c156f8: narrowing the body moved the caret's
      # line from y 318 to 736, nine font steps down took it off screen,
      # and an image arriving above it took it off screen too.
      #
      # CARETBOUNCE C3 (app_caret_anchor.cr) keeps the caret's height
      # across a reload. This file covers the frames with no reload, so it
      # works from what the previous frame drew. Each frame records where
      # the caret was on screen and what the layout was laid out from. On
      # the next frame, if the layout's inputs changed and nothing else
      # did, it scrolls the caret back to that row. "Nothing else" means:
      # the same note, the same view, the caret in the same place, and the
      # scroll where that frame left it. So a wheel turn, a caret move, a
      # reload (C3's own keep) or a jump to a search result is never
      # undone here.
      #
      # View toggles count as a re-layout too: a table's sort or filter,
      # hiding done tasks, the changes view, switching the body's view.
      # Paul ruled that in the terminal, 2026-11-18, relayed by
      # burl-coordinator and recorded on note 1523 (item 2), after
      # burl-support2's break pass found them uncompensated.
      #
      # Left as they were:
      # - A remark card you open above the caret, or a table row you add
      #   or drag: your own change to the note's content. Whether the view
      #   should compensate for the card is N2, a question for Paul (note
      #   1523).
      # - Ctrl+F revealing lines it had hidden: find exists to move you
      #   to the match, so holding the old line would fight it
      #   (burl-coordinator, 2026-11-18, recorded on note 1523).
      # - A strip opening above the text (the guidance box, the find bar),
      #   which moves the pane's top, not the caret's row in the pane.
      #   Paul ruled it on note 1523 (2026-11-18, "N1 review, item 1"):
      #   "A. It moves down with the text, as today; only re-wraps are
      #   compensated".

      # The previous frame's caret on screen, nil when there was no caret
      # or it was off screen.
      record RelayoutAnchor,
        note : Int64?,
        editing : Bool,
        caret : {Int32, Int32},
        scroll : Int32,
        screen : Int32,
        layout : UInt64

      @relayout_anchor : RelayoutAnchor? = nil

      # What the keep holds still, as a key compared between two frames:
      # the inline field that has the keys, or else the caret (the
      # editor's row and column, or the reading caret's source offset).
      # nil when there is neither. Any caret move, a reload's re-anchoring
      # included, or focus moving to or between fields, reads as "it
      # moved".
      #
      # The field first (burl-coordinator, 2026-11-18, recorded on note
      # 1523 for Paul's review): "the thing holding the keys is your
      # place". burl-support2 found that typing in a table's filter, with
      # the reading caret below the table, held the caret's line still,
      # so the field being typed into slid down the screen by the rows
      # each keystroke hid.
      #
      # With no reading caret, the dimmed one Escape left (plan 285 D1,
      # `#read_kept`) is held, as `#caret_visual_row` reads it: REVIEW 1539
      # Q4 has it keep its height like the live caret.
      private def relayout_caret_key : {Int32, Int32}?
        if field = focused_field_key
          field
        elsif editing_body?
          cursor = @body_editor.cursor
          {cursor.row, cursor.col}
        elsif offset = read_caret || read_kept
          {-1, offset}
        end
      end

      # The reading view's inline field that has the keys, as {kind,
      # index}, or nil: a question's answer field, a table cell, a
      # table's filter, a board's new-column name. Kinds are negative so
      # no field key equals a caret key.
      private def focused_field_key : {Int32, Int32}?
        return nil if editing_body?
        if index = @question_field
          {-2, index}
        elsif index = @table_cell
          {-3, index}
        elsif index = @table_filter
          {-4, index}
        elsif @board_naming
          {-5, 0}
        end
      end

      # That field's row in the reading view's laid-out lines, or nil. The
      # question field and the table cell record their row as they are
      # laid out; the filter box and the board-name box carry their action.
      private def focused_field_row(lines : Array(StyledLine)) : Int32?
        key = focused_field_key || return nil
        case key[0]
        when -2 then @question_field_caret_line
        when -3 then @table_cell_line
        else
          action = key[0] == -4 ? App.table_filter_action(key[1]) : BOARD_NAME_FIELD_ACTION
          lines.index { |line| line.spans.any? { |span| span.action == action } }
        end
      end

      # The held thing's visual row and the layout's row count: the
      # focused field's in the reading view, or the caret's
      # (`#caret_visual_row`).
      private def relayout_visual_row : {Int32, Int32}?
        return caret_visual_row unless focused_field_key
        lines = structured_body_lines || return nil
        row = focused_field_row(lines) || return nil
        {row, lines.size}
      end

      # Where the held thing is on screen, in rows from the pane's top, or
      # nil when it is off screen or not placed.
      private def relayout_screen_row : Int32?
        visual = relayout_visual_row || return nil
        screen = visual[0] - @body_scroll.offset
        screen >= 0 && screen < body_visible_rows ? screen : nil
      end

      # A digest of everything the body's layout depends on except its
      # text. Each one is an input that changes where rows wrap or how
      # tall they are: the width the text may use (window, dividers,
      # context pane, conflict gutter), the font size, the editor's
      # wrap-at, the tab size, the image scale, the visible rows, the notes
      # an embedded card or view quotes (`#embed_writes_key`), the note's
      # attachments, an SVG raster that has landed, and the view toggles:
      # each table's sort and filter (`@table_views`, the open filter field
      # and its text), hidden done tasks, and the changes view being
      # shown (`changes_view?`).
      #
      # Not the body's view: the matrix and the calendar never lay the
      # caret out, so no frame could keep it across the switch. See
      # `#note_caret_before_view_switch!` below.
      #
      # Not `@seen_generation`, though the memo has it beside
      # `changes_view?`: the toggle moves `changes_view?` alone, and what
      # moves `@seen_generation` (the seen marks being refreshed) is not
      # a toggle. In, it would be an input no example could fail on.
      #
      # Not the rest of `#table_views_key`: the filter field's caret column
      # moves as you type, and a row being added or dragged is your own
      # change to the table's content.
      #
      # Not `@embed_generation`, though the reading view's memo uses it:
      # it moves on every write of this note's own body (`#write_body!`),
      # and opening a remark card flushes the body. With it in, opening a
      # card above the caret was compensated (y 648 kept, scroll 0 → 4),
      # which is N2's open question, not this.
      private def relayout_layout_key : UInt64
        {body_text_width, @settings.font_size, @settings.wrap_at, @settings.tab_size_clamped,
         @settings.image_scale_percent_clamped, body_visible_rows,
         embed_writes_key, @attachments, svg_generation,
         @table_views.to_a, @table_filter, table_filter_text, hide_completed_tasks?,
         changes_view?}.hash
      end

      # Switching the body's view (`#set_selected_view!`): a todo.txt
      # note's matrix or calendar lays no caret out, and entering one
      # scrolls the body to the top. Measured on lane-relayout before
      # this: list, matrix, list again came back at scroll 0 with the
      # caret's line (line 20, y 318) off screen. So the caret's row is
      # noted as the list is left, kept with its note while a view
      # without a caret is shown, and put back when the list returns.
      @relayout_view_screen : {Int64?, Int32}? = nil

      private def note_caret_before_view_switch! : Nil
        screen = caret_screen_row || return
        @relayout_view_screen = {@body_note_id, screen}
      end

      # A reload that shows the noted note back in the list, not by a switch
      # (another program or a drain set its view, plan 285 RELAYOUT-
      # VIEWLEAK): the noted row is for a switch back, and none is coming,
      # so it goes. Kept, it was applied at the note's next return to the
      # list, from a later trip that noted nothing because the caret was
      # off screen: measured, scroll 19 against 0 for the same trip with
      # no history. A reload that keeps the note in the matrix or the
      # calendar keeps the row, as a reload of another note does.
      private def forget_view_switch_row_if_back_in_list! : Nil
        pending = @relayout_view_screen || return
        @relayout_view_screen = nil if pending[0] == @body_note_id && @body_view.nil? # rule:viewleak
      end

      # After the switch: back in a view that lays the caret out, the
      # noted row is applied at the next body draw, through CARETBOUNCE
      # C3's deferred keep (app_caret_anchor.cr), since the new view is
      # laid out there.
      private def keep_caret_after_view_switch! : Nil
        return unless @body_view.nil?
        pending = @relayout_view_screen || return
        @relayout_view_screen = nil
        defer_caret_screen_row!(pending[0], pending[1]) if pending[0] == @body_note_id
      end

      # At the body's layout point, before anything follows the caret:
      # when only the layout changed since the last frame, put the held
      # thing (the focused field, or the caret's line) back on the row it
      # was on. The row is clamped to the pane, so a pane that got shorter
      # keeps it on the last row rather than below it.
      private def keep_caret_across_relayout! : Nil
        anchor = @relayout_anchor || return
        return unless anchor.note == @body_note_id && anchor.editing == editing_body?
        return unless anchor.scroll == @body_scroll.offset && anchor.caret == relayout_caret_key
        return if anchor.layout == relayout_layout_key
        visual = relayout_visual_row || return
        @body_scroll.update(visual[1], body_visible_rows)
        @body_scroll.scroll_to(visual[0] - {anchor.screen, body_visible_rows - 1}.min)
      end

      # The reading view's layout point (`#draw_body_pane`), before any row
      # is placed: the keep, then the record. The reading view does not
      # follow its caret, so nothing moves the scroll between the two.
      private def keep_read_caret_across_relayout! : Nil
        keep_caret_across_relayout!
        record_caret_for_relayout!
      end

      # After this frame's scroll is settled: what the next frame compares
      # against.
      private def record_caret_for_relayout! : Nil
        @relayout_anchor = nil
        caret = relayout_caret_key || return
        screen = relayout_screen_row || return
        @relayout_anchor = RelayoutAnchor.new(@body_note_id, editing_body?, caret,
          @body_scroll.offset, screen, relayout_layout_key)
      end
    end
  end
end
