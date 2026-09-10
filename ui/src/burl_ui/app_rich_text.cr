require "raylib-widgets/button"
require "raylib-widgets/body_memo"
require "./app"
require "./app_structured_view"
require "./body_display"
require "./rich_text"

module Burl
  module UI
    # The raylib half of the rich-text item: the editing toolbar, the
    # bridge between `TextEditor`'s `{row, col}` world and `RichText`'s
    # character offsets, and the two renderers that turn spans into
    # colours.
    #
    # Its own file, reopening `App`, for the reason
    # `app_context_menu.cr` gives for being one: state, update and draw
    # here are all about one feature nothing else touches, and splitting
    # them across `app.cr`/`app_draw.cr` by *kind* would scatter three
    # halves of one thing through two thousand lines of unrelated code.
    # What deliberately stays in `app.cr` is only what has to: the two
    # instance variables (Crystal rejects indirect initialization), and
    # the three call sites that hang off methods living there --
    # `#sync_body_to_selection!` loads the spans, `#flush_body!` writes
    # them, `#update_edit_body` re-maps them.
    #
    # Nothing here parses, merges or shifts anything itself. Every one
    # of those is `rich_text.cr`, which has never heard of raylib and is
    # specced exhaustively without a window; this file is the part that
    # knows what a pixel is.
    class App
      # --- the toolbar ------------------------------------------------
      #
      # Hand-rolled rather than a `PopupMenu` (the settings and File
      # panels): that is a *floating* surface that takes over input until
      # dismissed, and this is the opposite -- a strip that is simply
      # part of the body pane while a richtext note is being edited, with
      # the caret staying in the text the whole time.

      # A swatch's colour, as `RichText::Span` stores one: three bytes,
      # no alpha, no `Raylib::Color`. The same division `rich_text.cr`'s
      # own comment draws -- the model deals in bytes, and turning them
      # into something raylib can draw is this file's job (`#rich_color`).
      #
      # These two are raylib's own `RED` and `BLUE` by value, so a
      # swatch button and the text it produces are visibly the same
      # colour without the model having to import a palette.
      RICH_RED  = {230_u8, 41_u8, 55_u8}
      RICH_BLUE = {0_u8, 121_u8, 241_u8}

      # `@rich_spans` projected onto the text as drawn -- ticket #62's
      # half of the coordinate story, memoised on `body_memo.cr`'s terms
      # (see `#rich_display_spans`, which is the whole of its use).
      #
      # Declared here rather than in `app.cr` beside `@rich_spans`
      # because, unlike that one, it can be: an ivar with a class-body
      # initializer needs no line in `initialize`, which is the only
      # thing that forced the other two next door.
      @rich_display_memo = RaylibWidgets::BodyMemo(Array(RichText::Span), Array(RichText::Span)).new

      # Which toolbar actions draw as a colour swatch instead of a
      # label, and in what colour -- ticket #159's one genuinely awkward
      # requirement, decided on the burl side.
      #
      # This used to be a `swatch` field on a `ToolbarButton` record
      # private to this file. `RaylibWidgets::Button` deliberately has
      # no such field (see its header): a swatch is a *palette* fact,
      # this shard has no palette and no raylib types, and adding an RGB
      # triple to it to serve one toolbar would be the first crack in
      # the property that makes every widget there specable with no GPU.
      #
      # Keyed by action name because that is already a unique key -- it
      # is a dispatch key into `App#build_actions`, so two buttons
      # sharing one is a bug the action table would catch first. A
      # button whose action is not in here draws its label; a button
      # whose action is draws this colour and its (empty) label is never
      # measured. Exactly the old record's two cases, with the colour on
      # the side of the boundary that owns colours.
      RICH_TOOLBAR_SWATCHES = {
        "rich-color-red"  => RICH_RED,
        "rich-color-blue" => RICH_BLUE,
      }

      # The strip is exactly one `ROW_HEIGHT` tall so that the body text
      # beneath it stays on the same 22px grid every other pane here
      # draws on -- `#body_text_top` shifts the whole pane down by one
      # row rather than by some toolbar-specific number of pixels, which
      # is what keeps the caret, the click hit-test and the scrollbar
      # arithmetic from each needing a special case.
      RICH_TOOLBAR_H     = ROW_HEIGHT
      RICH_TOOLBAR_BTN_W = 22
      RICH_TOOLBAR_BTN_H = ROW_HEIGHT - 4
      RICH_TOOLBAR_GAP   = 4
      # Filled, not outlined. `draw_rectangle_lines` is exactly the thin
      # primitive HANDOFF.md records as rasterising ~122 pixels
      # differently between hardware GL and llvmpipe; a filled rectangle
      # is byte-identical on both, so the goldens for this stay
      # meaningful under either renderer rather than only the one they
      # were recorded on.
      RICH_TOOLBAR_BG = Raylib::LIGHTGRAY

      # Whether the toolbar's row is *reserved* in the body pane's
      # layout -- true for any richtext note, in either mode.
      #
      # Deliberately **not** the same condition as
      # `#rich_toolbar_visible?` below, and the difference is a real bug
      # rather than a nicety. Reserving the row only while the strip is
      # drawn means the body's first line moves down 22px at the exact
      # instant a click hands the caret to the editor -- and a mouse
      # button stays down for many frames after that press, every one of
      # which re-resolves the pointer to a position (`#update_edit_body`
      # treats a held button as a selection drag). So the press lands on
      # the line the user aimed at and the very next frame drags the
      # caret one line above it.
      #
      # Found by clicking into the third line of a richtext note in the
      # running app and watching the caret arrive on the blank line
      # above it. Invisible to every render scenario twice over: scripted
      # clicks are a single frame with no hold, and they land on the
      # first line, which is the one row where the two layouts agree.
      #
      # The fix is that the layout simply never moves. A richtext note's
      # text sits one row down whether it is being read or edited, and
      # the strip above it is either the toolbar or empty. Text that
      # stays put when you click into it is the better behaviour anyway.
      def rich_toolbar_reserved? : Bool
        @body_format == "richtext"
      end

      # Whether the toolbar is actually drawn this frame. `EditBody`
      # because the strip is an editing control and the read-only view
      # of a note should be the note; `"richtext"` because bolding a
      # markdown note's source would produce styling its own format
      # can't represent and `#flush_body!` deliberately won't store.
      def rich_toolbar_visible? : Bool
        editing_body? && rich_toolbar_reserved?
      end

      # Where the body pane's first line of text starts.
      #
      # Every consumer of this goes through this one method --
      # `app_draw.cr`'s two draw loops and `App#body_position_at`'s
      # click resolution -- for the same reason `#measure_text` is one
      # method: an origin that drawing and hit-testing each computed for
      # themselves is the cursor-misalignment bug this codebase already
      # had to find by hand once, rotated ninety degrees.
      def body_text_top : Int32
        TEXT_TOP + (rich_toolbar_reserved? ? RICH_TOOLBAR_H : 0) +
          virtual_header_rows * ROW_HEIGHT
      end

      # How many body rows fit once the toolbar's row has been taken.
      # Read by the virtualised draw loops *and* by `Scrollbar#update`,
      # so a body long enough to scroll doesn't scroll one row further
      # than it can show.
      def body_visible_rows : Int32
        {@visible_rows - (rich_toolbar_reserved? ? 1 : 0) - virtual_header_rows, 1}.max
      end

      # Bold, italic, and two colours. A deliberately small fixed set:
      # this item's scope is the mechanism, and every additional button
      # is another `@actions` entry and another golden, not another
      # design decision.
      #
      # There is no "remove formatting" button, and that is the visible
      # face of `RichText.apply`'s stated v1 gap -- `nil` there already
      # means "leave this attribute alone", so clearing needs a second
      # verb rather than a second button.
      #
      # Built once, not rebuilt per frame: a `Button` carries state (see
      # `RaylibWidgets::Button`), and a strip rebuilt every access would
      # be a strip that could never hold any. The *geometry* is still
      # recomputed on every access -- see `#rich_toolbar`.
      #
      # An ivar with a class-body initializer, so it needs no line in
      # `App#initialize`; the same allowance `@rich_display_memo` above
      # takes, and for the same reason.
      @rich_toolbar = RaylibWidgets::ButtonRow.new(
        [
          RaylibWidgets::Button.new("B", "rich-bold", width: RICH_TOOLBAR_BTN_W),
          RaylibWidgets::Button.new("I", "rich-italic", width: RICH_TOOLBAR_BTN_W),
          RaylibWidgets::Button.new("", "rich-color-red", width: RICH_TOOLBAR_BTN_W),
          RaylibWidgets::Button.new("", "rich-color-blue", width: RICH_TOOLBAR_BTN_W),
        ],
        gap: RICH_TOOLBAR_GAP,
        height: RICH_TOOLBAR_BTN_H)

      # The strip, placed. Laid out left to right from the body pane's
      # own left edge and aligned to `TEXT_TOP - 2`, which is where every
      # row band in the app starts -- the identical arithmetic the
      # `#rich_toolbar_bounds_for` this replaced did per index
      # (`x = @body_pane_x + i * (w + gap)`), now done once by
      # `ButtonRow#place`.
      #
      # Placed on every access rather than once per frame in `#update`,
      # which is not an optimisation question but a correctness one:
      # `#run_script` replays `click:x:y` steps *before the first frame
      # has ever been drawn*, so a rectangle written down by a draw (or
      # by an update the script has not reached) is a rectangle a
      # scripted click would resolve against as `0,0,0,0`. Four
      # assignments, from `@body_pane_x`, which is the only input.
      def rich_toolbar : RaylibWidgets::ButtonRow
        @rich_toolbar.place(@body_pane_x, TEXT_TOP - 2)
        @rich_toolbar
      end

      # The button under (`px`, `py`), or nil -- including nil whenever
      # the toolbar isn't drawn, so a caller never has to check both.
      def rich_toolbar_button_at(px : Int32, py : Int32) : RaylibWidgets::Button?
        return nil unless rich_toolbar_visible?
        rich_toolbar.button_at(px, py)
      end

      # --- spans <-> the editor ---------------------------------------

      # Folds a style over the body editor's current selection.
      #
      # A no-op with no selection rather than styling the whole note or
      # the word under the caret: pressing B with nothing selected is
      # far more often a misfire than a request, and a v1 with no way to
      # clear formatting (see `RichText.apply`) should not have an easy
      # way to apply it to everything by accident.
      #
      # The *primary* cursor's selection (`#selection_range`), not all
      # of them. Multi-cursor styling would be a genuine feature rather
      # than a free one -- `RichText.apply` takes one range -- and
      # `rich_text.cr` already records multi-cursor as this feature's
      # known-coarse corner.
      def rich_apply_to_selection(bold : Bool? = nil, italic : Bool? = nil,
                                  color : Tuple(UInt8, UInt8, UInt8)? = nil) : Nil
        return unless @body_format == "richtext"
        return unless range = @body_editor.selection_range
        from = body_offset_of(range[0])
        to = body_offset_of(range[1])
        @rich_spans = RichText.apply(@rich_spans, from, to, bold, italic, color)
        # Styling *is* an edit, even though not one character changed.
        # Without this the new span sits in memory with nothing marking
        # it dirty, and a user who bolds a word and quits loses it --
        # the debounced flush is what writes `rich_spans`, and it only
        # runs for a body the autosaver was told about.
        @body_autosaver.edited
      end

      # Re-maps every span after the body text changed from `before` to
      # `after`.
      #
      # `TextEditor` does not hand its caller an edit descriptor -- its
      # `EditSpan` is `private` and exists only for its own multi-cursor
      # bookkeeping -- so the change is recovered by comparing the two
      # buffers (`RichText.diff`, which trims the common prefix and
      # suffix). Checked against the widget's real API rather than
      # assumed: nothing public reports where an edit landed, and adding
      # something that did would mean teaching a shard with no
      # dependencies about a consumer's needs.
      #
      # Returning early on an empty span list is not just a fast path.
      # It means a plain, markdown or todo.txt note -- every note that
      # has never been styled -- pays nothing at all for this feature
      # beyond one `Array#empty?` per keystroke.
      # **`@rich_row_shifts` wins when it is set** (#187). It is the one
      # edit this before/after compare cannot describe, and it is left
      # here rather than applied at the edit for a reason worth stating:
      # this method is called from *two* places — the end of
      # `#update_edit_body`, and `#run_script` after every scripted step
      # — and neither of them knows what the edit was. An indent that
      # re-mapped the spans itself would then have them re-mapped a
      # second time, by whichever of those two ran next, against a diff
      # that describes the very edit already accounted for. So the
      # *description* travels and the mapping stays in one place.
      #
      # Consumed rather than merely read: the description belongs to one
      # edit, and a leftover would be applied to the next one. Cleared
      # before the empty-span early return for exactly that reason.
      def sync_rich_spans!(before : String, after : String) : Nil
        pending = @rich_row_shifts
        @rich_row_shifts = nil
        return if @rich_spans.empty?
        if pending
          shift_rich_spans_by_row!(pending[0], pending[1])
          return
        end
        edit_start, removed, inserted = RichText.diff(before, after)
        @rich_spans = RichText.shift(@rich_spans, edit_start, removed, inserted)
      end

      # The remap for an edit that changed several lines at once, each
      # at its own start (#187's Tab and Shift+Tab over a selection).
      #
      # `RichText.diff` trims a common prefix and a common suffix and
      # reports the single region between them. That is exact for one
      # insertion point and wrong for many: indenting three lines leaves
      # the first indent as the earliest difference and the last line's
      # tail as the latest, so the "region" is the whole selection --
      # and `RichText.shift` collapses every span *inside* a replaced
      # region onto its edges. The decoration would come off the words
      # it was on, which is precisely what #187 predicted and the reason
      # `TextEditor#indent_lines` reports `{row, delta}` per line rather
      # than trusting a before/after compare to recover it.
      #
      # `changed` is what those two methods return: ascending rows, each
      # with the characters its line gained (positive) or lost
      # (negative). `before` is the body text as it stood *before* the
      # edit, and it is what the row offsets are computed from -- every
      # cut is stated in the original coordinates, and the rows are
      # applied **descending** so that no not-yet-applied offset is
      # invalidated by an earlier one. That is `#rich_display_spans`'
      # rule for its own list of cuts, for the identical reason.
      private def shift_rich_spans_by_row!(changed : Array({Int32, Int32}), before : String) : Nil
        return if @rich_spans.empty? || changed.empty?
        # Line starts as character offsets, counted the way
        # `#body_offset_of` counts: every preceding line's length plus
        # one for the newline that joins them. `split('\n')` rather than
        # `each_line` because that is exactly how `TextEditor` splits a
        # buffer, newline-terminated or not.
        starts = [] of Int32
        offset = 0
        before.split('\n').each do |line|
          starts << offset
          offset += line.size + 1
        end
        changed.reverse_each do |(row, delta)|
          next unless at = starts[row]?
          if delta > 0
            @rich_spans = RichText.shift(@rich_spans, at, 0, delta)
          else
            @rich_spans = RichText.shift(@rich_spans, at, -delta, 0)
          end
        end
      end

      # A `TextEditor::Pos` as the character offset `RichText` counts
      # in: every preceding line's length, plus one for each newline
      # that joins them, plus the column.
      #
      # `String#size` is characters in Crystal, and `TextEditor` counts
      # `col` in characters too, so this is exact for multi-byte text
      # without a byte/char conversion anywhere -- the same unit
      # `RichText.diff` deliberately works in.
      #
      # Computed here rather than added to `TextEditor` because the
      # widget has no use for it: its whole model is `{row, col}`, and a
      # flat offset is a thing only this consumer wants.
      #
      # `editor` defaults to the real buffer, which is what every caller
      # counting *stored* offsets wants (a selection about to be styled,
      # a link about to be followed). The parameter exists for the one
      # caller that is asking the other question -- `#rich_segment_runs`,
      # whose wrapped line is a slice of the **drawn** buffer since
      # ticket #62 and whose columns therefore count the text with the
      # ids gone. Same arithmetic, different text; two copies of it is
      # the shape of bug this file's neighbours keep recording.
      def body_offset_of(pos : RaylibWidgets::TextEditor::Pos,
                         editor : RaylibWidgets::TextEditor = @body_editor) : Int32
        offset = 0
        row = 0
        while row < pos.row && row < editor.line_count
          offset += editor.line(row).size + 1
          row += 1
        end
        offset + pos.col
      end

      # --- hiding the id in a richtext note (ticket #62) --------------
      #
      # #42 elides the `::<32 hex>` half of a bound link everywhere the
      # body is drawn, and exempted richtext, because this format is the
      # one whose colours are *offsets into the very text being
      # remapped*. What follows is the missing half: the same deletion,
      # applied to the spans as well as to the characters, for display
      # only.
      #
      # **The stored spans never move.** `@rich_spans` is what
      # `#flush_body!` serialises into `notes.rich_spans`, and it goes on
      # counting the real body, id characters included, exactly as
      # `body_offset_of` and `WikiLinks` do. Only `#rich_display_spans`
      # -- a derived, memoised, throwaway list -- counts drawn columns,
      # and only the two renderers ever see it. That is the same
      # containment `body_display.cr` states for positions, one
      # coordinate system further in.

      # The hidden runs of the whole body, as `{at, size}` in body
      # character offsets rather than per-line columns.
      #
      # Lifted from `#body_hidden_runs` (the memoised per-line answer)
      # rather than re-scanned, so "what is hidden" has one source. The
      # `+ 1` per line is the newline `TextEditor`'s line array does not
      # hold and `RichText`'s offsets do -- the same accounting
      # `#body_offset_of` above makes, for the same reason.
      #
      # Ascending and non-overlapping by construction: `BodyDisplay.runs`
      # returns each line's runs in order, `WikiLinks` refuses to let a
      # link span a newline, and the lines are walked in order.
      private def rich_hidden_cuts : Array({Int32, Int32})
        cuts = [] of {Int32, Int32}
        base = 0
        body_hidden_runs.each_with_index do |runs, row|
          runs.each { |(at, size)| cuts << {base + at, size} }
          base += @body_editor.line(row).size + 1
        end
        cuts
      end

      # `@rich_spans` re-based onto the drawn text, memoised.
      #
      # Memoised for the reason every other per-frame derivation in this
      # pane is (tickets #33/#34): both renderers ask per *line*, and
      # folding a deletion over the span list once per line of a note
      # with several links is real work repeated sixty times a second
      # for an answer that did not change.
      #
      # The key is `@rich_spans` itself, compared by value -- `Span` is
      # a record and nothing in the app mutates the list in place, it is
      # only ever replaced (`RichText.apply`, `RichText.shift`), so a
      # value compare of a handful of records is both cheap and exact.
      # The buffer half of the key is `BodyMemo`'s own line-identity
      # check, which is what covers the cuts moving.
      private def rich_display_spans : Array(RichText::Span)
        @rich_display_memo.get(@body_editor, @rich_spans) do
          RichText.hide(@rich_spans, rich_hidden_cuts)
        end
      end

      # --- rendering --------------------------------------------------

      # **This view has no palette of its own**, and that is the whole
      # statement. Bold and italic here are `Palette.strong` and
      # `Palette.emphasis` -- markdown's `**strong**` and `*emphasis*`
      # colours, one name shared and not two names that happen to
      # agree -- so a user who has seen one of burl's rendered formats
      # has already learnt this one. Plain runs are `Palette.text` for
      # the same reason.
      #
      # Until #163 these were `RT_TEXT`/`RT_BOLD`/`RT_ITALIC`, three
      # aliases whose only content was "the same as markdown's". Once
      # the markdown constants stopped being markdown's and became
      # roles, the aliases were a third name for a thing that already
      # had one, so they went; this note is what they were carrying.
      #
      # **Bold and italic are colours here, not weights** -- and for
      # bold that is now an inconsistency rather than a constraint.
      # `Fonts.load` once rasterised one regular atlas and there was no
      # bold face to draw with; **ticket #64 changed that and this did
      # not follow**, so markdown's `**strong**` is genuinely bold while
      # this toolbar's B button still only recolours. Filed rather than
      # left as a surprise: it is a one-line change plus the same
      # `bold:` argument threaded through `#rich_segment_runs` and
      # `#richtext_lines`, and it moves every richtext golden, which is
      # why it was not smuggled into #64's commit.
      #
      # Italic has no face to follow at all -- there is no oblique atlas
      # and raylib does no synthetic slanting -- which is its own filed
      # ticket, and the reason `Palette.emphasis` is a colour in every
      # view rather than a slant in any of them.

      # What one run is drawn in. An explicit colour always wins -- the
      # user asked for that exact colour and nothing else in the model
      # outranks that.
      #
      # Italic beats bold when a run is both, which is the one arbitrary
      # call here and is made to match what `app_draw.cr`'s markdown
      # renderer already does with `**bold *and italic***`: the inner
      # run's colour replaces the outer's. So bold-italic reads as
      # italic. While both are colours there is no third thing it could
      # honestly read as, and inventing a fourth colour for it would
      # claim a distinction the rest of the app doesn't make. (If bold
      # ever takes the face #64 added, this stops being arbitrary on its
      # own: bold-italic would be the italic colour in the bold atlas,
      # which is the one combination two channels can express and one
      # cannot.)
      def rich_color(span : RichText::Span?) : Raylib::Color
        return Palette.text unless span
        if c = span.color
          Raylib::Color.new(r: c[0], g: c[1], b: c[2], a: 255_u8)
        elsif span.italic
          Palette.emphasis
        elsif span.bold
          Palette.strong
        else
          Palette.text
        end
      end

      # `{from, to, colour}` runs covering one soft-wrapped segment
      # completely, in segment-local columns -- the *editing* view's
      # styling, drawn straight over the source the user is typing.
      #
      # Showing spans while editing rather than only in the read-only
      # view is not decoration: with no markers in the text, an unstyled
      # editing view would make the B button look broken. Pressing it
      # would change nothing visible until the caret left the note.
      #
      # Complete coverage, gaps included, because the draw loop walks
      # these instead of the string -- the same contract `#token_runs`
      # next door keeps, and `RichText.runs` guarantees it.
      #
      # Both halves of this are *display* coordinates since ticket #62:
      # `wl` is a wrapped segment of `#body_layout`, the buffer with the
      # ids taken out, so the offset is counted in that same text and
      # the spans are `#rich_display_spans` rather than the stored ones.
      # Mixing the two -- real offsets against drawn columns -- would put
      # every colour 34 characters to the right of the words it belongs
      # to on any line after a bound link.
      def rich_segment_runs(wl : RaylibWidgets::TextEditor::WrappedLine) : Array({Int32, Int32, Raylib::Color})
        layout = body_layout
        base = body_offset_of(RaylibWidgets::TextEditor::Pos.new(wl.logical_row, wl.start_col), layout)
        line_spans = RichText.slice(rich_display_spans, base, base + wl.text.size)
        RichText.runs(line_spans, wl.text.size).map do |(from, to, span)|
          {from, to, rich_color(span)}
        end
      end

      # A whole richtext body laid out for the read-only view, as the
      # very same `StyledLine`/`StyledSpan` records markdown and todo.txt
      # already produce -- so this flows through `#draw_structured`'s
      # virtualised drawing and word wrap untouched rather than
      # reinventing either.
      #
      # Line by line, not over the whole buffer at once, and that is the
      # substance of this method: `#wrapped_spans` breaks on *any*
      # whitespace, so handing it a body containing newlines would
      # silently reflow the whole note into one paragraph. Slicing the
      # spans per line (`RichText.slice`) is what keeps a run that
      # straddles a newline styling its share of both lines.
      #
      # An empty body returns nothing at all, which makes
      # `#draw_body_pane` fall through to the plain path -- the same
      # thing `#markdown_lines` does with one, and for the same reason:
      # the render harness asserts every declared body region reports at
      # least one wrapped line.
      #
      # `source` is the note's real body, and every line of it is passed
      # through `BodyDisplay.visible` on the way in (ticket #62) so that
      # this view hides a bound link's id exactly as the editing view
      # does. The runs come from `#body_hidden_runs`, the same memoised
      # answer the editing view's layout is built from, and the spans
      # from `#rich_display_spans`, which was folded across those very
      # runs -- so the text, the columns and the colours are three views
      # of one deletion rather than three chances to disagree.
      def richtext_lines(source : String) : Array(StyledLine)
        lines = [] of StyledLine
        return lines if source.empty?
        size = @settings.font_size
        hidden = body_hidden_runs
        # Not `spans`: that name is taken four lines down by the
        # `StyledSpan` list, and Crystal unions a local across every
        # assignment in a method -- the same trap `rules.cr` records
        # having been caught by, and it would make this an
        # `Array(RichText::Span) | Array(StyledSpan)` that stops
        # compiling rather than silently misbehaving.
        display_spans = rich_display_spans
        base = 0
        source.split('\n').each_with_index do |raw, row|
          line = BodyDisplay.visible(raw, hidden[row]? || BodyDisplay::NONE)
          before_count = lines.size
          unless line.empty?
            line_spans = RichText.slice(display_spans, base, base + line.size)
            links = rich_link_ranges(raw, hidden[row]? || BodyDisplay::NONE)
            spans = [] of StyledSpan
            RichText.runs(line_spans, line.size).each do |(from, to, span)|
              append_rich_run(spans, line, from, to, rich_color(span), size, links)
            end
            append_wrapped(lines, spans, 0)
          end
          # A blank line -- or one of nothing but spaces, which
          # `#wrapped_spans` legitimately lays out to no lines at all --
          # still occupies a row. Without this a note's paragraph breaks
          # would collapse on the way from the editor to the view, and
          # the two would disagree about how long the note is.
          lines << StyledLine.new([] of StyledSpan, 0) if lines.size == before_count
          # `line`, not `raw`, and +1 for the newline `split` consumed:
          # `display_spans` counts the *drawn* body, which is these
          # visible lines joined by the newlines the deletion left alone.
          base += line.size + 1
        end
        lines
      end

      # Where each `[[wikilink]]` on one body line sits *in the drawn
      # line*, with the `Ref` that names its target (ticket #77).
      #
      # ## Extracted from `raw`, mapped afterwards
      #
      # The scan is over the **buffer** line, ids and all, and only then
      # translated into drawn columns through `BodyDisplay.visible_col`.
      # Scanning the visible line instead would be one line shorter and
      # would quietly undo ticket #42: `BodyDisplay.visible` has already
      # deleted the `::<32 hex>`, so every ref recovered from it would be
      # *unbound*, and an unbound ref resolves by title. That is exactly
      # the fall-back #57 refused to add, for exactly the reason it gave
      # -- a renamed note would take a link that never named it, while
      # looking entirely correct.
      #
      # `BodyDisplay` is the only thing that knows the two coordinate
      # systems, which is why the translation is borrowed from it rather
      # than re-derived here. Its own comment states the invariant this
      # depends on: the buffer stays the coordinate system, and drawing
      # is what passes through the mapping.
      private def rich_link_ranges(raw : String,
                                   runs : Array(BodyDisplay::Run)) : Array({Int32, Int32, Burl::WikiLinks::Ref})
        found = [] of {Int32, Int32, Burl::WikiLinks::Ref}
        return found unless raw.includes?(Burl::WikiLinks::OPEN)
        Burl::WikiLinks.extract(raw).each do |ref|
          from = BodyDisplay.visible_col(runs, ref.start)
          to = BodyDisplay.visible_col(runs, ref.end_index)
          # A zero-width range cannot be drawn and would stall
          # `#append_rich_run`'s scan, which advances by the piece it
          # just emitted. Unreachable for a real link -- `[[a]]` is five
          # columns and only the id is ever hidden -- and cheap to
          # refuse rather than to reason about.
          found << {from, to, ref} if to > from
        end
        found
      end

      # One rich-text colour run, cut at the link boundaries crossing it
      # and appended as `StyledSpan`s (ticket #77).
      #
      # ## The link keeps the user's colour, and gains an underline
      #
      # This is the decision the ticket was actually blocked on. A
      # richtext body's colours are the user's: drawing a link in
      # `Palette.link` would silently overrule a swatch somebody applied to
      # those very characters, and burl has no rule for which of the two
      # colour systems wins -- inventing one here would be deciding a
      # much larger question in order to draw an underline's worth of
      # information.
      #
      # So the link is said in a channel the user does not own. The
      # underline costs no colour, needs no precedence rule, and is the
      # one link signal a reader recognises without being told. The
      # ticket ruled it out because underlining meant `draw_line`, which
      # HANDOFF records as rasterising differently between hardware GL
      # and llvmpipe and so would cost the goldens -- that is no longer
      # true: #86's strikethrough established a 1px `draw_rectangle`
      # over a span's own placed width, and an underline is the same
      # rule three pixels lower.
      #
      # The whole literal is underlined, brackets included, matching
      # what markdown colours (`#append_text_with_links`) rather than
      # inventing a second idea of where a link starts.
      #
      # A **dangling** richtext link is not distinguished, and that is
      # the honest limit of this: markdown says it in
      # `Palette.link_dangling`, which is a colour, and a colour is the
      # one thing this view has already decided it may not spend.
      private def append_rich_run(spans : Array(StyledSpan), line : String,
                                  from : Int32, to : Int32,
                                  color : Raylib::Color, size : Int32,
                                  links : Array({Int32, Int32, Burl::WikiLinks::Ref})) : Nil
        rich_link_pieces(from, to, links).each do |(piece_from, piece_to, ref)|
          spans << StyledSpan.new(line[piece_from...piece_to], color, size, ref,
            underline: !ref.nil?)
        end
      end

      # `[from, to)` cut at every link boundary crossing it, each piece
      # carrying the `Ref` covering it or nil.
      #
      # One splitter for both of richtext's views (ticket #77). The
      # read-only view turns each piece into a `StyledSpan`; the editing
      # view turns each into a coloured run with a `:link` kind. They
      # are different records drawn by different code, but "where does
      # this run stop being a link" is one question, and two copies of
      # this loop is how the two views would start disagreeing about a
      # link that straddles a wrap.
      #
      # `links` is ascending and non-overlapping -- `WikiLinks` cannot
      # nest one link inside another -- so "the one covering `at`" and
      # "the next one after `at`" are the only two questions, and every
      # piece ends on a boundary. The scan advances by the piece it just
      # emitted, which is why `#rich_link_ranges` refuses a zero-width
      # range: one would leave `at` where it was.
      private def rich_link_pieces(from : Int32, to : Int32,
                                   links : Array({Int32, Int32, Burl::WikiLinks::Ref})) : Array({Int32, Int32, Burl::WikiLinks::Ref?})
        pieces = [] of {Int32, Int32, Burl::WikiLinks::Ref?}
        at = from
        while at < to
          covering = links.find { |(ls, le, _)| at >= ls && at < le }
          if covering
            stop = {covering[1], to}.min
            pieces << {at, stop, covering[2].as(Burl::WikiLinks::Ref?)}
          else
            following = links.find { |(ls, _, _)| ls > at }
            stop = following ? {following[0], to}.min : to
            pieces << {at, stop, nil.as(Burl::WikiLinks::Ref?)}
          end
          at = stop
        end
        pieces
      end

      # `#rich_segment_runs` with the link runs marked, for the *editing*
      # view (ticket #77).
      #
      # The fourth element is the `kind` the plain path's tokeniser
      # supplies and a rich body has never had: `rich` bodies skip the
      # tokeniser entirely, because a stray `*` in one is a literal
      # asterisk and not emphasis. That was right about `*`, and wrong
      # about `[[`: a wikilink in a richtext note is as real as in any
      # other format -- it is in LINKS OUT, it is followable with
      # Ctrl+Enter -- and it was the one kind of run this view dropped.
      #
      # Only `:link` is ever produced here. The colours stay whatever
      # `rich_spans` says, which is the same decision the read-only half
      # makes and for the same reason: they are the user's.
      #
      # Columns are `wl.text`'s, so the ranges are shifted by
      # `wl.start_col` -- both are *display* columns (see
      # `#rich_segment_runs` on why that matters and what mixing them
      # would cost).
      def rich_segment_link_runs(wl : RaylibWidgets::TextEditor::WrappedLine) : Array({Int32, Int32, Raylib::Color, Symbol?})
        base = rich_segment_runs(wl)
        links = rich_link_ranges(@body_editor.line(wl.logical_row),
          body_hidden_runs[wl.logical_row]? || BodyDisplay::NONE)
        if links.empty?
          return base.map { |(from, to, color)| {from, to, color, nil.as(Symbol?)} }
        end
        shifted = links.map do |(from, to, ref)|
          {from - wl.start_col, to - wl.start_col, ref}
        end
        runs = [] of {Int32, Int32, Raylib::Color, Symbol?}
        base.each do |(from, to, color)|
          rich_link_pieces(from, to, shifted).each do |(piece_from, piece_to, ref)|
            runs << {piece_from, piece_to, color, (ref ? :link : nil).as(Symbol?)}
          end
        end
        runs
      end

      # The strip itself. Drawn after the body's text rather than before
      # it so that a long first line can never paint over a button --
      # nothing here clips, and z-order is the cheapest way to be sure.
      def draw_rich_toolbar : Nil
        rich_toolbar.buttons.each do |button|
          b = button.bounds
          x, y, w, h = b.x, b.y, b.w, b.h
          if swatch = RICH_TOOLBAR_SWATCHES[button.action]?
            Raylib.draw_rectangle(x, y, w, h,
              Raylib::Color.new(r: swatch[0], g: swatch[1], b: swatch[2], a: 255_u8))
          else
            Raylib.draw_rectangle(x, y, w, h, RICH_TOOLBAR_BG)
            # Centred by measuring the label with the same primitive it
            # is drawn with, not by a guessed half-width -- `MENU_FONT_SIZE`
            # is the app's other fixed chrome size (the popup menus'),
            # deliberately not `@settings.font_size`: a button 22px wide
            # cannot grow with the document's font.
            label_w = measure_text(button.label, MENU_FONT_SIZE)
            draw_text(button.label, x + (w - label_w) // 2, y + 1, MENU_FONT_SIZE, Raylib::BLACK)
          end
        end
      end
    end
  end
end
