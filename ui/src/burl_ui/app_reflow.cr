require "raylib-widgets/button"
require "./app"
require "./app_context_pane"
require "./reflow"

module Burl
  module UI
    # The raylib half of ticket #158: the REFLOW controls in the CONTEXT
    # column, and the two verbs behind them.
    #
    # Its own file, reopening `App`, on the pattern `app_rich_text.cr`
    # and `app_attachments.cr` set -- one feature's state, geometry,
    # drawing and click handling together, rather than three halves of
    # it scattered through `app.cr`, `app_draw.cr` and
    # `app_context_pane.cr` by *kind*. It also keeps this ticket's
    # footprint in `app_context_pane.cr` down to a single call in
    # `#draw_context_pane`, which matters while #160 is in flight in the
    # same column.
    #
    # Nothing here transforms text. `reflow.cr` does all of that, has
    # never heard of raylib, and is specced exhaustively without a
    # window; this file knows what a pixel is and which buffer is open.
    @[Part("window")]
    class App
      # --- the surface ---------------------------------------------------
      #
      # The reporter's correction on #158: the column width and an Apply
      # button live in the CONTEXT column beside BACKLINKS / LINKS OUT /
      # ATTACHMENTS, not only in the action table. They still dispatch
      # *through* that table by name -- an input path with no entry in it
      # is invisible to the render harness by construction, which is the
      # whole reason `PopupMenu` and now `RaylibWidgets::Button` carry an
      # action string instead of a callback.

      REFLOW_LABEL = "REFLOW"

      # Chrome sizes, fixed rather than `@settings.font_size`, the same
      # call the rest of this column makes (`CONTEXT_FONT_SIZE`): the
      # column is 170px wide whatever the document's font is doing, and a
      # button that grew with it would run out of column.
      REFLOW_FONT_SIZE = CONTEXT_SECTION_FONT_SIZE
      REFLOW_BTN_H     = ROW_HEIGHT - 6
      REFLOW_STEP_W    = 18
      REFLOW_UNWRAP_W  = 52
      REFLOW_APPLY_W   = 40
      REFLOW_GAP       =  6

      # Filled rectangles, never `draw_rectangle_lines` -- HANDOFF.md
      # records that primitive rasterising ~122 pixels differently
      # between hardware GL and llvmpipe, which would make these goldens
      # meaningful only on the renderer they were recorded with.
      private def reflow_button_bg_color : Raylib::Color
        Chrome.control
      end

      private def reflow_button_text_color : Raylib::Color
        Chrome.ink
      end

      private def reflow_button_disabled_color : Raylib::Color
        Chrome.hint
      end

      # The `-`/`+` pair, whose `enabled` state is the clamp made
      # visible: at 20 and at 200 the button that cannot move the number
      # any further stops resolving and greys out, rather than silently
      # doing nothing when pressed.
      @reflow_columns = RaylibWidgets::ButtonRow.new(
        [
          RaylibWidgets::Button.new("-", "reflow-columns-decrease", width: REFLOW_STEP_W),
          RaylibWidgets::Button.new("+", "reflow-columns-increase", width: REFLOW_STEP_W),
        ],
        gap: REFLOW_GAP, height: REFLOW_BTN_H)

      # The two verbs. `Apply` is the reporter's own word for the fill
      # half -- it is the button the column count belongs to -- and
      # `Unwrap` sits beside it because the inverse needs a mouse surface
      # too and this is the section that is about the pair.
      @reflow_verbs = RaylibWidgets::ButtonRow.new(
        [
          RaylibWidgets::Button.new("Unwrap", "reflow-unwrap", width: REFLOW_UNWRAP_W),
          RaylibWidgets::Button.new("Apply", "reflow-fill", width: REFLOW_APPLY_W),
        ],
        gap: REFLOW_GAP, height: REFLOW_BTN_H)

      # Shown for a markdown note being edited, and absent otherwise --
      # the way the pane already degrades when nothing is selected.
      #
      # `"markdown"` because these transforms are markdown's: a plain
      # note has no constructs to protect and a todotxt note is
      # line-per-task, where joining two lines destroys a task. Richtext
      # is worse still -- `@rich_spans` are character offsets into the
      # buffer, and a reflow moves every character after the first
      # change.
      #
      # `editing_body?` because the scope of both verbs is the selection
      # or the caret, and neither of those is a thing the user is looking
      # at outside `EditBody`. A button that acts on a caret you cannot
      # see is a button that reflows whichever paragraph you last left it
      # in.
      #
      # This section is the *last* thing in the column, under LINKS OUT,
      # and that is deliberate rather than aesthetic: appearing and
      # disappearing with the mode is only safe because nothing above it
      # moves when it does. `App#rich_toolbar_reserved?` is the same
      # question answered the other way, and its comment has the bug that
      # decided it.
      def reflow_section_visible? : Bool
        editing_body? && @body_format == "markdown"
      end

      # --- geometry ------------------------------------------------------
      #
      # Pure functions of the two list sizes above it, like every other
      # section in this column and for the reason `app_attachments.cr`'s
      # geometry note gives: `#run_script` replays `click:x:y` before the
      # first frame is drawn, so a rectangle a draw wrote down is a
      # rectangle a scripted click has nothing to resolve against.

      def context_reflow_top : Int32
        # Under CITATIONS when it is drawn (plan note 188, app_citations.cr).
        context_after_citations_top
      end

      # Its label, the `-`/`+` row, and the verbs row. No trailing gap:
      # nothing follows it.
      def context_reflow_height : Int32
        reflow_section.height(ROW_HEIGHT)
      end

      # Lays both rows out and re-reads the clamp. Called from the draw
      # *and* from the hit test, so the rectangle a click is resolved
      # against and the rectangle the glyphs went into are one
      # computation.
      private def place_reflow_buttons! : Nil
        x = @context_pane_x + CONTEXT_PAD
        top = context_reflow_top
        pad = (ROW_HEIGHT - REFLOW_BTN_H) // 2
        @reflow_columns.place(x, top + ROW_HEIGHT + pad)
        @reflow_verbs.place(x, top + ROW_HEIGHT * 2 + pad)
        columns = @settings.fill_columns_clamped
        @reflow_columns.buttons[0].enabled = columns > Settings::MIN_FILL_COLUMNS
        @reflow_columns.buttons[1].enabled = columns < Settings::MAX_FILL_COLUMNS
      end

      # The band the REFLOW controls occupy, for the one caller that has
      # to know before the click is routed anywhere -- see
      # `#update_edit_body`'s click-away arm (app_body.cr). A pure
      # geometry predicate, deliberately *not* a second dispatch: what
      # actually happens to the click is still
      # `#handle_context_click` -> `#handle_reflow_click` ->
      # `@actions[name]`, exactly as a scripted `click:x:y` reaches it.
      def in_reflow_controls?(px : Int32, py : Int32) : Bool
        return false unless reflow_section_visible?
        # `@panes.context.contains_x?`, not `@context_pane_x` directly
        # (#217) -- same shape as `app_code.cr`'s `#in_extension_controls?`.
        # The y band stays hand-rolled: it clamps to whichever is smaller
        # of the section's own bottom and `content_h`.
        return false unless @panes.context.contains_x?(px)
        # From the header, not the row under it: the chevron on it is this
        # section's own control (#493), and a press there that left the editor
        # first would hide the section it was meant to collapse (plan 285).
        top = context_reflow_top
        bottom = {context_reflow_top + context_reflow_height, content_h}.min
        py >= top && py < bottom
      end

      # --- drawing -------------------------------------------------------

      def draw_reflow_section(x : Int32) : Nil
        top = context_reflow_top
        # Wholly inside the scrolling viewport, both edges (#327). The
        # lists in this column clip per row now; the *control* sections
        # do not, and `#context_band_inside?` carries the argument: a
        # `Button`'s `#hit?` answers for its rectangle and knows nothing
        # about the scissor, so half a button would still take clicks
        # through its clipped half. Scrolling one row further brings the
        # whole section, which is what the scroll bought.
        return unless context_band_inside?(top, context_reflow_height)
        draw_context_row(x, top, reflow_section.header_text, context_section_color,
          CONTEXT_SECTION_FONT_SIZE)
        # **Before `#place_reflow_buttons!`, not after** (#493). Placing
        # is what gives a `Button` its rectangle, and `Button#hit?`
        # answers for that rectangle whether or not anything was drawn
        # into it -- so placing under a closed chevron would leave two
        # invisible controls taking clicks, which is the same failure
        # `#context_band_inside?` above exists to prevent, arriving by a
        # different route.
        return if reflow_section.collapsed?
        place_reflow_buttons!
        draw_reflow_row(@reflow_columns)
        # The number the `-`/`+` pair moves and `Apply` uses. Drawn from
        # `#fill_columns_clamped`, the same reader the fill itself calls,
        # so the column on screen and the column written to the buffer
        # cannot be two different numbers.
        readout_x = @reflow_columns.bounds.x + @reflow_columns.width + REFLOW_GAP
        draw_text("#{@settings.fill_columns_clamped} cols", readout_x,
          top + ROW_HEIGHT + (ROW_HEIGHT - CONTEXT_FONT_SIZE) // 2,
          CONTEXT_FONT_SIZE, context_text_color)
        draw_reflow_row(@reflow_verbs)
      end

      # A label centred by measuring it with the same primitive it is
      # drawn with, not by a guessed half-width -- the call
      # `#draw_rich_toolbar` already makes, for the same reason: the UI
      # font is proportional.
      private def draw_reflow_row(row : RaylibWidgets::ButtonRow) : Nil
        row.buttons.each do |button|
          b = button.bounds
          Raylib.draw_rectangle(b.x, b.y, b.w, b.h, reflow_button_bg_color)
          label_w = measure_text(button.label, REFLOW_FONT_SIZE)
          draw_text(button.label, b.x + (b.w - label_w) // 2,
            b.y + (b.h - REFLOW_FONT_SIZE) // 2, REFLOW_FONT_SIZE,
            button.enabled? ? reflow_button_text_color : reflow_button_disabled_color)
        end
      end

      # --- clicks --------------------------------------------------------

      # A left-click in the REFLOW section: true when it was one of the
      # four buttons, false for anything else so the caller carries on
      # routing.
      #
      # Dispatched through `@actions` by name, the same way the rich-text
      # toolbar, the settings panel and the File menu route their
      # entries, and the `raise` is the same one `app_body.cr` carries:
      # a button naming an action the table does not have is a build
      # error waiting to be a silent no-op.
      def handle_reflow_click(px : Int32, py : Int32) : Bool
        return false unless reflow_section_visible?
        place_reflow_buttons!
        action = @reflow_columns.click(px, py) || @reflow_verbs.click(px, py)
        return false unless action
        unless act = @actions[action]?
          raise "burl: reflow button #{action.inspect} has no matching action"
        end
        act.call
        true
      end

      # --- the two verbs -------------------------------------------------

      # Steps the fill column. `Settings#set_fill_columns!` clamps, so
      # this is a no-op at either end and the button that would have
      # produced it is already disabled -- two guards for one rule,
      # because the *action* is reachable by name from a script that has
      # never looked at a button.
      private def set_fill_columns!(columns : Int32) : Nil
        return if columns == @settings.fill_columns
        @settings.set_fill_columns!(columns)
        @settings.save
      end

      # Reflow the selection, or the paragraph the caret is in.
      #
      # `columns` nil is unwrap, a number is fill -- one method for both,
      # because everything either side of the transform (scope, guard,
      # write-back) is identical and two copies of it would be two places
      # for the undo bookkeeping to drift.
      #
      # ## Scope
      #
      # The selection when there is one, expanded to whole lines: a
      # selection that stops mid-line still means "these lines", because
      # reflowing half a line is not a thing the gesture can mean. A
      # selection ending at column 0 of a row does *not* include that
      # row, which is what every editor does with a downward drag.
      #
      # With no selection it is `Reflow.paragraph_range`, and that is a
      # deliberate reading of the ticket's "the block the caret is in":
      # under ADR-0016 a block is exactly one line, and one line is the
      # single scope for which unwrap provably does nothing.
      #
      # ## One undo step
      #
      # The whole rewrite is one `TextEditor#insert_text` over a
      # selection, which is one `#edit_all` and therefore one entry on
      # the undo stack. Doing it as delete-then-insert would cost two,
      # and Ctrl+Z would put the text back in halves.
      #
      # Identity follows `TextEditor`'s own rules and is worth being
      # explicit about, because ADR-0016 part 3 makes it a merge
      # question: the selection delete joins into the first row, which
      # keeps its block id, and the multi-line insert gives every line it
      # creates a fresh one. So a reflowed paragraph keeps one block and
      # replaces the rest -- which is what a reflow *is*, and is exactly
      # why #158 scopes this to an explicit command and never to
      # something automatic on save.
      def reflow_body!(columns : Int32?) : Nil
        return unless @body_format == "markdown"
        editor = @body_editor
        lines = Array(String).new(editor.line_count) { |i| editor.line(i) }
        span = if range = editor.selection_range
                 from, to = range
                 last = to.row
                 last -= 1 if to.col.zero? && last > from.row
                 # A selection is the one way into this module whose
                 # boundaries the *user* chose, so it is the one that can
                 # start halfway down a fenced block -- which
                 # `Reflow.snap_to_fences` widens rather than accepts,
                 # because code with no opener above it parses as prose
                 # and joining it is data loss, not a formatting change.
                 Reflow.snap_to_fences(lines, from.row, last)
               else
                 Reflow.paragraph_range(lines, editor.cursor.row)
               end
        first = span.begin
        last = span.end
        source = (first..last).map { |row| editor.line(row) }.join('\n')
        replacement = columns ? Reflow.fill(source, columns) : Reflow.unwrap(source)
        return if replacement == source

        text_before = body_text
        editor.move_to(RaylibWidgets::TextEditor::Pos.new(first, 0))
        editor.move_to(RaylibWidgets::TextEditor::Pos.new(last, editor.line(last).size),
          extending: true)
        editor.insert_text(replacement)
        # `#sync_rich_spans!` and `@body_autosaver.edited` here rather
        # than left to `#update_edit_body`'s own before/after compare,
        # for the reason `#insert_link_at_caret!` states next door: this
        # click's frame returned before reaching it. Spans are character
        # offsets into the body, and a note that was richtext once still
        # carries them (see `#flush_body!`), so a rewrite that did not
        # remap them would move every styled run in the note.
        sync_rich_spans!(text_before, body_text)
        @body_autosaver.edited
        # The caret has landed at the end of the rewritten run, which a
        # fill can have pushed off the bottom of the pane.
        @body_scroll.follow!
      end
    end
  end
end
