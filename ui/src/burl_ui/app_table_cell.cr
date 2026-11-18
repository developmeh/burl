require "./app"
require "./table_cell"
require "./app_table_view"
require "./app_table_drag"

module Burl
  module UI
    # Ticket #213: a rendered markdown table cell is an editable cell.
    # Click one to put a caret in it, type, Tab/Shift-Tab to walk the
    # table, Enter to commit, Escape to abandon.
    #
    # One-feature-one-file on the shape `app_todotxt.cr`, `app_reflow.cr`
    # and `app_merge_editor.cr` already set. This file owns the focus
    # state, its keyboard, and the write-back; `app_markdown.cr` owns
    # what the focused cell *looks like*, because that is a question
    # about `#append_table`'s grid and belongs where the grid is.
    #
    # ## Why this is the todo.txt checkbox again
    #
    # burl has had exactly one click in the read-only render view that
    # mutates markdown source since #176: the todo.txt box. Its scheme is
    # that a `StyledSpan` carries an **ordinal** -- the nth toggle in the
    # body -- and `App#trigger_body_action_at?` resolves it through
    # `@actions` like any other named action. Ordinals cost nothing to
    # compute, survive a re-render, and need no source-offset field on
    # `StyledSpan`, which has none and should not grow one for this.
    #
    # #213 copies that whole, with one deliberate difference in *shape*
    # and none in principle. The ticket describes a cell as "(nth table
    # in the body, row, column)", and that is exactly what a cell is
    # here -- `TableCell::Ref` is that triple, and the arithmetic that
    # produces one lives in `table_cell.cr` beside every other part of
    # this feature that can be decided without a window. What travels on
    # the span and through
    # `@actions` is the triple **flattened**: cells numbered row-major
    # within a table, tables in document order.
    #
    # The reason is `MAX_TODO_TOGGLES`, whose whole argument is that a
    # named action needs a *bound* and the bound has to be chosen rather
    # than derived. A three-part name is a three-part registration, and
    # the product of three separately-chosen caps is thousands of
    # closures built at startup for a feature that in the precedent it
    # copies costs 512. Flattened, it is one cap and one loop, and
    # `TableCell.ref` is the single function that turns the number
    # back into the triple -- so the identity the rest of the file
    # reasons about is still the ticket's, and the registration is still
    # the precedent's.
    #
    # ## The cap
    #
    # `MAX_TABLE_CELLS` is 512, the same number and the same reasoning
    # as `MAX_TODO_TOGGLES`, and it is a real limit stated rather than
    # left to be discovered: past it a cell is still drawn, still
    # measured, still wraps, and simply has no action on it, so nothing
    # is ever looked up and missed. A note whose 513th table cell needs
    # changing can change it in the editing view, which is where every
    # cell could be changed before this ticket.
    #
    # 512 cells is not a claim about GFM. It is roughly forty rows of a
    # twelve-column table, or a hundred rows of five -- past the point
    # where a table is a thing a person maintains by hand in a note,
    # which is the case this whole feature is for.
    #
    # ## What a cell edit is not
    #
    # **Structural edits are out of scope** and are refused rather than
    # approximated. Adding or deleting rows and columns is not in this
    # ticket, and the ragged-row case is where that shows: GFM pads a
    # short body row with empty cells for rendering, and cmark really
    # does hand back `table_columns` cells for `| 1 |` under a
    # three-column header. Those padded cells exist on screen and not in
    # the source, so `TableCell.source` returns nil for them, no
    # action is put on them, and Tab steps over them. Writing into one
    # would mean appending pipes to the line, which is a structural
    # edit wearing a cell edit's clothes.
    #
    # Preserving a hand-aligned table's column padding when a cell grows
    # is #214 and is deliberately not attempted here -- see
    # `BurlMd::TableSource.replace`.
    class App
      # How many of a note's table cells get a caret. See the file
      # header; this is `MAX_TODO_TOGGLES`' argument applied to a second
      # feature, with the same number for the same kind of reason.
      MAX_TABLE_CELLS = 512

      # The invisible rectangle a cell is clicked in.
      #
      # Alpha zero, and `#draw_structured` skips a box painted in
      # nothing rather than asking raylib to blend it -- so this costs
      # no draw call and, more to the point, cannot move a golden by a
      # rounding error in somebody's blend path. A hit target is
      # geometry, not ink.
      #
      # It has to be a real span because `#structured_hit_at` walks
      # `#place_structured`'s output and nothing else: the rectangle a
      # click is resolved against is the rectangle something was drawn
      # in, by identity rather than by agreement. That rule is why a
      # cell's hit target is not computed from the row origin and the
      # column widths at click time.
      TABLE_CELL_HIT = Raylib::Color.new(r: 0, g: 0, b: 0, a: 0)

      # The focused cell's ordinal, or nil for "no caret in any table".
      # The one piece of state that says this feature is active.
      @table_cell : Int32?
      # The buffer the caret is actually in.
      #
      # **A real `RaylibWidgets::TextEditor`, which is #188's whole
      # point.** That ticket records that burl's hand-built input fields
      # -- the rename field, the find box, the hex field -- are
      # append-only, with no caret and no arrow keys, and asks for no
      # more of them. A cell editor with no Left arrow would be a ninth.
      # `TextEditor` is a multi-line editor used here with one line,
      # which costs nothing and buys arrows, Home/End, selection,
      # backspace-into-the-middle and paste for free; the single-line
      # discipline is enforced at the two doors (`#table_cell_type_char`
      # never inserts a newline, `BurlMd::TableSource.escape` folds one that
      # arrives by paste), not by a second editor type.
      @table_cell_editor : RaylibWidgets::TextEditor?
      # The note the focus belongs to. Compared every frame, because a
      # write aimed at an ordinal is a write into whatever body is
      # loaded, and "whatever body is loaded" can change under a focus
      # from the MCP server, a link follow, or an arrow in the tree.
      @table_cell_note_id : Int64?
      # The focused table's column widths, frozen for the duration of
      # the edit, with the layout inputs they were measured under.
      #
      # Columns are measured from their content (`#append_table`), so
      # without this the whole table re-lays itself on every keystroke
      # and the text under the caret slides sideways as you type it.
      # Frozen at the first layout *after* focus -- i.e. measured with
      # the focused cell already showing its raw source -- so the freeze
      # point is a state the person has seen, not one they never did.
      #
      # The pane width and font size are kept beside them because both
      # feed the measurement: a window resize or a font change during an
      # edit re-measures rather than keeping widths that no longer add
      # up to the pane.
      @table_cell_widths : Array(Int32)?
      @table_cell_widths_pane : Int32 = 0
      @table_cell_widths_size : Int32 = 0
      # Whether those widths drew the header with its `^ v` on a line of
      # their own (review 1463 A), frozen with them: decided afresh, a
      # word typed or deleted mid-edit would add or drop that line and
      # move every row under the caret (burl-support, 2026-11-18).
      @table_cell_stacked : Bool = false
      # The grid row the focused cell was last laid out on, so a Tab can
      # scroll to it. Written by `#append_table`, read by
      # `#reveal_table_cell!`, nil whenever the last layout did not draw
      # the focused cell.
      @table_cell_line : Int32?
      # `#markdown_lines`' two counters, live only for the duration of
      # one layout pass. They are here rather than in `app_markdown.cr`
      # because they exist for this feature: `#append_block` recurses,
      # so a table nested in a list item or a block quote is reached in
      # document order but not by any loop that could carry an index.
      @md_table_index : Int32 = 0
      @md_table_cell_ordinal : Int32 = 0
      # The source lines the current layout pass is rendering, so
      # `#append_table` can ask how many cells a row has *as source*
      # without reading the editor per row. Split once per layout, which
      # is once per memo miss.
      @md_source_lines : Array(String) = [] of String

      # The named action a click on the `ordinal`-th table cell resolves
      # to. A helper rather than the string spelled at both call sites,
      # on `App.todo_toggle_action`'s pattern and for its reason: the
      # producer that writes the name onto a span and the table that
      # registers it must not be able to disagree about it.
      def self.table_cell_action(ordinal : Int32) : String
        "table-cell:#{ordinal}"
      end

      # Is a table cell holding the caret right now? The question the
      # keyboard model asks -- see `#update_table_cell_keys` for what it
      # decides.
      def table_cell_focused? : Bool
        !@table_cell.nil?
      end

      # What the caret is currently sitting in, as text. Nil with no
      # focus. Read by the render harness's manifest and by specs; the
      # source of truth is `@table_cell_editor`.
      def table_cell_text : String?
        @table_cell_editor.try &.text
      end

      # --- identity -----------------------------------------------------
      #
      # Both of these are one line each because the arithmetic behind
      # them is in `TableCell` (table_cell.cr), which has no raylib in
      # it and so has a spec. `body_text` is the only thing this class
      # contributes: the coordinate system is the *buffer*, not what is
      # on screen.
      #
      # They re-parse. That is once per focus change and once per
      # commit, not once per frame, and it is the same `Markdown.parse`
      # the structural view already runs on a memo miss.

      # The `ordinal`-th cell's **source** text, or nil when the source
      # has no such cell -- the ragged-row refusal and the out-of-range
      # one at once. See `TableCell.source` for why source and not
      # render.
      def table_cell_source(ordinal : Int32) : String?
        TableCell.source(body_text, ordinal)
      end

      # How many cells each of *rows* has in its source line, for
      # `#append_table`: the cells a caret can go in. Reads the lines the
      # current layout pass is rendering (`@md_source_lines`).
      private def table_source_cell_counts(rows : Array(Markdown::Node)) : Array(Int32)
        rows.map do |row|
          line = Markdown.table_row_line(row)
          text = line ? @md_source_lines[line - 1]? : nil
          text ? BurlMd::TableSource.cell_count(text) : 0
        end
      end

      # --- focus --------------------------------------------------------

      # Put the caret in the `ordinal`-th cell. The whole of what a
      # click on a rendered cell does, and the one entry point --
      # `@actions` registers it, so a scripted `table-cell:3` and a
      # mouse press on the fourth cell are the identical code path.
      #
      # ## The guards, which are all one rule
      #
      # A named action must not be able to do what the gesture behind it
      # cannot (`#build_actions`' "no back door"), so this refuses
      # exactly what a click could not have reached:
      #
      #   * **the format**, because only a markdown note draws a table;
      #   * **the editing view**, because `#structured_body_lines`
      #     returns nil while `#editing_body?`, so with the caret in the
      #     body there is no table on screen and no span to click;
      #   * **a cell the source does not have**, which is the ragged-row
      #     case above.
      #
      # ## Where the caret lands, and why not under the pointer
      #
      # At the end of the text. A click carries a pixel, and the pixel
      # names a character of the *rendered* cell -- which, the instant
      # the cell takes focus, is not the string on screen any more: the
      # cell is now showing `**bold**` where it showed **bold**. There
      # is no honest mapping from the one to the other, so the caret
      # goes somewhere predictable instead of somewhere plausible.
      def focus_table_cell!(ordinal : Int32) : Nil
        return unless @body_format == "markdown"
        return if editing_body?
        note = @body_note_id
        return unless note
        return if ordinal < 0 || ordinal >= MAX_TABLE_CELLS
        return if gesture_refused?("edit a table cell")

        # Moving between two cells is two gestures in one, and the write
        # is the first of them -- otherwise clicking from a half-typed
        # cell into its neighbour discards what was typed, silently,
        # with the new caret drawn as though nothing had happened.
        commit_table_cell! if @table_cell

        source = table_cell_source(ordinal)
        return unless source

        editor = RaylibWidgets::TextEditor.new(source)
        editor.move_to(RaylibWidgets::TextEditor::Pos.new(0, source.size))
        @table_cell = ordinal
        @table_cell_note_id = note
        @table_cell_editor = editor
        @table_cell_widths = nil
        reveal_table_cell!
      end

      # Drop the focus and write nothing. Escape's whole implementation,
      # and the cleanup half of every other exit.
      def cancel_table_cell! : Nil
        @table_cell = nil
        @table_cell_editor = nil
        @table_cell_note_id = nil
        @table_cell_widths = nil
        @table_cell_line = nil
      end

      # Write the focused cell back into the note's markdown and drop
      # the focus. Enter, and the first half of Tab and of a click
      # somewhere else.
      #
      # ## It is a write, not a display state
      #
      # The same sentence `#toggle_todo!` is written under: what changes
      # is the note's *text*. The pipes move, the editing view shows the
      # new cell, an export has it, and another markdown tool reading
      # the file agrees with burl about what the table says.
      #
      # ## Why it flushes rather than leaving it to the autosaver
      #
      # This edit happens in `Mode::Tree`, where
      # `#sync_body_to_selection!` deliberately only flushes a body the
      # caret was in ("in `Tree` mode the pane is a read-only view that
      # cannot have diverged from the database"). Committing a cell is
      # exactly what makes that sentence stop being true, so the commit
      # closes the gap itself -- otherwise editing a cell and then
      # clicking a tree row would discard the write with the new text
      # drawn on screen right up until the selection moved.
      #
      # `flush: false` puts the cell into the buffer and stops there, for
      # `#keep_unwritten_edits!`, which keeps the buffer because no write
      # can land. On a read-only notebook the flush raises its refusal
      # rather than returning false, and that left the keep before it read
      # anything (burl-support's K1 on lane-keepro).
      def commit_table_cell!(flush : Bool = true) : Nil
        ordinal = @table_cell
        editor = @table_cell_editor
        note = @table_cell_note_id
        text = editor.try(&.text) || ""
        cancel_table_cell!
        return unless ordinal
        # The note moved under the focus. Nothing is written, because
        # the ordinal was numbered against a body that is no longer
        # loaded and would land on some unrelated table's cell.
        return unless note && note == @body_note_id
        return unless @body_format == "markdown"

        # One line, because the caller is a `TextEditor` buffer and
        # replacing one row of it is what keeps the undo history, the
        # block ids and the rich-text offsets honest. `TableCell.apply`
        # is the whole-body version and is what the spec asserts on;
        # this is the same rewrite reaching the same characters through
        # the editor rather than around it.
        change = TableCell.rewrite(body_text, ordinal, text)
        return unless change
        row, replaced = change
        return unless row >= 0 && row < @body_editor.line_count
        source = @body_editor.line(row)
        return if replaced == source

        before = body_text
        # `TextEditor` has a line-replace since #79, and this is why it
        # wanted one. The idiom here was `move_to`, `source.size`
        # deletions, `insert_text` -- **two** undo entries, so a
        # committed cell followed by Ctrl-Z left the row empty rather
        # than as it was. That is one keystroke away from a person and
        # it happens inside `EditBody`, where the body editor's undo is
        # what Ctrl-Z reaches.
        #
        # `#replace_line` also refuses a replacement carrying a newline,
        # which is the invariant the old comment was keeping by hand:
        # "the loop stops at column zero and can never eat the newline
        # above -- which would join this table row onto the one before
        # it and take the table apart." The primitive states it once
        # instead of every caller arguing it.
        @body_editor.replace_line(row, replaced)
        after = body_text
        # A markdown note has no rich spans of its own, but one switched
        # here from `richtext` keeps them (`#set_selected_format!`), and
        # a line changing length moves every offset after it. Same call
        # and same reason as `#toggle_todo!`'s.
        sync_rich_spans!(before, after)
        @body_autosaver.edited
        flush_body_or_defer! if flush
      end

      # Tab and Shift-Tab: commit this cell and take the next one.
      #
      # ## Where it stops
      #
      # Inside one table. Row ends wrap for free -- the ordinal is
      # row-major, so the cell after the last of a row is the first of
      # the next -- and the two ends of the *table* stop rather than
      # wrapping round or stepping into whatever table comes next. Both
      # of those would put the caret somewhere the person was not
      # looking, and Tab past the last cell meaning "make a new row"
      # is the structural edit this ticket does not do.
      #
      # ## What it steps over
      #
      # Cells the source row does not have (see `TableCell.source`).
      # A three-column table with a `| 1 |` row draws two padded cells
      # that are not in the file, and Tab walking into one would either
      # dead-end or have to write a pipe. Skipped, in the direction of
      # travel, so Tab out of `1` lands on the next *real* cell.
      #
      # `TableView.step` is that walk, over the rows in the order they
      # are drawn (plan 1009), and is spec'd there. What stays here is
      # the part that touches the app: no target means commit and stop,
      # which is Tab at the last cell of a table, and it is deliberately
      # not "wrap round to the first".
      def step_table_cell!(delta : Int32) : Nil
        ordinal = @table_cell
        return unless ordinal
        # Over the rows as drawn, so Tab in a sorted or filtered table goes
        # to the row below on screen (plan 1009, app_table_view.cr).
        target = table_view_step(ordinal, delta)
        if target
          focus_table_cell!(target)
        else
          commit_table_cell!
        end
      end

      # Bring the focused cell's grid row on screen.
      #
      # The row is not known until the table has been laid out, and the
      # layout is memoised on (among other things) the focus -- so
      # asking for it is what computes it. One re-layout per focus
      # change, which is the same work a keystroke in the body already
      # costs, and nothing per frame.
      private def reveal_table_cell! : Nil
        @table_cell_line = nil
        structured_body_lines
        line = @table_cell_line
        @body_scroll.ensure_visible(line) if line
      end

      # --- keyboard -----------------------------------------------------

      # The focused cell's keyboard, and the answer to "who owns Tab".
      #
      # Returns true when the cell took this frame's keys, which is what
      # `#update_tree` gates its own bindings on.
      #
      # ## Tab, decided
      #
      # **Tab moves between cells if and only if a cell has focus.**
      # Everywhere else Tab keeps meaning what it means today: in
      # `Mode::Tree` it indents and outdents the selected note
      # (`#update_tree`), in `Find` it cycles the scope chip, in `Tasks`
      # it cycles the filter. #187 wants Tab in the *body* to indent and
      # outdent a selection, and that is not a collision at all once
      # this is written down: a cell can only be focused in `Mode::Tree`
      # with the body read-only, and #187's Tab is `Mode::EditBody`,
      # where `#focus_table_cell!` refuses and this method has already
      # cancelled.
      #
      # The rule is *decided here* rather than left to whichever handler
      # is polled first, and the ordering below is what implements it:
      # this runs at the top of `#update_tree` and its `true` is what
      # keeps the tree's own `Tab` -> indent binding from also firing on
      # the same frame. `ui/spec/table_cell_spec.cr` asserts both halves
      # -- Tab with a cell focused moves the cell and does not reparent
      # the note, Tab with none still indents.
      #
      # ## What it deliberately does not take
      #
      # Chords. `@accel_down` falls through to `#update_tree`'s own
      # chain so Ctrl+S still saves and Ctrl+E still opens the editor
      # while a cell is focused -- with Ctrl+V the one exception,
      # because a paste has to land somewhere and the caret is here.
      # Ctrl+E is the interesting one: it opens the body editor, and the
      # staleness check at the top of the *next* frame cancels the focus
      # rather than leaving a caret drawn in a table nobody is rendering
      # any more.
      private def update_table_cell_keys : Bool
        return false unless @table_cell
        # Every way the focus can go stale without anybody telling it,
        # asked in one place: the note changed, the format changed, or
        # the body took the caret. Cancelling rather than committing,
        # because in each of those cases the buffer the ordinal was
        # numbered against is not the buffer that would be written.
        if @body_format != "markdown" || editing_body? || @body_note_id != @table_cell_note_id
          cancel_table_cell!
          return false
        end
        editor = @table_cell_editor
        unless editor
          cancel_table_cell!
          return false
        end

        if @accel_down.call
          if Raylib::KeyboardKey::V.pressed?
            paste_table_cell!
            return true
          end
          # Ctrl+Left/Right (#258). By name, so that the cell reaches
          # word movement through the same `App#move_word!` router the
          # body editor and the three fields do -- its `Mode::Tree` arm
          # is non-nil exactly when `@table_cell_editor` is, which is
          # exactly when this method is running at all.
          #
          # `return true` for both, which is what keeps the chord from
          # also reaching the tree underneath: every other arm of this
          # `@accel_down` branch already claims or disclaims the frame's
          # keyboard the same way, and the tree's own Ctrl chain has no
          # arrows in it only by luck.
          extending = @shift_down.call
          if key_repeated?(Raylib::KeyboardKey::Left)
            @actions[extending ? "select-word-left" : "word-left"].call
            return true
          end
          if key_repeated?(Raylib::KeyboardKey::Right)
            @actions[extending ? "select-word-right" : "word-right"].call
            return true
          end
          return false
        end

        if Raylib::KeyboardKey::Escape.pressed?
          cancel_table_cell!
          return true
        end
        if Raylib::KeyboardKey::Enter.pressed?
          commit_table_cell!
          return true
        end
        # The Tab decision, *consulted* rather than assumed. Both
        # arguments are facts this method already has in hand, and
        # `TableCell.tab_owner` is where the rule is written down and
        # where `ui/spec/table_cell_spec.cr` asserts all four of its
        # combinations -- the two that belong to #187 included.
        if Raylib::KeyboardKey::Tab.pressed? &&
           TableCell.tab_owner(true, editing_body?).cell?
          step_table_cell!(@shift_down.call ? -1 : 1)
          return true
        end

        # Motion and deletion repeat (`#key_repeated?`), on the same
        # argument ticket #32 makes for the tree's arrows: holding a key
        # is a rate request. Up and Down are deliberately absent -- a
        # cell is one line of source, and there is nowhere for them to
        # go that is not another cell, which is Tab's job.
        extending = @shift_down.call
        editor.move_left(extending) if key_repeated?(Raylib::KeyboardKey::Left)
        editor.move_right(extending) if key_repeated?(Raylib::KeyboardKey::Right)
        editor.move_home(TABLE_CELL_WRAP, extending) if Raylib::KeyboardKey::Home.pressed?
        editor.move_end(TABLE_CELL_WRAP, extending) if Raylib::KeyboardKey::End.pressed?
        editor.delete_backward if key_repeated?(Raylib::KeyboardKey::Backspace)
        editor.delete_forward if key_repeated?(Raylib::KeyboardKey::Delete)

        while (ch = Raylib.get_char_pressed) != 0
          table_cell_type_char(ch.chr)
        end
        true
      end

      # `TextEditor`'s wrap argument for Home/End, spelled once.
      #
      # A cell's buffer is one logical line and this file never asks the
      # editor to wrap it -- the *drawing* wraps, in `#append_table`,
      # against a column width the editor knows nothing about. So
      # Home/End want "no wrapping at all", and a bare `Int32` is a
      # column count (`TextEditor::WrapSpec`), so the widest possible
      # one says it: the logical line is one visual line and Home goes
      # to its start. `WrapWidth.columns(0)` is *not* the way to say
      # this -- it floors at 1 and would wrap every character onto its
      # own row.
      TABLE_CELL_WRAP = Int32::MAX

      # One typed character into the focused cell, or nothing when no
      # cell has focus.
      #
      # Reached from `App#type_char`'s `Mode::Tree` arm, which is what
      # makes `type:` a scenario step here -- the same routing
      # `#theme_type_char` exists for, and for the identical reason:
      # anything a script cannot reach goes unverified.
      def table_cell_type_char(ch : Char) : Nil
        editor = @table_cell_editor
        return unless editor
        # A newline would end the table row. It cannot arrive from a
        # keypress (`GetCharPressed` does not report Enter, and Enter is
        # taken above anyway); it is refused here so that the single-line
        # discipline is a property of the door rather than of what
        # happens to be typed through it.
        return if ch == '\n' || ch == '\r'
        editor.insert_char(ch)
      end

      # Ctrl+V into the focused cell.
      #
      # First line only, `#clipboard_single_line`, on exactly the
      # argument that method makes for the rename field and the find
      # box: this is a one-line field, and a `\n` inside it would be an
      # invisible character shifting every measurement after it. The
      # newline fold in `BurlMd::TableSource.escape` is the second net under
      # this one, for a paste that reaches the buffer some other way.
      private def paste_table_cell! : Nil
        editor = @table_cell_editor
        return unless editor
        text = clipboard_single_line
        return if text.empty?
        editor.insert_text(text)
      end

      # --- click ---------------------------------------------------------

      # Commit an open cell when a click lands anywhere that is not that
      # same cell. Called from `#handle_click` before it routes.
      #
      # Commit and not cancel, which is the spreadsheet answer and the
      # one people expect: clicking away from a cell you have typed in
      # keeps what you typed. The alternative -- a click elsewhere
      # silently discarding an edit -- is the failure mode that makes
      # people stop trusting an inline editor, and Escape is right there
      # for the person who wants the other outcome.
      #
      # The same-cell test is what stops a second click *inside* the
      # focused cell from committing and immediately re-focusing it,
      # which would move the caret back to the end of the text every
      # time.
      private def commit_table_cell_on_click!(px : Int32, py : Int32) : Nil
        ordinal = @table_cell
        return unless ordinal
        return if body_action_at(px, py) == App.table_cell_action(ordinal)
        commit_table_cell!
      end
    end
  end
end
