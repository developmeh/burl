require "./app"

module Burl
  module UI
    # #292's second half in the editor: **the checkbox catches up with
    # the line**, on the way out of the body editor and nowhere else.
    #
    # Its own file rather than three more methods in `app_todotxt.cr`
    # for that file's own reason -- it is the todo.txt *grammar's*
    # surface, and this is markdown's -- and beside `app_markdown.cr`,
    # which draws the box this pass decides the state of. The rule
    # itself is neither file's: `Burl::MarkdownFlush` owns it, because
    # `burl-mcp` writes the same lines and a rule spelled at two call
    # sites is a rule that can disagree with itself.
    #
    # ## The gesture is leaving, for `#stamp_new_todos!`'s reasons
    #
    # Word for word the same argument, so it is not repeated here: see
    # `App#stamp_new_todos!`. Writing into a row the user is not on
    # means `#replace_body_row!`, which parks every caret and pushes no
    # undo snapshot, so it is safe exactly when nobody is typing.
    # `#leave_body_editor!` moves the mode before calling this, which is
    # what makes `return if editing_body?` a gate rather than a comment
    # about one.
    #
    # ## What it will and will not rewrite
    #
    # One direction -- text to checkbox -- with one exception that runs
    # once per line, and the whole of the decision about *which* lines
    # is `Burl::MarkdownFlush`'s to state. What this file adds is the
    # two inputs that rule needs and only the app can supply:
    #
    #   * **Was this row written this session** (`#body_row_written?`),
    #     which is the ruling's "adopt on edit and flush" made
    #     answerable. #289 established that the obvious form of this
    #     question -- a comparison against `@body_base` -- is a coin
    #     toss, because `@body_base` moves on every autosave. The entry
    #     snapshot it asks instead does not.
    #   * **Which date to stamp** (`#todo_creation_date`), which is
    #     ADR-0031 rules 2 and 3 and `TODAY_OVERRIDE` on top of them,
    #     already spelled once for `#toggle_todo!` and reused here
    #     rather than re-derived. Its name says todo, and a markdown
    #     checkbox line's second half *is* a todo.txt line, which is the
    #     whole of #292.
    #
    # A markdown note nobody has edited comes out of the editor byte
    # for byte as it went in. That is not an optimisation, it is the
    # ruling: a checkbox somebody else wrote stays prose.
    #
    # ## What this file does not do, and #309 is where it is argued
    #
    # It writes the line and never touches the *drawing* of it. So an
    # adopted item reads back as `- [x] x 2026-09-03 2026-09-02 Call
    # Mom` in the reading view, dates and marker included, where
    # `app_todotxt.cr`'s view of the identical task draws a checkbox and
    # no dates at all. Every character of that is correct and it is
    # nobody's decision yet, which is why it is a ticket rather than a
    # `TODO` here: `app_markdown.cr` has no todo.txt dependency, cmark's
    # item text is not line-addressed, and #286 already declined once to
    # hide burl's own dates from a view.
    class App
      # Set every adopted checkbox's box to what its line says, adopting
      # the lines this session wrote on the way past (#292).
      #
      # ## The scan happens once, before any write
      #
      # cmark decides what is a task, exactly as it does everywhere else
      # in burl, so the walk is over `MarkdownTasks.scan`'s items rather
      # than over the buffer's rows: `- [ ]` in a fenced code block is
      # text, a quoted checkbox is not a task, and a box nested four
      # lists deep is one. That ruling is #273's and #292 does not touch
      # it.
      #
      # Scanning once and then editing is safe because **no rewrite here
      # changes the line count and none changes the document's
      # structure**. Adoption inserts a date, a marker and a completion
      # date into the middle of a line and the flush sets one character
      # of its checkbox cell; the sentinel -- indent, list marker, cell,
      # the whitespace after it -- is carried through untouched by
      # construction (`MarkdownTasks.split_sentinel` is a cut, and
      # `parts[0] + parts[1] == line`). So every `item.line` still
      # addresses its own row after the row above it grew.
      #
      # `source == item.raw` is the assertion that would notice the day
      # that stops being true, and it costs a string compare per task.
      # A row that fails it is skipped rather than rewritten, because
      # the one thing worse than not flushing a checkbox is flushing the
      # wrong line.
      private def flush_markdown_tasks! : Nil
        return unless @body_format == Tasks::MARKDOWN_FORMAT
        return if editing_body?
        return unless @body_note_id

        before = body_text
        items = MarkdownTasks.scan(before)
        return if items.empty?

        today = TODAY_OVERRIDE || Time.local.to_s("%Y-%m-%d")
        # Where the caret was, and how far a rewrite pushed it along its
        # own line -- `#stamp_new_todos!`'s bookkeeping, for the same
        # reason and with the same `#common_prefix_size` rule about
        # which carets move.
        caret = @body_editor.cursor
        shift = 0
        touched = false
        items.each do |item|
          row = item.line
          next unless row < @body_editor.line_count
          source = @body_editor.line(row)
          next unless source == item.raw
          rewritten = MarkdownFlush.flush(source, item.checked,
            todo_creation_date(row, today), adopt: body_row_written?(row))
          next unless rewritten
          replace_body_row!(row, source, rewritten)
          if row == caret.row && caret.col >= common_prefix_size(source, rewritten)
            shift = rewritten.size - source.size
          end
          touched = true
        end
        return unless touched
        @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(caret.row, caret.col + shift))

        # A markdown note has no rich spans of its own, and one switched
        # here from `richtext` keeps them (`#set_selected_format!`) --
        # `#stamp_new_todos!` and `#toggle_todo!` both carry the same
        # two lines for the same pair of reasons.
        sync_rich_spans!(before, body_text)
        @body_autosaver.edited
      end
    end
  end
end
