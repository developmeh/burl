require "./app"

module Burl
  module UI
    # **Markdown's task surface in the app: two gestures, one rule.**
    #
    # #292's second half, `#flush_markdown_tasks!` -- *the checkbox
    # catches up with the line*, on the way out of the body editor --
    # and #522's `#toggle_markdown_task!`, which is a click on the box
    # in the reading view.
    #
    # **That first sentence used to end "and nowhere else", and the
    # heading below used to read "the gesture is leaving".** Both were
    # true for two releases and both are now wrong in the same way, so
    # they are corrected here rather than left for the next reader to
    # trip on: this file has a second gesture, it happens in
    # `Mode::Tree` rather than on the way out of the editor, and it is
    # the one a person actually presses.
    #
    # Its own file rather than three more methods in `app_todotxt.cr`
    # for that file's own reason -- it is the todo.txt *grammar's*
    # surface, and this is markdown's -- and beside `app_markdown.cr`,
    # which draws the boxes both of these decide the state of. The rule
    # itself is none of the three files': `Burl::MarkdownFlush` owns it,
    # because `burl-mcp` writes the same lines and a rule spelled at
    # three call sites is a rule that can disagree with itself.
    #
    # ## The leave pass's gesture is leaving, for `#stamp_new_todos!`'s reasons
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
    @[Part("window")]
    class App
      # Which task each checkbox line of the note on screen is (#522),
      # armed by `#markdown_lines` and live only for as long as the
      # layout it came from -- `@md_source_lines`' neighbour, on its
      # pattern and for its reason.
      #
      # Here rather than in `app_markdown.cr` because it exists for this
      # feature: the producer writes a name onto a box from it and
      # `#toggle_markdown_task!` is what that name reaches. Empty for
      # every format except markdown, and empty for a markdown note with
      # no tasks in it -- a miss is "this box carries no action", which
      # is also the answer past `MAX_TODO_TOGGLES`.
      @md_task_ordinals : Hash(Int32, Int32) = {} of Int32 => Int32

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

        # A question's options are its answer, not tasks (plan 308): a box
        # ticked by hand in the editor stays exactly as typed, with no
        # date stamped on it. burl-md writes those lines; this never does.
        answers = Tasks.answer_lines(before)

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
          next if answers.includes?(row)
          next unless row < @body_editor.line_count
          source = @body_editor.line(row)
          next unless source == item.raw
          # **The repair runs first, and it is gated where the flush is
          # gated** (#522). `.restamp` answers non-nil only for a line
          # whose box says open and whose text says done -- a
          # contradiction burl cannot have written -- so the `||` is not
          # a preference between two writes, it is one write with a rare
          # special case in front of it.
          #
          # `#body_row_written?` on **both**, and that is not belt and
          # braces. A legacy note somebody else maintains can contain
          # `- [ ] x 2026-08-22 Call Mom` because a person typed it that
          # way, and the contradiction reads identically whoever made
          # it. Repairing it here would put a date into a line burl has
          # only ever read, which is precisely what #292's ruling and
          # ADR-0031 rule 4 forbid -- and no scenario in the corpus
          # would have caught it, because no legacy fixture happens to
          # carry that shape.
          #
          # `#toggle_markdown_task!` deliberately does **not** carry this
          # gate; see there.
          #
          # `today` and `#todo_creation_date` are two dates on purpose:
          # the flush's is the line's *creation* date, which ADR-0031
          # rule 3 may infer from the block's uuid, and the repair's is
          # the day the marker was typed. They are equal under
          # `BURL_UI_TODAY` and are not the same fact.
          written = body_row_written?(row)
          # A ternary rather than `written && ...` inside the `||`,
          # because Crystal types the false arm of an `&&` as `Bool` and
          # the union then reaches `#replace_body_row!` as
          # `Bool | String`. The compiler said so; it is not a style
          # preference.
          repaired = written ? MarkdownFlush.restamp(source, item.checked, today) : nil
          rewritten = repaired ||
                      MarkdownFlush.flush(source, item.checked,
                        todo_creation_date(row, today), adopt: written)
          next unless rewritten
          replace_body_row!(row, rewritten)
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

      # Tick, or un-tick, the `index`-th markdown checkbox of the note
      # on screen (#522). What a click on its box does, and the markdown
      # half of `#toggle_todo!`.
      #
      # ## It is a different *write*, and that is the ticket
      #
      # `#toggle_todo!`'s body spells a todo.txt line -- `Todotxt.parse_line`
      # over the whole row, then `#completed` -- and running that on
      # `- [ ] Call Mom` rewrites the markdown away. The format guard it
      # opens with is the cheap half of this ticket; `MarkdownFlush.toggle`
      # is the rest, and it moves **both halves** of an adopted line
      # together, because the box and the text are one fact rendered
      # twice and a write that moved one would be the next flush's job
      # to undo.
      #
      # Adoption happens here too, on Paul's decision of 2026-09-12
      # (*"adopt on click is fine, ship it that way"*): a click on a
      # line burl has never written makes it a real task, and the
      # creation date and marker it gains are characters the person did
      # not type. The rule and its one refusal are `MarkdownFlush.toggle`'s.
      #
      # ## Which line is the `index`-th task
      #
      # `MarkdownTasks.scan`'s `index`-th item -- the same list
      # `.ordinals` numbered when `#markdown_lines` put the action name
      # on the box. So the click resolves its number against the list
      # that minted it rather than against a second walk that ought to
      # agree; see `.ordinals` for why the todo.txt arm is allowed an
      # agreement this one is not.
      #
      # The scan here is over `body_text` and the drawing's was over the
      # display text, which are the same lines: `BodyDisplay.strip` only
      # ever removes an `::id` from inside a `[[Text::id]]`, so it can
      # neither add nor remove a line nor stop cmark calling one a
      # tasklist item.
      #
      # ## Three guards, and they are `#toggle_todo!`'s three
      #
      # A named action must not be able to do what the gesture behind it
      # cannot -- `#build_actions`' "no back door":
      #
      #   * **The editing view.** `#structured_body_lines` is nil while
      #     `#editing_body?`, so with the caret in the body there is no
      #     box on screen and no span carrying an action. This line is
      #     what stops a *scripted* step reaching past that.
      #   * **A task the filter is hiding** (#296). An ordinal counts
      #     every task in the note, hidden ones included -- it has to,
      #     or every task below a hidden one would tick its predecessor
      #     -- so a `todo-toggle:N` naming a completed task at a note
      #     that hides them would otherwise reach a box nobody can see.
      #     Asked of `item.checked`, which is the predicate
      #     `#append_list` hides on, and not of the line's todo.txt half.
      #   * **The row is the row the scan reported.**
      #     `#flush_markdown_tasks!`'s rule on the write side, for its
      #     reason: the one thing worse than not ticking a box is
      #     ticking the wrong line.
      #
      # `MAX_TODO_TOGGLES` needs no guard of its own here. `#build_actions`
      # registers that many names and no more, so no larger index has
      # anything to arrive through -- which is the same thing that
      # bounds the todo.txt arm, and `.ordinals` is where a box past it
      # stops being given a name.
      #
      # ## Why it flushes rather than leaving it to the autosaver
      #
      # `#toggle_todo!`'s reason, word for word: this edit happens in
      # `Mode::Tree`, where `#sync_body_to_selection!` deliberately only
      # flushes a body the caret was in. Ticking a box is exactly what
      # makes that sentence stop being true for one frame.
      private def toggle_markdown_task!(index : Int32) : Nil
        return if editing_body?
        return unless @body_note_id

        before = body_text
        item = MarkdownTasks.scan(before)[index]?
        return unless item

        row = item.line
        return unless row < @body_editor.line_count
        source = @body_editor.line(row)
        return unless source == item.raw
        # Ahead of the hidden-task guard: a question's option is never
        # hidden (plan 308), so a ticked one is a box somebody can see.
        return if answer_question!(before, row)
        return if item.checked && hide_completed_tasks?

        today = TODAY_OVERRIDE || Time.local.to_s("%Y-%m-%d")
        # The same repair the leave pass runs, ahead of the toggle for
        # the same reason (#522): a click on a line whose creation date
        # has been pushed into the completion slot would otherwise tick
        # the corruption in rather than fix it. What the person sees is
        # the same either way -- the box they pressed goes from `[ ]` to
        # `[x]` -- which is why this has to be a rule rather than
        # something noticed.
        #
        # **Ungated, where the leave pass gates on `#body_row_written?`,
        # and the asymmetry is the ruling rather than an oversight.**
        # That gate exists so a line burl has only ever *read* is not
        # rewritten. A click is not a read: Paul ruled on 2026-09-12
        # that a click adopts, which is already a rewrite of somebody's
        # text, so a click that also puts a displaced date back is
        # inside the authority the gesture was given rather than outside
        # it. The leave pass has no such authority over a row nobody
        # touched, which is the whole of why the two differ.
        rewritten = MarkdownFlush.restamp(source, item.checked, today) ||
                    MarkdownFlush.toggle(source, item.checked, today,
                      todo_creation_date(row, today))
        return unless rewritten

        replace_body_row!(row, rewritten)
        # A markdown note has no rich spans of its own, and one switched
        # here from `richtext` keeps them (`#set_selected_format!`) --
        # `#flush_markdown_tasks!` above and `#toggle_todo!` next door
        # both carry this pair for the same two reasons.
        sync_rich_spans!(before, body_text)
        @body_autosaver.edited
        flush_body_or_defer!
      end

      # A click on a question's option (plan 308, slice 2): answered
      # through burl-md's edit, never `MarkdownFlush`, so the line stays
      # `- [x] Option A` -- "question items are never adopted". Under
      # `{single}` the edit also unticks the option ticked before, so a
      # click can change more than the row clicked.
      #
      # True when *row* is an option, whether or not anything was
      # written: the caller must not fall through to the box toggle for
      # one. An open short-answer field is answered with text, in the
      # inline editor (app_question.cr), so `todo-toggle:N` naming one
      # does nothing; its mark carries the field's action instead. So
      # does a click on a body that has changed under the edit -- every
      # row it would write is checked before any is. The write is one
      # undo step, however many rows a `{single}` answer moves (slice 3).
      private def answer_question!(before : String, row : Int32) : Bool
        found = nil
        BurlMd.questions(before).each do |q|
          if i = q.items.index { |item| item.line == row }
            found = {q, i}
            break
          end
        end
        return false unless found
        question, index = found
        # A stale question takes no answer until it is reopened (plan 1303):
        # its option is drawn with no action, and this refuses the scripted
        # path to the same row.
        return true if question.state.stale?
        edits = begin
          BurlMd.answer(before, question, index)
        rescue BurlMd::Error
          return true
        end
        write_question_edits!(before, edits, answer: true)
        true
      end
    end
  end
end
