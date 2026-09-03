require "burl-backend/burl"
require "./app"
require "./app_structured_view"
require "./body_display"
require "./footer"
require "./palette"

module Burl
  module UI
    # The Eisenhower matrix: a second *view* over a todo.txt note
    # (ticket #325).
    #
    # ## It is a view, not a format
    #
    # `notes.format` still says `todotxt`, the buffer is still the same
    # bytes, the editing view is unchanged, and every other reader of the
    # note -- `Burl::Tasks`, `burl-mcp`, the exporters, the aggregate
    # panel -- sees exactly what it saw before. What changed is one
    # column, `notes.view`, and which producer `#structured_body_lines`
    # asks for its `Array(StyledLine)`. That is the whole mechanism, and
    # keeping it that small is what makes the headline claim true: a
    # matrix is a rendering of *any* todo.txt file, one in a `.burl` or
    # one somebody imported off disk, and it stores nothing in the text
    # that the text did not already say.
    #
    # So this is a fourth producer beside `#markdown_lines`,
    # `#todotxt_lines` and `#richtext_lines`, and it is deliberately not
    # a fifth arm of the `case @body_format` that picks between them:
    # the format says how the body is *read*, the view says how the
    # reading is *drawn*, and those are two questions with two answers.
    #
    # ## The quadrant is the `ike:` pair and nothing else
    #
    # `Burl::Ike` owns the vocabulary and argues for it -- the key, the
    # four values, and why `drop` rather than `delete`. What belongs
    # here is the consequence for this file: **nothing in it reads
    # `priority` or `due:` to decide where a task goes.** Deriving the
    # quadrant from those with the pair as an override was proposed and
    # rejected, because two encodings that can disagree is the failure
    # #291 was careful to avoid. `(A) ... ike:drop` is not a
    # contradiction and this view must never treat it as one: priority
    # is ordering, the quadrant is triage, and a renderer that
    # "helpfully" reconciled them would be inventing a third opinion.
    #
    # ## It shows only assigned tasks, and that is the design
    #
    # A task with no `ike:` pair is not drawn here. It is not hidden, it
    # is not lost, and it is not waiting in a tray: it is in the note,
    # in the editing view, in the counts one column over, and in every
    # export -- and this view simply does not place it, because it has
    # not been told where. An unsorted tray was proposed and withdrawn,
    # and the withdrawal is what makes everything downstream simple:
    # every drawn task is already in a quadrant, so there is no
    # outside-the-grid case anywhere -- not in the drawing, not in the
    # hit test, and not in the drag #325's third commit adds.
    #
    # Assignment therefore happens somewhere else, caret-scoped, in the
    # CONTEXT column's TODO section (`app_todo_context.cr`). Two
    # gestures, two jobs, two modes: you assign while reading or editing
    # a *line*, and you arrange once you are looking at the *matrix*.
    #
    # ## Nesting is irrelevant here, on purpose
    #
    # #291 reads the indentation of a todo.txt note as a parent/child
    # relation and `Burl::TaskNesting` is the authority on it. This view
    # ignores it completely: a task is placed by its own pair, a parent
    # in one quadrant and its child in another is a legal and expected
    # state, and nothing here cascades anything down a subtree. The two
    # readings answer different questions about the same lines -- "what
    # depends on what" and "what does my load look like right now" --
    # and they do not have to agree.
    #
    # That is also why the tasks inside a quadrant are drawn flat, with
    # no indent: an indent here would be drawing #291's answer inside
    # #325's picture, where the enclosing task may well not be.
    #
    # ## The grouping is visual and the file never moves
    #
    # No line is reordered, ever. Rewriting the buffer to group by
    # quadrant would move nearly every line on the first render, re-mint
    # a block id per line (#306 measured a whole-note write minting one
    # object per line), and make a merge with another copy noisy for no
    # gain at all -- the pair already says which quadrant a line is in,
    # and this file reads it.
    class App
      # `notes.view`'s value for this view. One place, because the
      # column, the toggle and the manifest field all have to agree
      # about the string.
      #
      # `nil` -- the absence of this value -- is the format's own
      # rendering, and an *unrecognised* value is treated as that too.
      # A `.burl` written by a build with one more view than this one
      # opens in the list rather than refusing, which is
      # `Burl::Note#view`'s reason for carrying no enumeration.
      MATRIX_VIEW = "matrix"

      # Air between the two columns, and the width the vertical rule
      # sits in the middle of. `TABLE_GUTTER_PX`'s value and its reason:
      # the font is proportional, so columns are pinned by `StyledSpan#x`
      # and the gap between them has to be real pixels rather than
      # spaces.
      MATRIX_GUTTER_PX = 14
      # A column narrower than this is not worth drawing a task in, so
      # a very narrow window overflows the pane rather than shrinking
      # both columns to nothing -- `TABLE_MIN_COL_PX`'s call, made for
      # the same reason one level up.
      MATRIX_MIN_COL_PX = 48

      # The rules. Both are filled rectangles, never `draw_line` or
      # `draw_rectangle_lines`: HANDOFF.md records those primitives
      # rasterising ~122 pixels differently between hardware GL and
      # llvmpipe, which would make a golden of this view meaningful only
      # on the renderer it happened to be recorded with.
      #
      # Sharing `MD_TABLE_RULE`/`MD_TABLE_COLUMN`'s roles rather than
      # minting a third pair, on `#draw_tasks_filter_button`'s call
      # about `REFLOW_BUTTON_BG`: this is the same kind of thing a table
      # rule is -- chrome separating cells of a grid -- and its own grey
      # would claim it was a different kind of thing.
      MATRIX_RULE   = MD_TABLE_RULE
      MATRIX_COLUMN = MD_TABLE_COLUMN

      # What a quadrant with nothing in it says. A real answer rather
      # than an empty box: "you have nothing to delegate" is worth
      # reading, and a quadrant drawn with no label under it would look
      # like a rendering that failed.
      MATRIX_EMPTY_LABEL = "(none)"

      # The four quadrants in the two-by-two arrangement every drawing
      # of this matrix has used since 1954: urgent to the left,
      # important at the top.
      #
      #     DO        SCHEDULE
      #     DELEGATE  DROP
      #
      # Derived from `Burl::Ike::QUADRANTS` rather than written out, so
      # the order the model reports and the order the grid draws cannot
      # drift apart -- `TODO_PRIORITY_LABELS`' argument, applied to a
      # list that is even shorter and even easier to retype wrongly.
      def self.matrix_bands : Array(Array(String))
        Ike::QUADRANTS.each_slice(2).to_a
      end

      # --- the toggle ----------------------------------------------------

      # The action name, spelled here and registered in
      # `#build_actions`. Not in the `tasks-*` family, on
      # `TASKS_FILTER_ACTION`'s reasoning: those belong to #180's panel
      # in the other column.
      MATRIX_VIEW_ACTION = "toggle-matrix-view"

      # `MATRIX_VIEW_BTN_W` fits both labels at
      # `CONTEXT_SECTION_FONT_SIZE` with room either side, measured and
      # rounded up; one fixed width keeps the rectangle still while the
      # word in it changes, which is `TASKS_FILTER_BTN_W`'s call.
      MATRIX_VIEW_BTN_W = 62
      MATRIX_VIEW_BTN_H = ROW_HEIGHT - 6

      @matrix_view_button = RaylibWidgets::Button.new(
        "", MATRIX_VIEW_ACTION,
        width: MATRIX_VIEW_BTN_W, height: MATRIX_VIEW_BTN_H)

      # Is the selected note drawn as a matrix right now?
      #
      # `@body_view` and not the selected row's column, for
      # `#code_language`'s reason one file over: `#sync_body_to_selection!`
      # flushes the outgoing note *after* the selection has moved, so
      # during that flush the row is the note being arrived at and the
      # ivar is the note being drawn.
      #
      # Gated on the format as well as the value, so a `view` of
      # `'matrix'` left on a note somebody then switched to markdown is
      # inert rather than wrong. That is the same tolerance
      # `#set_extension`'s comment describes from the other side: a
      # round trip through another format and back has to be lossless,
      # so the column is not cleared on a format change and the readers
      # ask both questions instead.
      def matrix_view? : Bool
        @body_format == Burl::Tasks::FORMAT && @body_view == MATRIX_VIEW
      end

      # Is there a view button on this frame?
      #
      # Under the same roof as #296's filter and on the same terms: it
      # is a lens over the note's tasks, it lives as a row of the TASKS
      # section rather than as a section of its own, and it is drawn in
      # `Mode::Tree` *and* in `EditBody` because `PressRoute` turns a
      # press in this column during an edit into a `LeaveAndClick` --
      # leaving `EditBody` first and routing the click afterwards -- so
      # a control that existed in only one of the two modes would be
      # hit-tested at a geometry it was never drawn at.
      #
      # Only for `todotxt`, which is narrower than `#tasks_section_visible?`
      # and deliberately so: a markdown checklist's items have a
      # todo.txt reading since #292, but `ike:` is burl's vocabulary for
      # a *todo.txt* line, and offering a matrix over prose with boxes
      # in it would be promising a rendering `#matrix_lines` is not
      # asked for. Extending it there is a decision, not an oversight.
      def matrix_view_visible? : Bool
        return false unless tasks_section_visible?
        @body_format == Burl::Tasks::FORMAT
      end

      # Air between the two lens buttons when both are showing.
      # `CONTEXT_PAD`'s value, so the gap in the middle matches the one
      # at either end and the pair reads as one row rather than as two
      # controls that happened to land near each other.
      MATRIX_VIEW_BTN_GAP = CONTEXT_PAD

      # **Beside #296's filter on the same row, not under it**, and the
      # row is shared rather than doubled because the CONTEXT column ran
      # out of height when it was not.
      #
      # This was a row of its own first, and the goldens said no. At
      # 800x450 with a todo.txt note being edited, the column already
      # carries BACKLINKS, ATTACHMENTS, LINKS OUT and #178's six-row
      # TODO section above TASKS, and `#draw_tasks_section` refuses to
      # draw at all when its own height would not fit -- so one extra
      # row did not push a button off the bottom, it took the *counts*
      # with it, and three committed scenarios lost `task_counts`
      # entirely. A control that hides the fact it is a lens over is
      # worse than no control.
      #
      # Two 62px buttons and a 6px gap is 130 of the column's 158 inner
      # pixels, so they fit side by side with room to spare, and the
      # section's height is unchanged whenever the filter is there. The
      # row is a *lens row* now -- both buttons change what is drawn and
      # neither writes a byte of the note -- which is a better reading
      # of it than "the filter, and then another thing" anyway.
      private def matrix_view_x : Int32
        left = @context_pane_x + CONTEXT_PAD
        return left unless tasks_filter_visible?
        left + TASKS_FILTER_BTN_W + MATRIX_VIEW_BTN_GAP
      end

      private def place_matrix_view_button! : Nil
        pad = (ROW_HEIGHT - MATRIX_VIEW_BTN_H) // 2
        @matrix_view_button.place(matrix_view_x,
          context_tasks_top + ROW_HEIGHT * 2 + pad)
      end

      # The band the button occupies, for `#update_edit_body`'s
      # click-away arm -- pure geometry, deliberately not a second
      # dispatch, which is `#in_tasks_filter_controls?`'s shape.
      def in_matrix_view_controls?(px : Int32, py : Int32) : Bool
        return false unless matrix_view_visible?
        place_matrix_view_button!
        @matrix_view_button.hit?(px, py)
      end

      # A left-click on the view button: true when it landed, false for
      # anything else so the caller carries on routing. Dispatched
      # through `@actions` by name like every other button in this
      # column; the `raise` is `#handle_tasks_filter_click`'s, and it is
      # a build error waiting to be a silent no-op.
      def handle_matrix_view_click(px : Int32, py : Int32) : Bool
        return false unless in_matrix_view_controls?(px, py)
        action = @matrix_view_button.click(px, py)
        return false unless action
        unless act = @actions[action]?
          raise "burl: matrix view button #{action.inspect} has no matching action"
        end
        act.call
        true
      end

      # What the button says: what a press would do, not what is on
      # screen. `TaskList.filter_label` beside it makes the same call
      # and the two have to agree about that or the column reads as
      # two controls with two conventions.
      def matrix_view_label : String
        matrix_view? ? "List" : "Matrix"
      end

      private def draw_matrix_view_button : Nil
        place_matrix_view_button!
        b = @matrix_view_button.bounds
        return if b.y + b.h > content_h
        Raylib.draw_rectangle(b.x, b.y, b.w, b.h, REFLOW_BUTTON_BG)
        label = matrix_view_label
        label_w = measure_text(label, CONTEXT_SECTION_FONT_SIZE)
        draw_text(label, b.x + (b.w - label_w) // 2,
          b.y + (b.h - CONTEXT_SECTION_FONT_SIZE) // 2,
          CONTEXT_SECTION_FONT_SIZE, REFLOW_BUTTON_TEXT)
      end

      # --- the verb ------------------------------------------------------

      # Flip the selected note between the matrix and its format's own
      # rendering. The verb behind `MATRIX_VIEW_ACTION`.
      #
      # Gated on the button being there, which is `#build_actions`' "no
      # back door" rule rather than defensive padding: a named action
      # must not be able to do what the gesture behind it cannot, and a
      # scripted step reaches the same table a mouse does.
      def toggle_matrix_view! : Nil
        return unless matrix_view_visible?
        set_selected_view!(matrix_view? ? nil : MATRIX_VIEW)
      end

      # Write the selected note's view, or clear it with `nil`.
      #
      # Structurally `#set_selected_extension!` next door, including the
      # two things that method's comment says are not optional: the
      # no-op guard, so pressing the button that is already lit costs
      # nothing; and the re-snapshot afterwards, because `Note` is an
      # immutable struct and the tree holds a snapshot, so the row this
      # method was handed still says the old view and the next draw
      # would read it.
      #
      # **The body is never rewritten, in either direction.** There is
      # nothing to rewrite -- that is what makes this a view. A note
      # switched to the matrix and back is byte-identical, and a note
      # switched *to* the matrix has exactly the tasks it had before,
      # some of which are not drawn.
      #
      # No `@tail_autosaver.edited` for `updated_at`'s reason rather
      # than by omission: `Notes#set_view` writes a column that is
      # outside the content hash and outside `notes_set_updated_at`'s
      # column list, so this is not a structural edit to the note. It
      # *is* a write to the SQLite file, which is why the tail autosaver
      # is still told -- the `.burl` on disk now disagrees with SQLite
      # about this row exactly as it would after any other write.
      def set_selected_view!(view : String?) : Nil
        return unless row = @tree.selected_row
        id = row.item.id
        return if row.item.view == view

        @notes.set_view(id, view)
        @tree.replace_items(@notes.all)
        # `#sync_body_to_selection!` will not fix `@body_view` for us:
        # it returns early when the selected id has not changed, which
        # is exactly this case. The same hand-correction
        # `#set_selected_extension!` makes to `@body_extension`, and for
        # the same reason -- the pane reads the ivar, not the row.
        @body_view = view if id == @body_note_id
        @tail_autosaver.edited
      end

      # --- the layout ----------------------------------------------------

      # Which quadrant covers one cell of the grid, and which task -- if
      # any -- is drawn in it.
      #
      # One record per *grid row per side*, produced by the same walk
      # that builds the `StyledLine`s, so "which quadrant is under this
      # pixel" and "which quadrant did we draw here" are one answer.
      # `task` is the task's index in `Todotxt.parse` order -- the same
      # number `App.todo_toggle_action` bakes into a checkbox and
      # `#todo_row_at` resolves back to a buffer row -- and is `nil` for
      # a header row, a blank row, and the continuation rows of a task
      # that wrapped.
      record MatrixCell, quadrant : String, task : Int32?

      # A laid-out matrix: the lines to draw, and the grid behind them.
      #
      # The two travel together because they are one computation. A hit
      # test that re-derived "which quadrant is at row 7" from anything
      # other than the walk that drew row 7 would be a second
      # arithmetic, which is the mistake `#place_structured`'s own
      # comment exists to forbid one level down.
      #
      # `cells` is indexed `[row][side]`, side 0 left and 1 right, and
      # is `nil` where the grid has no quadrant at all (the blank row
      # between the two bands). `split_x` is the pane-relative x that
      # divides the two columns.
      record MatrixLayout,
        lines : Array(StyledLine),
        cells : Array(Array(MatrixCell?)),
        split_x : Int32

      # The matrix as `Array(StyledLine)` -- what
      # `#structured_body_lines` asks for.
      private def matrix_lines(source : String) : Array(StyledLine)
        matrix_layout(source).lines
      end

      # Lay the whole thing out.
      #
      # `BodyDisplay.strip` on the way in for `#todotxt_lines`' reason:
      # a `[[Text::id]]` in a task keeps its id in the buffer, because
      # `Task#line` has to index the real body, and the id is hidden at
      # the one point that is about drawing.
      #
      # #296's filter is applied here as well, after `each_with_index`
      # has handed out the number and never before -- that number is
      # what a checkbox's action name is built from and what
      # `#todo_row_at` walks the *buffer* to resolve, and the buffer
      # knows nothing about this filter and must not have to.
      private def matrix_layout(source : String) : MatrixLayout
        size = @settings.font_size
        hide = hide_completed_tasks?

        # One pass over the note, bucketing by quadrant. Tasks keep the
        # order the file gives them inside their quadrant, which is the
        # only ordering this view has and the only one it should have:
        # the file's order is the one thing every reader of the note
        # already agrees about, and sorting by priority here would be
        # this view holding an opinion the text does not.
        buckets = Hash(String, Array({Int32, Todotxt::TodoLine})).new do |h, k|
          h[k] = [] of {Int32, Todotxt::TodoLine}
        end
        Todotxt.parse(BodyDisplay.strip(source)).each_with_index do |todo, index|
          next if hide && todo.done
          next unless quadrant = Ike.of(todo)
          buckets[quadrant] << {index, todo}
        end

        col_w = ({@body_pane_width - MATRIX_GUTTER_PX, MATRIX_MIN_COL_PX * 2}.max) // 2
        col_x = [0, col_w + MATRIX_GUTTER_PX]
        split_x = col_x[1] - MATRIX_GUTTER_PX // 2
        full_w = col_x[1] + col_w

        # The rule between the columns, one row tall, emitted on every
        # row of a band so the pieces tile into a continuous line
        # without anything having to know how many rows a band has.
        # `#append_table` does the identical thing with its column
        # rules, and for the identical reason: ASCII has no vertical
        # line that is not a `|` glyph with its own leading and gaps.
        column_rule = StyledSpan.new("", MATRIX_COLUMN, size,
          x: split_x, box: SpanBox.new(dy: 0, w: 1, h: ROW_HEIGHT))

        lines = [] of StyledLine
        cells = [] of Array(MatrixCell?)

        App.matrix_bands.each_with_index do |band, band_index|
          # A rule across the whole grid between the two bands, on its
          # own row. Above the second band's headers rather than under
          # the first band's last task, because a band's task rows are
          # as many as its longest column and a rule hung off the end of
          # them would sit at a different height on either side.
          if band_index > 0
            lines << StyledLine.new([
              StyledSpan.new("", MATRIX_RULE, size,
                x: 0, box: SpanBox.new(dy: ROW_HEIGHT // 2, w: full_w, h: 1)),
            ], 0)
            cells << [nil, nil] of MatrixCell?
          end

          # The header row: each quadrant's name and how many tasks are
          # in it, with a rule under both. The count is drawn beside the
          # label rather than left to be counted off the rows, because a
          # quadrant taller than the pane is scrolled and the number is
          # then the only honest thing on screen.
          header = [] of StyledSpan
          header << column_rule
          band.each_with_index do |quadrant, side|
            header << StyledSpan.new(
              matrix_header_text(quadrant, buckets[quadrant]?.try(&.size) || 0, size, col_w),
              Palette.heading, size, x: col_x[side])
            header << StyledSpan.new("", MATRIX_RULE, size,
              x: col_x[side], box: SpanBox.new(dy: ROW_HEIGHT - 2, w: col_w, h: 1))
          end
          lines << StyledLine.new(header, 0)
          cells << band.map { |quadrant| MatrixCell.new(quadrant, nil).as(MatrixCell?) }

          # Each column's rows, built independently and then zipped:
          # a task that wraps takes as many grid rows as it needs, and
          # the two columns are under no obligation to agree about how
          # many that is.
          columns = band.map { |quadrant| matrix_column_rows(buckets[quadrant]?, size, col_w) }
          height = {columns.max_of(&.size), 1}.max
          height.times do |row|
            spans = [] of StyledSpan
            spans << column_rule
            row_cells = [] of MatrixCell?
            band.each_with_index do |quadrant, side|
              entry = columns[side][row]?
              row_cells << MatrixCell.new(quadrant, entry ? entry[0] : nil)
              next unless entry
              # **Only the first span of a cell row carries an `x`**,
              # and the rest flow from it. `#place_structured` moves the
              # pen to a pinned `x` before drawing, so pinning every
              # span would stack a whole task's runs on top of each
              # other at the column's left edge -- which is a thing that
              # draws, looks like a font bug, and is not one.
              entry[1].each_with_index do |span, i|
                spans << (i.zero? ? span.copy_with(x: span.x || col_x[side]) : span)
              end
            end
            lines << StyledLine.new(spans, 0)
            cells << row_cells
          end
        end

        MatrixLayout.new(lines, cells, split_x)
      end

      # A quadrant's header: its name, and how many tasks are in it when
      # the count fits beside the name.
      #
      # **The name is what must survive**, which is why this is two
      # attempts rather than one `Footer.truncate` of `"DO (1)"`. The
      # body pane at 800x450 gives each column about a hundred pixels,
      # and one truncation of the whole string produces `SCHEDULE (..`
      # -- a header that has thrown away the number it was truncated
      # *for* and kept the bracket. Dropping the count whole and then
      # truncating only the name degrades in the order a reader would
      # choose: `SCHEDULE` first, `SCHEDU..` only if even that will not
      # fit.
      #
      # The count is drawn at all because a quadrant taller than the
      # pane is scrolled, and the number is then the only thing on
      # screen that says how much is below the fold.
      private def matrix_header_text(quadrant : String, count : Int32,
                                     size : Int32, width : Int32) : String
        name = Ike.label(quadrant)
        # `DO 1` rather than `DO (1)`, and the brackets were tried
        # first. They cost about twenty pixels, which at 800x450 is the
        # difference between every header carrying its count and only
        # the two short ones carrying it -- so the frame read `DO (1)`
        # beside a bare `SCHEDULE`, which looks like a bug in the count
        # rather than like a column that ran out of room. Two characters
        # bought consistency across all four.
        with_count = "#{name} #{count}"
        return with_count if measure_text(with_count, size) <= width
        Footer.truncate(name, width) { |s| measure_text(s, size) }
      end

      # One quadrant's rows: `{task index or nil, spans}` per grid row,
      # a task's continuation rows carrying `nil` because they are the
      # same task and a drag must pick it up once.
      #
      # An empty quadrant gets one row saying so, which is why the
      # return type is never empty and why `#matrix_layout`'s `height`
      # has a floor of 1 anyway -- both columns of a band can be empty.
      private def matrix_column_rows(entries : Array({Int32, Todotxt::TodoLine})?,
                                     size : Int32,
                                     width : Int32) : Array({Int32?, Array(StyledSpan)})
        rows = [] of {Int32?, Array(StyledSpan)}
        if entries.nil? || entries.empty?
          rows << {nil.as(Int32?), [StyledSpan.new(MATRIX_EMPTY_LABEL, Palette.muted, size)]}
          return rows
        end
        entries.each do |(index, todo)|
          # The same spans the list view draws, from the same method,
          # including the clickable box. Read-only would have been the
          # easier choice and the wrong one: `#toggle_todo!` resolves
          # the index by walking the *buffer*, which this view has not
          # touched, so ticking a task off in the matrix is the same
          # write it is anywhere else and needs no code of its own. The
          # aggregate panel passes no index and is read-only for its own
          # reasons; this view is not that.
          wrapped = wrap_rows(todo_spans(todo, size, index), width)
          wrapped = [[] of StyledSpan] if wrapped.empty?
          wrapped.each_with_index do |spans, i|
            rows << {i.zero? ? index : nil, matrix_clamp(spans, size, width)}
          end
        end
        rows
      end

      # A wrapped row, with any single token too wide for its column cut
      # to fit it.
      #
      # **This is the one place the matrix departs from what every other
      # view here does with an over-long word, and it has to.** The
      # wrapper's rule is that a token wider than the wrap width goes on
      # a row of its own and is left to overflow -- right for prose,
      # where the pane's edge is the only thing to the right of it, and
      # right for a table, whose overflow meets `#draw`'s scissor. Here
      # there is a *second column* to the right, and an unwrappable
      # `due:2026-09-04` in a hundred-pixel column does not run off the
      # pane, it runs through the rule and prints on top of somebody
      # else's task. Two tasks overlapping is not a legibility
      # complaint; it is two lines of text that cannot be read at all.
      #
      # So a token that will not fit is truncated with the same `..`
      # marker the footer, the CONTEXT rows and this view's own headers
      # use. Only a row that is a single over-wide span can be in this
      # state -- `#wrap_rows` never puts a second span on a row that is
      # already full -- which is why this cuts spans rather than
      # measuring rows.
      private def matrix_clamp(spans : Array(StyledSpan), size : Int32,
                               width : Int32) : Array(StyledSpan)
        spans.map do |span|
          next span if span.box
          next span if measure_text(span.text, span.size, span.bold) <= width
          span.copy_with(text: Footer.truncate(span.text, width) { |s|
            measure_text(s, span.size, span.bold)
          })
        end
      end

      # Which quadrant is under this point, or `nil` for a point outside
      # the grid -- the blank row between the bands, a row past the end
      # of the matrix, or anywhere that is not the body pane.
      #
      # Reads the placement `#matrix_layout` recorded rather than
      # dividing the pane into four rectangles, because the bands are
      # sized by their content: a matrix with nine things to do and one
      # to drop is not two equal halves, and a hit test that assumed it
      # was would drop tasks into the quadrant next door.
      def matrix_quadrant_at(px : Int32, py : Int32) : String?
        matrix_cell_at(px, py).try(&.quadrant)
      end

      # Which task is under this point -- its index in `Todotxt.parse`
      # order -- or `nil` for a cell with no task in it.
      def matrix_task_at(px : Int32, py : Int32) : Int32?
        matrix_cell_at(px, py).try(&.task)
      end

      private def matrix_cell_at(px : Int32, py : Int32) : MatrixCell?
        return nil unless matrix_view?
        return nil unless in_body_pane?(px, py)
        return nil if py < body_text_top
        layout = matrix_layout(body_text)
        row = @body_scroll.offset + (py - body_text_top) // ROW_HEIGHT
        return nil unless line = layout.cells[row]?
        side = px - @body_pane_x < layout.split_x ? 0 : 1
        line[side]?
      end

      # The on-screen band a quadrant occupies right now, or `nil` when
      # none of it is scrolled into view.
      #
      # Read off the same `cells` the drawing walk produced, for
      # `#matrix_cell_at`'s reason: the bands are sized by their content,
      # so a rectangle derived from "the pane, quartered" would be the
      # right shape and the wrong pixels the moment one quadrant held
      # more than another.
      def matrix_quadrant_bounds(quadrant : String) : Tuple(Int32, Int32, Int32, Int32)?
        layout = matrix_layout(body_text)
        offset = @body_scroll.offset
        top = nil.as(Int32?)
        bottom = 0
        side = 0
        layout.cells.each_with_index do |line, row|
          next if row < offset || row >= offset + body_visible_rows
          hit = line.index { |cell| cell.try(&.quadrant) == quadrant }
          next unless hit
          side = hit
          y = (row - offset) * ROW_HEIGHT + body_text_top
          top ||= y
          bottom = y + ROW_HEIGHT
        end
        return nil unless y0 = top
        x = @body_pane_x + (side.zero? ? 0 : layout.split_x)
        w = side.zero? ? layout.split_x : @body_pane_width - layout.split_x
        {x, y0, w, bottom - y0}
      end

      # --- the drag (ticket #325) ------------------------------------------
      #
      # Quadrant to quadrant, and *only* quadrant to quadrant. Every
      # draggable thing is already in a quadrant, because unassigned
      # tasks are not drawn, and every drop target is a quadrant --
      # which is the simplification the withdrawn unsorted tray bought
      # and the reason there is no outside-the-grid case anywhere below.
      # A release over the band between the two rows, or past the last
      # row, is not a drop into anything; it is a drop into nothing, and
      # nothing is what happens.
      #
      # ## The state machine is `#handle_tree_mouse`'s, deliberately
      #
      # Press records what is under the pointer and does nothing else;
      # the drag becomes real only past `DRAG_THRESHOLD_PX`; a release
      # that never crossed it replays the press as an ordinary click.
      # That last clause is why this must intercept the press rather
      # than the release: in `Mode::Tree` a left press in the body pane
      # already means "enter the editor here", so without it the first
      # pixel of every drag would have opened the editor and there would
      # be no matrix left to drag in.
      #
      # The cost is stated rather than hidden: **in the matrix, a click
      # into the body takes effect on release rather than on press.**
      # That is exactly the trade the tree pane has always made for the
      # same reason, and it is invisible unless you are looking for it.
      # A press over no task -- a header, a blank row, the gap between
      # the bands -- is not consumed at all, so clicking there still
      # opens the editor on press as it does everywhere else.
      #
      # ## What a golden can and cannot see here
      #
      # `matrix-drag:` and `matrix-drag-hover:` (app_script.cr) reach
      # the same commit and the same in-progress state a mouse does, so
      # a scenario can photograph both. What they cannot see is raylib's
      # own polling -- `BURL_UI_SCRIPT` never touches it -- so this
      # landed with an xdotool pass against the real binary as well,
      # which is the only thing that can find a press the frame loop
      # drops. HANDOFF says so and it is true here too.
      MATRIX_DRAG_OUTLINE = Raylib::DARKBLUE
      # How thick the outline round the drop target is. Four filled
      # rectangles, never `draw_rectangle_lines`: HANDOFF records that
      # primitive rasterising ~122 pixels differently between hardware
      # GL and llvmpipe, and the goldens are pinned to llvmpipe.
      MATRIX_DRAG_OUTLINE_W = 2

      # What was under the pointer when the button went down, and where.
      # `@matrix_press_task` is a task index in `Todotxt.parse` order --
      # the same number a checkbox's action name carries -- and is nil
      # for a press that landed on no task.
      @matrix_press_task = nil.as(Int32?)
      @matrix_press_x = 0
      @matrix_press_y = 0
      # Set the moment the press became a drag, and the quadrant the
      # pointer is currently over. Both nil the rest of the time, which
      # is what `#matrix_dragging?` asks.
      @matrix_drag_task = nil.as(Int32?)
      @matrix_drag_target = nil.as(String?)

      def matrix_dragging? : Bool
        !@matrix_drag_task.nil?
      end

      # Abandon a drag in progress. Clears the *press* as well, so the
      # still-held button cannot start a second drag out of the same
      # gesture -- `#cancel_drag`'s reasoning next door, and the same
      # `escape` entry calls both.
      def cancel_matrix_drag : Nil
        @matrix_press_task = nil
        @matrix_drag_task = nil
        @matrix_drag_target = nil
      end

      # One frame of the matrix's own mouse handling. True when it
      # consumed the frame, so `#update` can carry on routing when it
      # did not.
      def handle_matrix_mouse(mx : Int32, my : Int32) : Bool
        return false unless matrix_view?
        return false if editing_body?

        if Raylib::MouseButton::Left.pressed? && in_body_pane?(mx, my)
          task = matrix_task_at(mx, my)
          return false unless task
          @matrix_press_task = task
          @matrix_press_x = mx
          @matrix_press_y = my
          return true
        end

        if Raylib::MouseButton::Left.down? && (pressed = @matrix_press_task)
          if @matrix_drag_task.nil? &&
             ((mx - @matrix_press_x).abs > DRAG_THRESHOLD_PX ||
             (my - @matrix_press_y).abs > DRAG_THRESHOLD_PX)
            @matrix_drag_task = pressed
          end
          @matrix_drag_target = matrix_quadrant_at(mx, my) if @matrix_drag_task
          return true
        end

        if Raylib::MouseButton::Left.released? && @matrix_press_task
          if (task = @matrix_drag_task) && (target = @matrix_drag_target)
            assign_matrix_task!(task, target)
          elsif @matrix_drag_task.nil?
            # Never crossed the threshold, so it was a click after all
            # -- replayed at the pixel it went *down* on, which is what
            # makes a zero-distance drag and an ordinary click the same
            # gesture. `#handle_click` from here reaches the checkbox
            # hit test and the click-into-the-editor arm exactly as a
            # press would have.
            handle_click(@matrix_press_x, @matrix_press_y)
          end
          cancel_matrix_drag
          return true
        end

        false
      end

      # Move one task into a quadrant, addressed by its index in
      # `Todotxt.parse` order.
      #
      # `#rewrite_todo_line!` is next door and is the *caret's* line;
      # this is a different question with the same answer underneath, so
      # it borrows `#toggle_todo!`'s recipe instead -- `#todo_row_at` to
      # find the buffer row, `#replace_body_row!` to write it,
      # `#sync_rich_spans!` because a note switched here from `richtext`
      # still carries offsets that a longer line moves, and
      # `#flush_body!` because this edit happens in `Mode::Tree`, where
      # `#sync_body_to_selection!` deliberately does not flush a body the
      # caret was never in. Leaving that last one out is how the write
      # would survive right up until the selection moved and then vanish.
      #
      # A no-op when the task is already there, which is not an
      # optimisation: `Ike.assign` gives back an identical line, and
      # writing it anyway would re-mint the block's `stable_id`, bump
      # `updated_at`, and put an entry on the undo stack for a drag that
      # ended where it started.
      private def assign_matrix_task!(index : Int32, quadrant : String) : Nil
        return unless @body_format == Burl::Tasks::FORMAT
        return if editing_body?
        return unless @body_note_id
        return unless row = todo_row_at(index)
        source = @body_editor.line(row)
        return if source.blank?
        moved = Burl::Ike.assign(Todotxt.parse_line(source), quadrant).to_line
        return if moved == source

        before = body_text
        replace_body_row!(row, source, moved)
        sync_rich_spans!(before, body_text)
        @body_autosaver.edited
        flush_body!
      end

      # The outline round the quadrant a release would drop into, drawn
      # over the grid after it (`#draw_body_pane`).
      #
      # Over rather than under, and an outline rather than a wash, for
      # one reason: the thing being dropped into is *text*, and a filled
      # highlight behind it would either be invisible or would have to
      # be drawn before the glyphs -- which would put the drag's state
      # into `#matrix_layout` and therefore into the structural memo's
      # key, for a rectangle that changes no geometry at all.
      def draw_matrix_drag : Nil
        return unless matrix_dragging?
        return unless target = @matrix_drag_target
        return unless bounds = matrix_quadrant_bounds(target)
        x, y, w, h = bounds
        t = MATRIX_DRAG_OUTLINE_W
        Raylib.draw_rectangle(x, y, w, t, MATRIX_DRAG_OUTLINE)
        Raylib.draw_rectangle(x, y + h - t, w, t, MATRIX_DRAG_OUTLINE)
        Raylib.draw_rectangle(x, y, t, h, MATRIX_DRAG_OUTLINE)
        Raylib.draw_rectangle(x + w - t, y, t, h, MATRIX_DRAG_OUTLINE)
      end

      # The quadrant the pointer is over while a drag is in progress, or
      # `""` -- the manifest's one line of ground truth about the drag
      # (`matrix_drag` in `.rules`).
      #
      # A gesture nothing can photograph mid-flight is a gesture no rule
      # can assert about, which is what `drag-hover:` exists for one
      # pane over. This is the model side of the same answer: the
      # outline says a drop target was drawn, this says which one the
      # app thinks it is.
      def matrix_drag_summary : String
        return "" unless matrix_dragging?
        @matrix_drag_target || ""
      end
    end
  end
end
