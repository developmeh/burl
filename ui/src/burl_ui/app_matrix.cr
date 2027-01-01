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
    @[Part("window")]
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
      # A column narrower than this is not worth drawing a task in.
      #
      # **It stopped being a clamp in #332 and became a refusal**, and
      # the change is forced rather than chosen. It used to floor
      # `col_w`, so a pane below `MATRIX_MIN_COL_PX * 2 +
      # MATRIX_GUTTER_PX` kept two readable columns and let the right
      # one overflow the pane's edge -- which also moved the vertical
      # rule off the pane's midpoint, because the rule was derived from
      # the columns. #332 reverses that derivation: the rule *is* the
      # midpoint and the columns follow it. You can have the minimum or
      # you can have the cross; you cannot have both, and the cross is
      # what the ticket is.
      #
      # So the other side of the trade is stated rather than clamped.
      # Half of a 60px pane is a 23px column, in which `#matrix_clamp`
      # truncates every task, every count and every header to `..` --
      # four boxes of dots, which is precisely the "rendering that gave
      # up" `MATRIX_EMPTY_LABEL` exists to avoid, and it would arrive
      # silently while somebody was still dragging the divider.
      # `#matrix_narrow_layout` draws a sentence instead.
      # `#draw_tasks_section` refusing to draw at all when its own
      # height will not fit is the same call one column over.
      MATRIX_MIN_COL_PX = 48

      # What the pane says when it cannot hold the grid. Words rather
      # than a blank pane: the remedy is the divider a few pixels to the
      # left, and a pane that simply went empty would read as the view
      # having broken.
      #
      # **Two words, because the widest pane that can ever show this is
      # 109 pixels** -- one less than `MATRIX_MIN_COL_PX * 2 +
      # MATRIX_GUTTER_PX`, by the refusal's own arithmetic. A sentence
      # here would be truncated to `Pane too n..` in every frame that
      # could contain it, which is a message that has thrown away the
      # half that said what to do.
      #
      # **A pane too narrow for these two words gets a shorter message,
      # never a cut one (#466).** The body is never narrower than 90px
      # (`Layout.tree_pane_width`), but at a large font `Too narrow` is
      # wider than that, and `Footer.truncate` would draw `Too n..`,
      # throwing the same half away. `matrix-too-narrow` reaches it at
      # 90px two font sizes up. `MATRIX_NARROW_LABELS` below is the
      # shorter message.
      MATRIX_NARROW_LABEL = "Too narrow"

      # The same refusal for panes that will not hold those two words,
      # longest rung first (#466).
      #
      # `Footer.first_fitting` draws the first rung that fits **whole**,
      # so every reachable width shows a message somebody wrote rather
      # than a prefix of one.
      #
      # **`Widen`, and the first three guesses at this rung were all too
      # wide to draw.** `Narrow` was the obvious middle rung and does not
      # fit: measured at a 50px pane at the default font, six
      # letterforms are wider than `Too n..`, whose space and two periods
      # are nearly free. `narrow` does not fit either. That is worth
      # recording because the arithmetic that suggests otherwise --
      # counting characters -- is the flat px-per-character guess
      # `Footer.truncate`'s own comment says this codebase has already
      # had to find by hand once, and it was made again here.
      #
      # So this rung says the **remedy** where the top rung says the
      # symptom, which is the trade the width forces and is also the
      # better half to keep: this view refuses on one axis only (half the
      # pane will not hold a column), so "widen" is unambiguous and is
      # exactly the "half that said what to do" the paragraph above
      # mourns. `CALENDAR_SMALL_LABELS` keeps an adjective instead for
      # the reason stated there -- it refuses in *both* axes, so it does
      # not know which edge to name and must not guess.
      #
      # `!` last, and deliberately **not** `..`: the mark of a cut
      # string is the one mark that would restore the ambiguity this
      # ladder exists to remove. It claims only that a message is here
      # and the pane will not hold it, which at a pane this narrow is
      # the whole of what is true. It has unit coverage and no golden --
      # no scenario reaches a body pane under `Widen`'s width, and one
      # dragged that far would be photographing a sliver.
      MATRIX_NARROW_LABELS = {MATRIX_NARROW_LABEL, "Widen", "!"}

      # The rules. Both are filled rectangles, never `draw_line` or
      # `draw_rectangle_lines`: HANDOFF.md records those primitives
      # rasterising ~122 pixels differently between hardware GL and
      # llvmpipe, which would make a golden of this view meaningful only
      # on the renderer it happened to be recorded with.
      #
      # Sharing `md_table_rule_color`/`md_table_column_color`'s roles rather than
      # minting a third pair, on `#draw_tasks_filter_button`'s call
      # about `reflow_button_bg_color`: this is the same kind of thing a table
      # rule is -- chrome separating cells of a grid -- and its own grey
      # would claim it was a different kind of thing.
      private def matrix_rule_color : Raylib::Color
        md_table_rule_color
      end

      private def matrix_column_color : Raylib::Color
        md_table_column_color
      end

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
        # A shown reference has its own lens (#495): the aggregate is a
        # todo.txt document by construction, so only the value is asked.
        if ref = @shown
          return ref.lens == MATRIX_VIEW
        end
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
      #
      # **Widened from a two-state read to a three-state one (#403,
      # #441).** Once `CALENDAR_VIEW` existed, `matrix_view? ? "List" :
      # "Matrix"` started lying while the calendar was up: it read
      # "Matrix" as if that were the only other state, and pressing it
      # from the calendar landed in the matrix with no way back to the
      # list from this button at all. The fix is not a third label --
      # `MATRIX_VIEW_BTN_W` is sized for "List"/"Matrix" and a
      # calendar-specific word would need its own width and its own
      # goldens for a button whose job is the fast list<->matrix flip,
      # not a status readout. Instead the two-way split moves to where
      # it is actually true: "Matrix" only from the plain list, "List"
      # from *either* other view. Both are exactly what a press does
      # from wherever the note happens to be, so the sentence at the
      # top of this comment goes back to being satisfied in all three
      # states rather than two of them.
      def matrix_view_label : String
        @body_view.nil? ? "Matrix" : "List"
      end

      private def draw_matrix_view_button : Nil
        place_matrix_view_button!
        b = @matrix_view_button.bounds
        # Wholly inside, not merely overlapping -- the rule every
        # hit-testable control in the CONTEXT column keeps since #327.
        # See `App#context_band_inside?`.
        return unless context_band_inside?(b.y, b.h)
        Raylib.draw_rectangle(b.x, b.y, b.w, b.h, reflow_button_bg_color)
        label = matrix_view_label
        label_w = measure_text(label, CONTEXT_SECTION_FONT_SIZE)
        draw_text(label, b.x + (b.w - label_w) // 2,
          b.y + (b.h - CONTEXT_SECTION_FONT_SIZE) // 2,
          CONTEXT_SECTION_FONT_SIZE, reflow_button_text_color)
      end

      # --- the verb ------------------------------------------------------

      # Flip the selected note between the matrix and its format's own
      # rendering. The verb behind `MATRIX_VIEW_ACTION`.
      #
      # Gated on the button being there, which is `#build_actions`' "no
      # back door" rule rather than defensive padding: a named action
      # must not be able to do what the gesture behind it cannot, and a
      # scripted step reaches the same table a mouse does.
      #
      # **From the plain list this goes to the matrix; from *anywhere
      # else* (matrix or calendar) this goes back to the list** (#403,
      # #441) -- the same widening `#matrix_view_label` describes,
      # applied to the verb rather than the word painted on it. Reaching
      # the calendar specifically, or reaching the matrix specifically
      # from the calendar, is `#open_view_menu_at`'s job now: this
      # button stays the fast two-endpoint flip #374 built it as, with
      # "back to the list" reachable from either of the other two
      # instead of from just one of them.
      def toggle_matrix_view! : Nil
        return unless matrix_view_visible?
        set_selected_view!(@body_view.nil? ? MATRIX_VIEW : nil)
      end

      # --- the view menu (#403, #441) -------------------------------------
      #
      # `#toggle_matrix_view!` above is the fast, silent flip between the
      # two views a person reaches for all day. This is the other half
      # of the row: a small, permanent, always-visible control that
      # names every view there is, including the one nothing else on
      # screen currently mentions.
      #
      # ## Why a button beside the toggle, not a wider row and not a
      # replacement for it
      #
      # #403's own comment ruled out a third 62px button on the row's
      # 158px budget, and #374's own comment ruled out a `View:` row of
      # its own on the TASKS section's height budget -- both true, and
      # both about a control the *same size* as what was already there.
      # Neither considered a smaller one: `filter (62) + gap (6) +
      # toggle (62)` is 130 of 158, which leaves 28 -- enough for one
      # more `gap (6) + button (20)` at 156, with 2px to spare, and this
      # codebase already has 18-20px single-glyph buttons
      # (`REFLOW_STEP_W`, `RICH_TOOLBAR_BTN_W`) so a button that size is
      # not a new idea here, only a new place for one.
      #
      # A replacement was the other candidate this session considered
      # and rejected: making the toggle itself open this menu, rather
      # than flipping directly. #374's comment is why -- "a fast toggle
      # for the pair somebody flips between all day" was a deliberate
      # design goal, not an oversight the calendar exposed, and turning
      # every list<->matrix flip into a two-click menu trip would fix
      # discoverability by taxing the gesture #374 was built to keep
      # cheap.
      #
      # ## What actually fixes #441
      #
      # `App::CONTEXT_MENU_VIEWS`, `#context_menu_view_label` and
      # `App.view_action` -- unchanged, reused verbatim from the
      # right-click menu (`app_context_menu.cr`) rather than reimplemented,
      # so the two menus cannot drift into naming the views differently.
      # What changes is *where* they are reachable from: a control that
      # is on screen every time a todotxt note is selected, rather than
      # a gesture (`right-click -> View:`) nobody who has not already
      # read the source has a reason to try.
      VIEW_MENU_ACTION = "open-view-menu"

      VIEW_MENU_BTN_W     = 20
      VIEW_MENU_BTN_H     = MATRIX_VIEW_BTN_H
      VIEW_MENU_BTN_GAP   = CONTEXT_PAD
      VIEW_MENU_BTN_LABEL = "v"

      @view_menu_button = RaylibWidgets::Button.new(
        VIEW_MENU_BTN_LABEL, VIEW_MENU_ACTION,
        width: VIEW_MENU_BTN_W, height: VIEW_MENU_BTN_H)

      # The menu itself. Same row height and width as the tree's own
      # context menu (`CONTEXT_MENU_ROW_H`/`CONTEXT_MENU_WIDTH`) rather
      # than a new pair of constants, because it draws the identical
      # `[x] `/`[ ] ` label family and a reader should not have to learn
      # that the two happen to differ by a pixel.
      @view_menu : RaylibWidgets::PopupMenu = RaylibWidgets::PopupMenu.new(
        row_height: CONTEXT_MENU_ROW_H, width: CONTEXT_MENU_WIDTH)

      private def view_menu_button_x : Int32
        matrix_view_x + MATRIX_VIEW_BTN_W + VIEW_MENU_BTN_GAP
      end

      private def place_view_menu_button! : Nil
        pad = (ROW_HEIGHT - VIEW_MENU_BTN_H) // 2
        @view_menu_button.place(view_menu_button_x,
          context_tasks_top + ROW_HEIGHT * 2 + pad)
      end

      # `#in_matrix_view_controls?`'s shape, one button over: pure
      # geometry for `#update_edit_body`'s click-away arm.
      def in_view_menu_button_controls?(px : Int32, py : Int32) : Bool
        return false unless matrix_view_visible?
        place_view_menu_button!
        @view_menu_button.hit?(px, py)
      end

      # `#handle_matrix_view_click`'s shape, one button over.
      def handle_view_menu_button_click(px : Int32, py : Int32) : Bool
        return false unless in_view_menu_button_controls?(px, py)
        action = @view_menu_button.click(px, py)
        return false unless action
        unless act = @actions[action]?
          raise "burl: view menu button #{action.inspect} has no matching action"
        end
        act.call
        true
      end

      private def draw_view_menu_button : Nil
        place_view_menu_button!
        b = @view_menu_button.bounds
        return unless context_band_inside?(b.y, b.h)
        Raylib.draw_rectangle(b.x, b.y, b.w, b.h, reflow_button_bg_color)
        label_w = measure_text(VIEW_MENU_BTN_LABEL, CONTEXT_SECTION_FONT_SIZE)
        draw_text(VIEW_MENU_BTN_LABEL, b.x + (b.w - label_w) // 2,
          b.y + (b.h - CONTEXT_SECTION_FONT_SIZE) // 2,
          CONTEXT_SECTION_FONT_SIZE, reflow_button_text_color)
      end

      # Opens beside the button that triggered it, listing every view
      # `CONTEXT_MENU_VIEWS` knows about with the same `[x]`/`[ ]`
      # markers the right-click menu draws -- built fresh at each open,
      # not held, for `#context_menu_entries`' own reason: the markers
      # are a read of the selected note.
      def open_view_menu_at : Nil
        return unless matrix_view_visible?
        place_view_menu_button!
        b = @view_menu_button.bounds
        entries = CONTEXT_MENU_VIEWS.map do |view|
          RaylibWidgets::PopupMenu::Entry.new(
            context_menu_view_label(view), App.view_action(view))
        end
        # Right-aligned to the button rather than left-aligned to it:
        # the button sits near the CONTEXT column's right edge already
        # (it is the last of three controls on a 158px row), and a menu
        # opening to the right of it would run past `@window_w` on
        # every window this row is ever drawn at. Clamped into the
        # CONTEXT pane and above the footer, the same two bounds
        # `#open_context_menu_at` and `#open_spell_menu_at` clamp into
        # for the identical reason: the render harness fails any frame
        # with ink outside its declared region.
        x = (b.x + b.w - CONTEXT_MENU_WIDTH).clamp(@context_pane_x, @window_w - CONTEXT_MENU_WIDTH)
        y = (b.y + b.h).clamp(0, {content_h - entries.size * CONTEXT_MENU_ROW_H, 0}.max)
        @view_menu.open_at(x, y, entries)
        @mode = Mode::ViewMenu
      end

      # One frame of the open menu -- escape, then this frame's press --
      # `#update_context_menu`'s and `#update_spell_menu`'s shape,
      # deliberately.
      def update_view_menu : Nil
        escaped = dispatch_keys(Keys::Chain::ViewMenuCommit) do |row|
          close_view_menu
          traced!(row)
          true
        end
        return if escaped
        return if update_popup_keys

        return unless Raylib::MouseButton::Left.pressed?
        view_menu_press!(Raylib.get_mouse_x, Raylib.get_mouse_y)
      end

      # A press at (mx, my) while the menu is open: the real press, from
      # `#update_view_menu`, and a scripted `click:x:y` (`#scripted_click`),
      # so both take one path (MENUROUTE).
      private def view_menu_press!(mx : Int32, my : Int32) : Nil
        action = @view_menu.click(mx, my)
        close_view_menu
        return unless action
        pick_view_menu_row!(action)
      end

      # A row picked by a click or by Return. The menu closes before the
      # row acts; closing an already closed menu does nothing.
      private def pick_view_menu_row!(action : String) : Nil
        close_view_menu
        unless act = @actions[action]?
          raise "burl: view menu entry #{action.inspect} has no matching action"
        end
        act.call
      end

      # Back to the tree, not to the editor: unlike `SpellMenu` (opened
      # from inside `EditBody` with the caret untouched), this button's
      # own row already leaves `EditBody` before its click is routed --
      # `PressRoute`'s `LeaveAndClick`, the same handling
      # `#in_matrix_view_controls?` gets one button over -- so by the
      # time this menu is open there is no editor to go back to.
      def close_view_menu : Nil
        @view_menu.close
        @mode = Mode::Tree
      end

      def draw_view_menu : Nil
        draw_popup_menu(@view_menu)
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

        # Plan 285 (lane-busywrites): refused under a held lock, it says so.
        return unless refusing("change the view") { @notes.set_view(id, view) }
        @tree.replace_items(@notes.all)
        # `#sync_body_to_selection!` will not fix `@body_view` for us:
        # it returns early when the selected id has not changed, which
        # is exactly this case. The same hand-correction
        # `#set_selected_extension!` makes to `@body_extension`, and for
        # the same reason -- the pane reads the ivar, not the row.
        # Plan 285 N1: where the caret was, for the view it comes back in
        # (app_caret_relayout.cr).
        note_caret_before_view_switch! if id == @body_note_id
        @body_view = view if id == @body_note_id
        # After `@body_view` moves, because it is what `#matrix_view?`
        # reads: entering the matrix from a body somebody had scrolled
        # would otherwise leave `@body_scroll` holding an offset that
        # `#place_structured` applies to a grid whose rows *are* the
        # viewport -- a matrix drawn with its top rows cut off, and hit
        # tested as though they were not. See `#matrix_cell_at`.
        pin_body_scroll_for_matrix!
        # And #374's calendar, which hands `#place_structured` a
        # viewport for the same reason and would be cut off at the top
        # in exactly the same way. Two calls rather than one that asks
        # "is this any viewport-producing view", because each of them
        # is gated on its own `#..._view?` and a shared test would be a
        # third place the list of views has to be kept.
        pin_body_scroll_for_calendar!
        keep_caret_after_view_switch! if id == @body_note_id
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
      # is `nil` where the grid has no quadrant at all (the row carrying
      # the horizontal arm of the cross). `split_x` is the pane-relative
      # x that divides the two columns.
      #
      # **`lines` is the viewport, not the document (#332).** Every
      # other producer here hands `#place_structured` a full document
      # and lets it virtualise; this one hands it exactly the rows the
      # pane can show, because the four cells scroll independently and
      # there is no single document order that could express that. Each
      # cell's own offset is applied *here*, when the row is chosen --
      # which is what makes `#matrix_cell_at` correct for free rather
      # than by remembering to subtract the same number twice. See
      # `#matrix_layout`.
      record MatrixLayout,
        lines : Array(StyledLine),
        cells : Array(Array(MatrixCell?)),
        split_x : Int32,
        quadrants : Array(MatrixQuadrant)

      # One quadrant's fixed cell (#332): where it is, how many grid
      # rows it has, how many it wants, and which slice of them it is
      # showing.
      #
      # `header_row` is the grid row carrying the quadrant's name and
      # count, and the cell's content is the `rows` grid rows directly
      # under it -- so `header_row + 1 .. header_row + rows` is the band
      # the wheel answers in and `header_row .. header_row + rows` is
      # the rectangle a drop target is outlined at. Two readings of one
      # record rather than two rectangles, for `MatrixLayout`'s reason:
      # the wheel deliberately does *nothing* over a header (#332's
      # decided answer) and a drop deliberately lands in the quadrant
      # whose header you released over, and those two facts must not be
      # able to disagree about where the header is.
      #
      # `total` is how many rows the quadrant's tasks actually occupy,
      # which is `Scrollbar#total` and is also what makes the header's
      # count load-bearing: `total > rows` is exactly the state in which
      # the number beside the name is the only thing on screen saying
      # there is more.
      record MatrixQuadrant,
        quadrant : String,
        x : Int32,
        w : Int32,
        header_row : Int32,
        rows : Int32,
        total : Int32,
        offset : Int32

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
      #
      # ## What #332 changed, and why it had to be this and not less
      #
      # The grid used to be **content-sized in both axes**: `col_w` was
      # floored at `MATRIX_MIN_COL_PX * 2` and a band was as tall as its
      # taller column, because the two columns were built independently
      # and then *zipped* into shared rows. Two tasks in DO and twenty
      # in DELEGATE put the horizontal rule near the ceiling, which is
      # the complaint the ticket opens with.
      #
      # Now both arms of the cross are fixed and the content follows
      # them: the vertical rule is `@body_pane_width // 2` and the
      # horizontal one is the row nearest the pane's vertical middle,
      # whatever is in the four cells. **That is only possible with
      # per-cell scrolling**, which is the other half of the same
      # ticket: a cell that cannot grow has to be able to scroll, or
      # the rows past its bottom edge would simply not exist.
      #
      # So the zip is gone and this emits **one line per visible grid
      # row**, taking each side's row from its own quadrant's offset.
      # `#place_structured` still virtualises, and now has nothing to
      # virtualise away -- which is the point. The offsets are applied
      # once, here, at the moment a row is chosen, so
      # `#matrix_cell_at`'s `cells[row]` is the row the pixel is over by
      # identity. An offset applied to the draw and subtracted again in
      # the hit test is #296's click-addressing bug, and this shape has
      # nowhere to put the second subtraction.
      #
      # `Scrollbar#update` is called from inside a layout pass, which
      # looks like a side effect and is one on purpose: it is a *clamp*,
      # it is idempotent, and running it before the offsets are read is
      # what makes a cell that just got shorter -- a window resize, a
      # task deleted out from under it -- draw a valid slice on the
      # first frame rather than on the second.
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
          # A shown search reference lays out only the lines a task kind
          # matched (#498, `VirtualNote#lens?`); the index is untouched.
          next unless virtual_lens_index?(index)
          next unless quadrant = Ike.of(todo)
          buckets[quadrant] << {index, todo}
        end

        # The vertical arm of the cross, and the columns derived from
        # it rather than the other way round. The gutter straddles the
        # rule, so the two columns are the same width to within the odd
        # pixel a pane of odd width has left over.
        #
        # At the goldens' 210px pane this is arithmetically the same
        # 98/112/105 the clamped expression produced, which is why the
        # column wrap and every truncation in it are unmoved by #332.
        split_x = @body_pane_width // 2
        col_x = [0, split_x + MATRIX_GUTTER_PX - MATRIX_GUTTER_PX // 2]
        col_w = [split_x - MATRIX_GUTTER_PX // 2, @body_pane_width - col_x[1]]
        return matrix_narrow_layout(size, split_x) if col_w.min < MATRIX_MIN_COL_PX

        # The horizontal arm, expressed as which grid row carries it.
        #
        # Three of the pane's rows are chrome -- a header for each band
        # and this rule -- and the rest are split between the two bands.
        # The odd row goes to the *top* band, which puts the rule
        # exactly on the pane's midpoint when the row count is odd and
        # half a row below it when it is even; DO and SCHEDULE are the
        # half of this picture people look at, so they get the extra
        # row rather than DELEGATE and DROP.
        #
        # The floor of one content row per band is an overflow rather
        # than a refusal, on `#matrix_narrow_layout`'s opposite
        # reasoning: it needs a body pane under five rows tall, which
        # `Raylib.set_window_min_size(500, 300)` does not permit, so
        # nobody can reach it to be told anything.
        avail = {body_visible_rows - 3, 2}.max
        band_rows = [(avail + 1) // 2]
        band_rows << {avail - band_rows[0], 1}.max

        # The rule between the columns, one row tall, emitted on every
        # row of the grid so the pieces tile into a continuous line
        # without anything having to know how many rows a band has.
        # `#append_table` does the identical thing with its column
        # rules, and for the identical reason: ASCII has no vertical
        # line that is not a `|` glyph with its own leading and gaps.
        column_rule = StyledSpan.new("", matrix_column_color, size,
          x: split_x, box: SpanBox.new(dy: 0, w: 1, h: ROW_HEIGHT))

        lines = [] of StyledLine
        cells = [] of Array(MatrixCell?)
        quadrants = [] of MatrixQuadrant

        App.matrix_bands.each_with_index do |band, band_index|
          # The horizontal arm, across the whole pane on its own row.
          # It carries the column rule too, which it did not before
          # #332: the vertical rule used to break for this row, leaving
          # a 22px gap at the exact point the two rules meet. That was
          # invisible while the meeting point wandered with the content
          # and is the first thing you look at once it is pinned to the
          # middle of the pane, so the cross is now a cross.
          if band_index > 0
            lines << StyledLine.new([
              column_rule,
              StyledSpan.new("", matrix_rule_color, size,
                x: 0, box: SpanBox.new(dy: ROW_HEIGHT // 2, w: @body_pane_width, h: 1)),
            ], 0)
            cells << [nil, nil] of MatrixCell?
          end

          # Each column's rows in full, and then the slice of them this
          # cell is showing. `#matrix_column_rows` lays out the whole
          # quadrant rather than the visible part because a task wraps
          # to a number of rows only its own layout knows, so "how many
          # rows does DO want" has no cheaper answer -- and it is what
          # `Scrollbar#total` has to be told.
          rows_in_cell = band_rows[band_index]
          columns = band.map_with_index do |quadrant, side|
            matrix_column_rows(buckets[quadrant]?, size, col_w[side])
          end
          offsets = band.map_with_index do |quadrant, side|
            bar = @matrix_scroll[quadrant]
            bar.update(columns[side].size, rows_in_cell)
            bar.offset
          end

          # The header row: each quadrant's name and how many tasks are
          # in it, with a rule under both. The count is drawn beside the
          # label rather than left to be counted off the rows, because a
          # quadrant taller than its cell is scrolled and the number is
          # then the only honest thing on screen.
          header_row = lines.size
          header = [] of StyledSpan
          header << column_rule
          band.each_with_index do |quadrant, side|
            header << StyledSpan.new(
              matrix_header_text(quadrant, buckets[quadrant]?.try(&.size) || 0, size, col_w[side]),
              Palette.heading, size, x: col_x[side])
            header << StyledSpan.new("", matrix_rule_color, size,
              x: col_x[side], box: SpanBox.new(dy: ROW_HEIGHT - 2, w: col_w[side], h: 1))
          end
          lines << StyledLine.new(header, 0)
          cells << band.map { |quadrant| MatrixCell.new(quadrant, nil).as(MatrixCell?) }

          band.each_with_index do |quadrant, side|
            quadrants << MatrixQuadrant.new(
              quadrant: quadrant, x: col_x[side], w: col_w[side],
              header_row: header_row, rows: rows_in_cell,
              total: columns[side].size, offset: offsets[side])
          end

          rows_in_cell.times do |row|
            spans = [] of StyledSpan
            spans << column_rule
            row_cells = [] of MatrixCell?
            band.each_with_index do |quadrant, side|
              # The one place a quadrant's scroll offset is read. Past
              # the end of a cell's content the row is empty and the
              # *cell* is still the quadrant's, so releasing a drag on
              # the blank half of a short quadrant drops into it --
              # which is what it looks like it would do.
              entry = columns[side][offsets[side] + row]?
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

        MatrixLayout.new(lines, cells, split_x, quadrants)
      end

      # The whole view, when half the pane will not hold a column.
      #
      # One row, one sentence, no grid and no quadrants -- so
      # `#matrix_cell_at` finds nothing, `#matrix_scroll_quadrant_at`
      # finds nothing, and the drag and the wheel are inert here without
      # either of them having to ask whether the grid was drawn.
      # `MATRIX_MIN_COL_PX` argues for the refusal itself.
      private def matrix_narrow_layout(size : Int32, split_x : Int32) : MatrixLayout
        label = Footer.first_fitting(MATRIX_NARROW_LABELS, @body_pane_width) do |s|
          measure_text(s, size)
        end
        MatrixLayout.new(
          [StyledLine.new([StyledSpan.new(label, Palette.muted, size)], 0)],
          [[nil, nil] of MatrixCell?],
          split_x,
          [] of MatrixQuadrant)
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
          wrapped = wrap_rows(todo_spans_with_source(todo, size, index, body_text), width)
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
      # a row of its own and is left to overflow (a *link* that wide
      # breaks at its punctuation instead, since note 200 -- `LinkBreak`,
      # which reaches here unframed: no matrix golden has one) -- right
      # for prose,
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
          next span if measure_text(span.text, span.size, span.face) <= width
          span.copy_with(text: Footer.truncate(span.text, width) { |s|
            measure_text(s, span.size, span.face)
          })
        end
      end

      # Which quadrant is under this point, or `nil` for a point outside
      # the grid -- the row carrying the horizontal rule, a row past the
      # bottom of the grid, or anywhere that is not the body pane.
      #
      # Reads the placement `#matrix_layout` recorded rather than
      # dividing the pane into four rectangles. The bands are no longer
      # sized by their content (#332), so the arithmetic would now
      # *agree* -- and it stays a read of the walk anyway, because the
      # thing it must agree with is which task each row is showing, and
      # that is a function of four scroll offsets no rectangle knows.
      def matrix_quadrant_at(px : Int32, py : Int32) : String?
        matrix_cell_at(px, py).try(&.quadrant)
      end

      # Which task is under this point -- its index in `Todotxt.parse`
      # order -- or `nil` for a cell with no task in it.
      def matrix_task_at(px : Int32, py : Int32) : Int32?
        matrix_cell_at(px, py).try(&.task)
      end

      # **No `@body_scroll.offset` here since #332**, and its absence is
      # the load-bearing part rather than a tidy-up. `#matrix_layout`
      # hands back the *viewport* -- row 0 of `cells` is the row drawn
      # at `body_text_top`, always -- so adding the body scroll's offset
      # would be counting a scroll this view does not have. The four
      # scrolls it does have were already spent choosing what is in each
      # row. `#pin_body_scroll_for_matrix!` is why the pane's own
      # scrollbar cannot move underneath this.
      private def matrix_cell_at(px : Int32, py : Int32) : MatrixCell?
        return nil unless matrix_view?
        return nil unless in_body_pane?(px, py)
        return nil if py < body_text_top
        layout = matrix_layout(structured_source)
        row = (py - body_text_top) // ROW_HEIGHT
        return nil unless line = layout.cells[row]?
        side = px - @body_pane_x < layout.split_x ? 0 : 1
        line[side]?
      end

      # The rectangle a quadrant occupies -- its header row and the
      # content rows under it -- or `nil` for a quadrant this frame did
      # not draw (only `#matrix_narrow_layout`'s frame, now that the
      # cells are fixed).
      #
      # The header is inside it because this is the *drop target*
      # outline and a release over a header lands in that quadrant;
      # `#matrix_scroll_quadrant_at` reads the same record and excludes
      # the header, because the wheel deliberately does not. Both come
      # off one `MatrixQuadrant` so those two answers cannot drift into
      # disagreeing about where the header is.
      def matrix_quadrant_bounds(quadrant : String) : Tuple(Int32, Int32, Int32, Int32)?
        layout = matrix_layout(structured_source)
        return nil unless cell = layout.quadrants.find { |q| q.quadrant == quadrant }
        {@body_pane_x + cell.x,
         cell.header_row * ROW_HEIGHT + body_text_top,
         cell.w,
         (cell.rows + 1) * ROW_HEIGHT}
      end

      # --- the wheel (ticket #332) -----------------------------------------
      #
      # **Decided by Paul: the wheel drives the quadrant under the
      # pointer.** Positional rather than focus-following, so there is
      # no "active quadrant" to keep, to show, or to get wrong -- and
      # the drag resolves the same way, against where the pointer is
      # rather than against what was last touched.
      #
      # The corollary is deliberate and is implemented as a *reading*
      # rather than as a fallback: a pointer in the gutter, on either
      # rule, or on a header is over no cell, so it scrolls nothing.
      # Falling back to a last-used quadrant would be the same gesture
      # doing two different things depending on history, which is the
      # thing "under the pointer" is chosen instead of.

      # One scrollbar per quadrant, keyed by `Ike::QUADRANTS` rather
      # than four named ivars, for `App.matrix_bands`' reason: the list
      # of quadrants exists once and everything that iterates it reads
      # that list, so a fifth value could never arrive with three of its
      # five consumers updated.
      #
      # `RaylibWidgets::Scrollbar` unchanged and with nothing added to
      # it -- `#update`, `#scroll` and `#offset` are the whole of what
      # this needs, and it is the same widget behind `app_tasks.cr`,
      # `app_find.cr`, `app_link_picker.cr`, `app_draw.cr` and the
      # shard's own file browser. Notably *not* `#follow`: there is no
      # caret in a quadrant to chase, which is `#draw_structured`'s
      # observation about the body pane one file over.
      #
      # An ivar with a class-body initializer, so it needs no line in
      # `App#initialize` -- the allowance `@matrix_view_button` and the
      # drag's three ivars already take in this file.
      @matrix_scroll : Hash(String, RaylibWidgets::Scrollbar) = Ike::QUADRANTS.to_h { |q| {q, RaylibWidgets::Scrollbar.new} }

      # How far one notch of the wheel moves a cell.
      #
      # `-(wheel * 3).to_i` is what the tree, the body, the find panel,
      # the file browser and the merge editor all use, and a quadrant is
      # a list of the same shape, so it uses it too rather than picking a
      # number of its own.
      #
      # It is not quite the only speed in burl, and the exception is the
      # one that proves what this constant is copying. The settings form
      # scrolls **one** row a notch and `#update_settings_scroll` argues
      # for it in place: a form with one or two rows off screen would be
      # at one end or the other at three. That is an argument about how
      # short the list is, not a second convention -- every long list
      # scrolls at three, and a quadrant is a long list.
      MATRIX_WHEEL_ROWS = 3

      # Which quadrant's *content* holds this pixel, or `nil`.
      #
      # Not `#matrix_cell_at`: that answers for the header row too,
      # which is right for a drop and wrong for the wheel. This is the
      # rectangle the rows are drawn in and nothing else.
      def matrix_scroll_quadrant_at(px : Int32, py : Int32) : String?
        return nil unless matrix_view?
        return nil unless in_body_pane?(px, py)
        return nil if py < body_text_top
        row = (py - body_text_top) // ROW_HEIGHT
        x = px - @body_pane_x
        cell = matrix_layout(structured_source).quadrants.find do |q|
          row > q.header_row && row <= q.header_row + q.rows &&
            x >= q.x && x < q.x + q.w
        end
        cell.try(&.quadrant)
      end

      # One frame's wheel over the matrix. True when the matrix owns it,
      # so `#update` can carry on routing when it does not.
      #
      # **True even when nothing scrolled**, and that is the point: over
      # the grid, the matrix is the answer to "who does this wheel
      # belong to" whether or not the pixel is inside a cell. Handing it
      # on to `@body_scroll` would work today only because that
      # scrollbar is pinned (`#pin_body_scroll_for_matrix!`), which is a
      # coincidence of two mechanisms rather than a decision.
      def handle_matrix_wheel(mx : Int32, my : Int32, wheel : Float32) : Bool
        return false unless matrix_view?
        # The matrix is not drawn while the body is being edited
        # (`#structured_body_lines` returns nil there), so the editor's
        # own wheel is the right one in that mode and this is not.
        return false if editing_body?
        return false if wheel == 0
        return false unless in_body_pane?(mx, my)
        if quadrant = matrix_scroll_quadrant_at(mx, my)
          @matrix_scroll[quadrant].scroll(-(wheel * MATRIX_WHEEL_ROWS).to_i)
        end
        true
      end

      # The four offsets, in `Ike::QUADRANTS` order -- `StructuredKey`'s
      # field (app_body.cr) and the manifest's `matrix_scroll`.
      def matrix_scroll_offsets : Array(Int32)
        Ike::QUADRANTS.map { |q| @matrix_scroll[q].offset }
      end

      # Back to the top of all four. A selection *move* only, on
      # `@body_scroll.scroll_to(0)`'s reasoning beside it: arriving at a
      # different note starts at the top of it, and a note whose text
      # changed under the reader should not yank them anywhere.
      #
      # Not on a view toggle. Somebody who scrolls DELEGATE, glances at
      # the list and comes back has not asked to lose their place, and
      # the body pane's own scrollbar makes the same call.
      def reset_matrix_scroll! : Nil
        @matrix_scroll.each_value(&.scroll_to(0))
      end

      # The body pane's own scrollbar, held at zero for as long as the
      # matrix is drawn.
      #
      # `#draw_structured` will do this on its own -- it calls
      # `update(lines.size, body_visible_rows)` and the matrix's lines
      # *are* the visible rows, so `max_offset` is zero and the clamp
      # bites. This says so out loud, and at the one moment the
      # inference does not hold: entering the matrix from a body that
      # was scrolled, before any frame has drawn, with `#matrix_cell_at`
      # already answering clicks.
      private def pin_body_scroll_for_matrix! : Nil
        @body_scroll.scroll_to(0) if matrix_view?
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
        # The shown reference's arm (#442, #495): the same drag, written
        # through the line's address rather than a buffer this pane does
        # not hold. See `app_tasks.cr`.
        return assign_virtual_task!(index, quadrant) if @shown
        return unless @body_format == Burl::Tasks::FORMAT
        return if editing_body?
        return unless @body_note_id
        return if gesture_refused?("move a task")
        return unless row = todo_row_at(index)
        source = @body_editor.line(row)
        # A line that is not UTF-8 is no task, and keeps its bytes.
        return if source.blank? || !source.valid_encoding?
        moved = Burl::Ike.assign(Todotxt.parse_line(source), quadrant).to_line
        return if moved == source

        before = body_text
        replace_body_row!(row, moved)
        sync_rich_spans!(before, body_text)
        @body_autosaver.edited
        flush_body_or_defer!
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
