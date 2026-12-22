require "./app"

module Burl
  module UI
    # Plan 430, slice 6b (frames todo6b-1-gutter and todo6b-3-wrapped,
    # approved 2026-11-26): lint mark E in a todo.txt note's READING view.
    # A todo.txt line that schedules a recipe this machine has not accepted
    # (`Recipe::TodoLint`) gets the lint bar in the body gutter and, under
    # its last row, the sentence on rows of its own, in the lint red. The
    # editing view draws the same mark through the plain path's slots
    # (app_recipe_lint.cr); the reading view is the structured renderer,
    # which has no slots, so the mark is laid out *in the lines*: the bar is
    # an `under` span pinned into the gutter, and the reason rows are lines
    # with no `src`, which the reading caret and a click already pass over
    # (app_read_caret.cr). Nothing here is drawn in the Tasks aggregate.
    class App
      # What the marks were computed from: the note, the commit count, and
      # the very text object (held, so its identity cannot be reused). This
      # is asked per row of a frame, so it is an identity check and never a
      # hash of the text.
      @todo_marks_key : {Int64, Int64, String}? = nil
      @todo_marks_text : String? = nil
      # The marks of the open note by task index (the 0-based ordinal among
      # its non-blank lines, which is `Todotxt.parse`'s own).
      @todo_marks = {} of Int32 => Burl::Recipe::Issue

      # What the last drawn reading frame said, for the manifest: it is
      # written after the window and the database have closed, so it cannot
      # ask (`@drawn_run_bar`'s reason).
      @drawn_todo_marks = [] of Burl::Recipe::Issue
      @drawn_todo_reason_rows = 0
      # The reason rows the layout last built.
      @todo_reason_rows_built = 0

      # Whether the pane is the todo.txt list reading view, the one that
      # draws the mark: not editing, not a reference shown in the pane, and
      # not the matrix, the calendar or the changes view.
      def todo_reading_marks? : Bool
        @body_format == "todotxt" && @shown.nil? && !editing_body? &&
          !matrix_view? && !calendar_view? && !changes_view?
      end

      # The marks, by task index. Asked again only when the text changes or
      # something commits, because an acceptance is a row and not a note.
      def todo_reading_marks : Hash(Int32, Burl::Recipe::Issue)
        return NO_TODO_MARKS unless todo_reading_marks? && (id = @body_note_id)
        text = body_text
        key = {id, @db.commits, schedule_today}
        return @todo_marks if key == @todo_marks_key && @todo_marks_text.same?(text)
        begin
          issues = todo_marks_of(text)
          lines = text.split('\n')
          marks = {} of Int32 => Burl::Recipe::Issue
          issues.each do |issue|
            ordinal = (0...issue.line - 1).count { |row| !lines[row].blank? }
            marks[ordinal] ||= issue
          end
          @todo_marks = marks
          @todo_marks_key = key
          @todo_marks_text = text
        rescue Burl::PathEmptyRefused
          # Away: the marks it had stand (`#refresh_recipe_lint!`'s rule).
        end
        @todo_marks
      end

      NO_TODO_MARKS = {} of Int32 => Burl::Recipe::Issue

      # The marks for a layout about to be built, and the count of reason rows
      # it will add starts again from none. Here so that every write of the
      # count is in this file (`checks.burl-seams`: app state is written in
      # one file).
      private def begin_todo_layout_marks : Hash(Int32, Burl::Recipe::Issue)
        @todo_reason_rows_built = 0
        todo_reading_marks
      end

      # The reading view reserves the gutter while it has a mark, and only
      # then (Paul, 2026-11-26, slice 6b item 1).
      def todo_gutter? : Bool
        !todo_reading_marks.empty?
      end

      # A digest of the marks, for the layout memo's key: a mark is not in
      # the buffer, and the gutter it brings changes the wrap.
      def todo_marks_digest : UInt64
        marks = todo_reading_marks
        marks.empty? ? 0_u64 : marks.map { |k, v| {k, v.message} }.hash
      end

      # The mark under task line `first` of `lines`: the bar on its first
      # row and the reason on rows of their own under its last, each with
      # its own bar (item 2). A line that waits is drawn in amber, with a run
      # button after the last word (app_todo_waits.cr).
      private def todo_mark_rows!(lines : Array(StyledLine), first : Int32, issue : Burl::Recipe::Issue, index : Int32) : Nil
        head = lines[first]
        ink = issue.waits ? RUN_CHANGED : LINT_INK
        spans = head.spans.dup
        spans[0] = spans[0].copy_with(x: 0)
        lines[first] = StyledLine.new([todo_lint_bar(head.indent, ink)] + spans, head.indent, head.clip)
        button = issue.waits ? FIX_GAP + todo_run_button_w : 0
        room = {body_text_width - head.indent - LINT_REASON_INDENT - button, 80}.max
        wrap_lint_reason(issue.message, room).each do |piece|
          lines << StyledLine.new([
            todo_lint_bar(head.indent, ink),
            StyledSpan.new(piece, ink, MENU_FONT_SIZE, x: LINT_REASON_INDENT, dy: 2),
          ], head.indent)
          @todo_reason_rows_built += 1
        end
        lines[-1] = with_todo_run_button(lines[-1], index) if issue.waits
      end

      # The bar: a box pinned into the gutter, beside the line's row.
      private def todo_lint_bar(indent : Int32, ink : Raylib::Color) : StyledSpan
        StyledSpan.new("", ink, @settings.font_size, x: 1 - BODY_GUTTER_W - indent,
          box: SpanBox.new(dy: -1, w: LINT_BAR_W, h: ROW_HEIGHT - 2), under: true)
      end

      # Called by the draw, once a frame, so the manifest can say what was drawn.
      private def note_drawn_todo_marks! : Nil
        marks = todo_reading_marks
        @drawn_todo_marks = marks.values
        @drawn_todo_reason_rows = marks.empty? ? 0 : @todo_reason_rows_built
      end
    end
  end
end
