require "raylib-widgets/button"
require "raylib-widgets/body_memo"
require "./app"
require "./app_structured_view"
require "./body_display"
require "./rich_text"
require "./rich_style_state"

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
    @[Part("window")]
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
      private def rich_toolbar_bg_color : Raylib::Color
        Chrome.control
      end

      # The lit bar under a toggled toolbar button, and its height. Black
      # rather than an accent: it has to read against `LIGHTGRAY` on the
      # letter buttons and against a saturated red or blue on the
      # swatches, and black is the only one of the palette that does both.
      private def rich_toolbar_bar_color : Raylib::Color
        Chrome.ink
      end

      RICH_TOOLBAR_BAR_H = 2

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
      # Every consumer of this goes through this one method -- 28 reader
      # sites across 11 files, counted rather than remembered -- for the
      # same reason `#measure_text` is one method: an origin that
      # drawing and hit-testing each computed for themselves is the
      # cursor-misalignment bug this codebase already had to find by
      # hand once, rotated ninety degrees.
      #
      # ## It is a CHAIN, and that is what stops a fourth block needing
      # a fourth edit here
      #
      # Each block above the text starts where the previous one ended,
      # and this is the end of the chain:
      #
      #   TEXT_TOP
      #     + the richtext toolbar's reserved strip
      #     + the virtual note's header          = #guidance_section_top
      #     + #525's guidance section            = #body_text_top
      #
      # So a block's height enters here through its own `_top`, and
      # there is exactly one place that could be wrong. The failure this
      # shape exists to prevent is a draw site writing
      # `y = ... + body_text_top + guidance_h`, which is two sources
      # wearing the single source's name -- and it is checkable by grep
      # rather than by judgement: this stays the only definition and no
      # `+ guidance_section_` appears at any draw or hit-test site.
      #
      # ## Three of those readers run the arithmetic BACKWARDS
      #
      # `app_body.cr:2438`, `app_matrix.cr:1055-57` and
      # `app_results.cr:344-46` turn a screen y back into a row. A wrong
      # origin there is not a visible misdraw -- it is a click landing
      # on the wrong line, which gets debugged as an editor defect by
      # somebody who never touched this file.
      #
      # ## And one reader SUBTRACTS it, which reads as the biggest risk
      # and is the smallest
      #
      # `app_images.cr:471` computes `hidden = body_text_top - top` to
      # sample only the part of a part-scrolled image still inside the
      # pane. Two readers (a coordinator and a review seat) both had it
      # as the site most likely to break, in the opposite direction from
      # every other one. It cannot move at all, and the derivation is
      # two lines: `app_structured_view.cr:545` places every span at
      # `(i - offset) * ROW_HEIGHT + body_text_top`, so
      #
      #   hidden = body_text_top - ((i - offset) * ROW_HEIGHT
      #                             + body_text_top + box.dy)
      #          = -((i - offset) * ROW_HEIGHT + box.dy)
      #
      # `body_text_top` is not in the result. That site consumes the
      # DISTANCE between a span and the origin, and both endpoints are
      # anchored to it. What would break it is spans placing from
      # something other than this method.
      def body_text_top : Int32
        guidance_section_top + guidance_section_rows * ROW_HEIGHT
      end

      # How many body rows fit once everything above the text has been
      # taken.
      # Read by the virtualised draw loops *and* by `Scrollbar#update`,
      # so a body long enough to scroll doesn't scroll one row further
      # than it can show.
      #
      # **This is the second edit every new block above the text needs,
      # and it is the one that gets missed.** `#body_text_top` says
      # where the text starts and this says how much room is left; a
      # contributor added to the first and not to the second scrolls a
      # body one row past what it can show, which looks like a scroll
      # bug rather than like a layout one. The two subtract the same
      # three things and they are written next to each other so that
      # stays visible.
      def body_visible_rows : Int32
        {@visible_rows - note_find_rows - path_row_rows - conflict_notice_rows - history_band_rows - (rich_toolbar_reserved? ? 1 : 0) -
          virtual_header_rows - guidance_section_rows - recipe_run_rows, 1}.max
      end

      # Bold, italic, and two colours. A deliberately small fixed set:
      # this item's scope is the mechanism, and every additional button
      # is another `@actions` entry and another golden, not another
      # design decision.
      #
      # There is no "remove formatting" button, and since #101 that is a
      # layout decision rather than a gap. Clearing is what a lit button
      # does: pressing B on bold text un-bolds it, pressing red on red
      # text removes the colour. This comment used to say the opposite --
      # that no such button could exist because `RichText.apply` had a
      # "stated v1 gap" and clearing "needs a second verb" -- which was
      # the THIRD copy of a claim that was wrong about bold and italic
      # from the day it was written, and the one #101 did not name.
      #
      # Built once, not rebuilt per frame: a `Button` carries state (see
      # `RaylibWidgets::Button`), and a strip rebuilt every access would
      # be a strip that could never hold any. The *geometry* is still
      # recomputed on every access -- see `#rich_toolbar`.
      #
      # An ivar with a class-body initializer, so it needs no line in
      # `App#initialize`; the same allowance `@rich_display_memo` above
      # takes, and for the same reason.
      # A style pressed with nothing selected, waiting for characters to
      # land on (#102). Empty except between a toolbar press and the next
      # thing the caret does.
      @rich_pending = RichStyleState::Pending.new

      # Where the caret was when that style was queued, so a caret that
      # moved on its own can be told from one that moved because
      # characters were typed into it. Nil whenever nothing is queued.
      @rich_pending_at : Int32? = nil

      # An image whose anchor has been typed and whose span has not been
      # written yet (#91). Consumed by `#sync_rich_spans!` once the edit
      # that inserted the anchor has shifted everything else.
      @rich_image_queued : {Int32, String}? = nil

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
        @rich_toolbar.place(@body_pane_x, TEXT_TOP + note_find_inset + path_row_h + conflict_notice_h - 2)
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
      # **A no-op with no selection, and `#rich_press_bold` is why that
      # is no longer the whole story** (#102). What stood here was:
      #
      #   > pressing B with nothing selected is far more often a misfire
      #   > than a request, and a v1 with no way to clear formatting (see
      #   > `RichText.apply`) should not have an easy way to apply it to
      #   > everything by accident.
      #
      # The misfire half is still true and is still the reason this
      # method refuses. The justification after it was the SECOND copy of
      # a claim the file it cites disproves -- `RichText.apply` clears
      # bold and italic and always did (#101) -- and it was load-bearing:
      # it is what ADR-0020 quotes as the reason the guard exists, and
      # what #102 had to overturn to let a bold run be started at all.
      # A later member inheriting an earlier member's justification
      # unchecked, where the justification was false when it was copied.
      #
      # So the refusal stays and the *caller* changed: a press with no
      # selection queues a pending style at the caret rather than
      # reaching this method, and nothing here styles a whole note by
      # accident.
      #
      # The *primary* cursor's selection (`#selection_range`), not all
      # of them. Multi-cursor styling would be a genuine feature rather
      # than a free one -- `RichText.apply` takes one range -- and
      # `rich_text.cr` already records multi-cursor as this feature's
      # known-coarse corner.
      def rich_apply_to_selection(bold : Bool? = nil, italic : Bool? = nil,
                                  color : RichText::ColorArg = nil) : Nil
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

      # --- the toolbar's three answers (#101, #102, ADR-0020) ---------

      # The caret, as an offset into the body buffer.
      def rich_caret_offset : Int32
        body_offset_of(@body_editor.cursor)
      end

      # What each button should say about the text it describes, asked
      # fresh every frame from the spans and the caret rather than
      # remembered.
      #
      # `Button#toggled` is set by its owner and never derived by the
      # widget -- that shard knows nothing about any text, and says so at
      # its own declaration. This is the owner half, which #100 left
      # unwired: `toggled` appeared nowhere in this file until #102.
      #
      # With no selection the answer is about the caret, not about the
      # note: a pending style if one is queued, otherwise the run the
      # caret sits in, so the strip says what the next character typed
      # will look like. That is the same question ADR-0020 asks the
      # buttons to answer and the reason they are toggles at all.
      # The manifest's view of that answer: `bold:on italic:mixed
      # color-red:off color-blue:off`, or empty when the strip is not
      # drawn.
      #
      # Calls `#rich_toolbar_state` first rather than reading whatever
      # the last draw left behind. A manifest is written on frames a draw
      # may not have run on, and a stale `toggled` here would be a field
      # describing the previous frame -- the exact failure this field
      # exists to make impossible for the buttons.
      # What is QUEUED at the caret, which is #102's actual subject and
      # which `#rich_toolbar_manifest` above cannot express.
      #
      # `bold:on` reads identically whether the caret sits in a bold run
      # or a bold is queued for the next character -- same pixels, same
      # string, different claims. This is the one that separates them,
      # and without it a scenario asserting the feature would be
      # satisfied by a frame in which the feature did nothing.
      #
      # `bold=off` is a real value and not the absence of one: pressing
      # B twice at a caret inside a bold run queues an explicit false, so
      # that the next character is NOT bold. Empty means nothing queued.
      # Insert an image at the caret: the anchor character into the
      # body, and the span that says what it is (#91).
      #
      # **Both halves, because either alone is wrong.** An anchor with
      # no span is a character nobody can type and nothing explains; a
      # span with no anchor points at whatever character happens to sit
      # at that offset. They are one operation and this is the only
      # place that knows it.
      #
      # Called from `#run_script`'s `"rich-image:"` today and from the
      # drag-in gesture when #91's later piece builds one -- which is why
      # it lives here beside the other span writers rather than in
      # `app_script.cr` beside its caller.
      def rich_insert_image!(src : String) : Nil
        return unless @body_format == "richtext"
        at = rich_caret_offset
        before = body_text
        @body_editor.insert_text(RichText::IMAGE_ANCHOR.to_s)
        return if body_text == before
        # **Queued, not written here, and the first version wrote it
        # here** (#91). Inserting the anchor is an edit, so the frame's
        # own before/after compare shifts every span by it a moment
        # later -- including any this method had just added. Writing the
        # span now and letting that run too shifts it TWICE: the image
        # lands one character past its anchor, the anchor itself is left
        # as ordinary text, and the character that should follow the
        # picture is swallowed by the span.
        #
        # Reproduced rather than reasoned about, on the same fixture:
        #
        #     one shift   [0,1) IMAGE "￼"  [1,5) styled "Bold"
        #     two shifts  [0,1) plain "￼"  [1,2) IMAGE "B"  [2,6) styled "old,"
        #
        # and the golden showed the second, character for character.
        #
        # So the span is written where the characters LAND, by
        # `#sync_rich_spans!` after its shift -- the same shape
        # `@rich_pending` uses for a queued style, and for the same
        # reason: an edit's bookkeeping belongs at the point the edit
        # settles, not at the point it is requested.
        @rich_image_queued = {at, src}
        @body_autosaver.edited
      end

      def rich_pending_manifest : String
        parts = [] of String
        case @rich_pending.bold
        when true  then parts << "bold=on"
        when false then parts << "bold=off"
        end
        case @rich_pending.italic
        when true  then parts << "italic=on"
        when false then parts << "italic=off"
        end
        case c = @rich_pending.color
        in Nil                        then nil
        in RichText::ColorOp          then parts << "color=clear"
        in Tuple(UInt8, UInt8, UInt8) then parts << "color=#{c[0]},#{c[1]},#{c[2]}"
        end
        parts.join(" ")
      end

      def rich_toolbar_manifest : String
        return "" unless rich_toolbar_visible?
        rich_toolbar_state
        @rich_toolbar.buttons.map do |b|
          name = b.action.lchop("rich-")
          state = case b.toggled
                  in RaylibWidgets::Button::Toggle::On            then "on"
                  in RaylibWidgets::Button::Toggle::Off           then "off"
                  in RaylibWidgets::Button::Toggle::Indeterminate then "mixed"
                  end
          "#{name}:#{state}"
        end.join(" ")
      end

      def rich_toolbar_state : Nil
        bold, italic = rich_tri_bold_italic
        @rich_toolbar.buttons.each do |button|
          button.toggled =
            case button.action
            when "rich-bold"       then to_toggle(bold)
            when "rich-italic"     then to_toggle(italic)
            when "rich-color-red"  then to_toggle(rich_tri_color(RICH_RED))
            when "rich-color-blue" then to_toggle(rich_tri_color(RICH_BLUE))
            else                        RaylibWidgets::Button::Toggle::Off
            end
        end
      end

      # `RichStyleState::Tri` is this module's own three-state answer and
      # `Button::Toggle` is the widget's. They are deliberately separate
      # types -- `rich_style_state.cr` must not require raylib, and the
      # widget must not know what a span is -- so something has to carry
      # a value across, and it is one exhaustive `case` rather than an
      # integer they happen to agree on.
      private def to_toggle(tri : RichStyleState::Tri) : RaylibWidgets::Button::Toggle
        case tri
        in RichStyleState::Tri::On    then RaylibWidgets::Button::Toggle::On
        in RichStyleState::Tri::Off   then RaylibWidgets::Button::Toggle::Off
        in RichStyleState::Tri::Mixed then RaylibWidgets::Button::Toggle::Indeterminate
        end
      end

      private def rich_tri_bold_italic : {RichStyleState::Tri, RichStyleState::Tri}
        if range = @body_editor.selection_range
          from = body_offset_of(range[0])
          to = body_offset_of(range[1])
          return {RichStyleState.bold(@rich_spans, from, to),
                  RichStyleState.italic(@rich_spans, from, to)}
        end
        at = RichStyleState.at_caret(@rich_spans, rich_caret_offset)
        {tri(@rich_pending.bold, at.try(&.bold) || false),
         tri(@rich_pending.italic, at.try(&.italic) || false)}
      end

      private def rich_tri_color(want : Tuple(UInt8, UInt8, UInt8)) : RichStyleState::Tri
        if range = @body_editor.selection_range
          return RichStyleState.color(@rich_spans, body_offset_of(range[0]),
            body_offset_of(range[1]), want)
        end
        pending = @rich_pending.color
        return RichStyleState::Tri::Off if pending.is_a?(RichText::ColorOp)
        return (pending == want ? RichStyleState::Tri::On : RichStyleState::Tri::Off) if pending
        at = RichStyleState.at_caret(@rich_spans, rich_caret_offset)
        at.try(&.color) == want ? RichStyleState::Tri::On : RichStyleState::Tri::Off
      end

      # A queued answer wins over the text's, which is the whole point of
      # queueing one: the strip has to show what the *next* character
      # will be, not what the last one was.
      private def tri(pending : Bool?, from_text : Bool) : RichStyleState::Tri
        value = pending.nil? ? from_text : pending
        value ? RichStyleState::Tri::On : RichStyleState::Tri::Off
      end

      # A toolbar press.
      #
      # With a selection this folds the style over it, **clearing when
      # the button is already lit** -- criterion 3 of #3, and the half
      # `RichText.apply` could always do and no caller ever asked for
      # (#101). With no selection it queues the style at the caret
      # instead of doing nothing, which is #102 and the reason the
      # no-selection guard's justification above had to be rewritten.
      #
      # A **mixed** selection resolves toward ON. Pressing B on a
      # half-bold run is a request for bold, not a request for nothing,
      # and ADR-0020's objection to the two-state button is that it
      # answers "off" for a mixed run -- so the button reports
      # indeterminate and the press still applies.
      def rich_press_bold : Nil
        rich_press { |from, to| RichStyleState.bold(@rich_spans, from, to).on? ? false : true }
      end

      def rich_press_italic : Nil
        rich_press(italic: true) { |from, to| RichStyleState.italic(@rich_spans, from, to).on? ? false : true }
      end

      private def rich_press(italic : Bool = false, & : Int32, Int32 -> Bool) : Nil
        return unless @body_format == "richtext"
        if range = @body_editor.selection_range
          from = body_offset_of(range[0])
          to = body_offset_of(range[1])
          want = yield from, to
          italic ? rich_apply_to_selection(italic: want) : rich_apply_to_selection(bold: want)
        else
          @rich_pending = italic ? @rich_pending.toggle_italic : @rich_pending.toggle_bold
          @rich_pending_at = rich_caret_offset
        end
      end

      # A swatch press. Not a two-state toggle: pressing red while the
      # selection is already red removes the colour, because "not red"
      # is not a colour and there is no black swatch to mean "none".
      def rich_press_color(want : Tuple(UInt8, UInt8, UInt8)) : Nil
        return unless @body_format == "richtext"
        if range = @body_editor.selection_range
          from = body_offset_of(range[0])
          to = body_offset_of(range[1])
          lit = RichStyleState.color(@rich_spans, from, to, want).on?
          rich_apply_to_selection(color: lit ? RichText::ColorOp::Clear : want)
        else
          @rich_pending = @rich_pending.toggle_color(want)
          @rich_pending_at = rich_caret_offset
        end
      end

      # Discards a queued style when the caret went somewhere the typing
      # did not take it (ADR-0020 section 1: moving the caret discards
      # it).
      #
      # Called on the frames that changed no text, so "the caret moved"
      # means the user moved it -- an arrow key, a click, a search hit.
      # Typing moves the caret too, and is not this: on those frames the
      # style is consumed by `#sync_rich_spans!` before this runs, and
      # `@rich_pending_at` is nil by the time it does.
      def rich_discard_pending_if_caret_moved : Nil
        return if @rich_pending.empty?
        return unless was = @rich_pending_at
        return if was == rich_caret_offset
        @rich_pending = RichStyleState::Pending.new
        @rich_pending_at = nil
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
      def sync_rich_spans!(before : String, after : String,
                           consume_pending : Bool = false) : Nil
        row_shifts = @rich_row_shifts
        @rich_row_shifts = nil
        if row_shifts
          shift_rich_spans_by_row!(row_shifts[0], row_shifts[1]) unless @rich_spans.empty?
          return
        end
        edit_start, removed, inserted = RichText.diff(before, after)
        @rich_spans = RichText.shift(@rich_spans, edit_start, removed, inserted) unless @rich_spans.empty?

        # **Consumed here, at the point the characters land** (#102), and
        # after the shift above so the range is in the new buffer's
        # coordinates rather than the old one's.
        #
        # `consume_pending` is a parameter and defaults to false because
        # this method is the funnel for **fourteen** callers -- a link
        # picker insertion, a reflow, a spell-menu replacement, a todotxt
        # rewrite -- and a queued bold is about what the *user is about
        # to type*, not about the next text that happens to arrive from
        # anywhere. Only `#update_edit_body`'s end-of-frame compare,
        # which is the keyboard, passes true.
        #
        # `removed == 0` as well as `inserted > 0`: a replacement is not
        # a thing the user typed into a queued style, it is a thing that
        # overwrote text which already had styling of its own.
        #
        # The early return this method used to open with --
        # `return if @rich_spans.empty?` -- had to go, and that is the
        # subtle half. A note with no spans at all is exactly the note
        # somebody queues the first bold on, so the one case this feature
        # exists for was the one case that returned before reaching it.
        # The two shifts above are now guarded individually instead,
        # which is what that line was really for.
        # The queued image, written where its anchor actually landed
        # (#91). After the shift above, never before it -- see
        # `#rich_insert_image!` for the two-shift defect that produced.
        #
        # Outside the `consume_pending` gate below on purpose: an image
        # is inserted by a gesture that edits the buffer, and every
        # caller of this method that carries such an edit must write the
        # span, not only the keyboard one.
        if queued = @rich_image_queued
          @rich_image_queued = nil
          @rich_spans = RichText.normalize(@rich_spans + [RichText.image(queued[0], queued[1])])
        end

        return unless consume_pending
        # **Only when the text actually changed.** `#update_edit_body`
        # calls this behind an `if text_after != text_before`; the
        # script loop in `app_script.cr` calls it after EVERY step,
        # including the `rich-bold` step that queued the style. Without
        # this line that press would consume its own pending style one
        # instruction after setting it, and every scripted scenario for
        # this feature would record a frame with nothing queued.
        return if before == after
        return if @rich_pending.empty?
        if removed == 0 && inserted > 0
          @rich_spans = RichText.apply(@rich_spans, edit_start, edit_start + inserted,
            @rich_pending.bold, @rich_pending.italic, @rich_pending.color)
        end
        @rich_pending = RichStyleState::Pending.new
        @rich_pending_at = nil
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
      # **Bold and italic are a colour AND a face here since #95/#96.**
      # This paragraph used to say they were colours and not weights,
      # which was true and had stopped being a constraint: #64 loaded a
      # bold atlas and this view did not follow, so markdown's
      # `**strong**` was genuinely bold while the toolbar's B button
      # only recoloured. Same app, same palette, two answers to "what
      # does bold look like". #95 is that gap closed, and #96 added the
      # oblique pair so `I` has a face to reach for at all.
      #
      # The colour did **not** go when the weight arrived, and that is
      # the deliberate half: at `MIN_FONT_SIZE` on a 2x-reduced atlas
      # the weight is a stem a pixel wider and the slant a couple of
      # pixels of shear. Real, but not much, and the colour was never
      # the complaint. Markdown keeps both for the same reason.
      #
      # `#rich_face` next door is where a span's stored intent becomes
      # an atlas, and it is the only place in this file that decides.

      # What one run is drawn in. An explicit colour always wins -- the
      # user asked for that exact colour and nothing else in the model
      # outranks that.
      #
      # Italic beats bold when a run is both, matching what the markdown
      # renderer does with `**bold *and italic***`: the inner run's
      # colour replaces the outer's, so bold-italic reads as italic.
      #
      # **That used to be "the one arbitrary call here" and is not any
      # more, and the parenthetical predicting this was right.** It said
      # that if bold ever took a face, the call would stop being
      # arbitrary on its own -- bold-italic being the italic colour in
      # the bold atlas, the one combination two channels express and one
      # cannot. #95 and #96 did exactly that, and `#rich_face` supplies
      # the second channel. The arm below is unchanged because it was
      # already the right answer for the *colour*; what changed is that
      # the colour is no longer carrying the whole distinction.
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

      # Which atlas a span's run is drawn in (tickets #95, #96), beside
      # the colour rather than instead of it.
      #
      # **This is where an intent becomes a resolution**, and it is why
      # `RichText::Span#bold` stays a `Bool`: that field is *stored* --
      # `rich_spans` JSON on disk and in the merkle -- and it records
      # that somebody pressed B, not which atlas answers. One name, two
      # facts, and only the second is a face.
      #
      # **`Fonts::Face.for`, not a ternary of its own.** #96 asks for
      # one face-selection mechanism rather than two inventing
      # themselves in parallel, and `app_body.cr`'s `#token_face` is the
      # markdown half reading that same function. Re-spelling it here
      # would agree on the day it was written, which is the drift #510
      # and #498 are records of.
      #
      # **The colour stays alongside the weight, as markdown's does.**
      # At `MIN_FONT_SIZE` on a 2x-reduced atlas the weight difference
      # is a stem a pixel wider and the slant a couple of pixels of
      # shear -- real, but not much, and the colour was never the
      # complaint. A user swatch still takes the colour outright above.
      #
      # What this retires is `#rich_color`'s "one arbitrary call":
      # bold-italic resolved to the *italic* colour because with a
      # single channel there was no third thing to say. With a weight
      # channel and a colour channel it is now the emphasis colour in
      # the bold-oblique atlas -- the combination two channels express
      # and one cannot. The colour arm above is deliberately unchanged;
      # it is still the right answer for the colour.
      def rich_face(span : RichText::Span?) : Fonts::Face
        return Fonts::Face::Regular unless span
        Fonts::Face.for(span.bold, span.italic)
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
      def rich_segment_runs(wl : RaylibWidgets::TextEditor::WrappedLine) : Array({Int32, Int32, Raylib::Color, Fonts::Face})
        layout = body_layout
        base = body_offset_of(RaylibWidgets::TextEditor::Pos.new(wl.logical_row, wl.start_col), layout)
        line_spans = RichText.slice(rich_display_spans, base, base + wl.text.size)
        RichText.runs(line_spans, wl.text.size).map do |(from, to, span)|
          {from, to, rich_color(span), rich_face(span)}
        end
      end

      # The same runs reduced to what `#prefix_width` needs: the
      # stretches drawn in something other than the regular face, with
      # that face (tickets #95, #96).
      #
      # This is richtext's half of `#segment_face_ranges`, and it is the
      # whole of what stops a click in a styled richtext note being
      # placed by regular-atlas widths while the glyphs are drawn in
      # another face. Before #95 the editing view had no bold to place
      # around, so the empty answer was correct; it stopped being
      # correct the moment the B button emboldened.
      #
      # Ascending and non-overlapping because `RichText.runs` covers the
      # segment completely and in order -- the same contract
      # `#token_runs` gives the markdown half, which is what lets
      # `#prefix_width` walk either of them in one pass.
      def rich_segment_face_ranges(wl : RaylibWidgets::TextEditor::WrappedLine) : Array({Int32, Int32, Fonts::Face})
        base = body_offset_of(RaylibWidgets::TextEditor::Pos.new(wl.logical_row, wl.start_col), body_layout)
        rich_face_ranges_at(rich_display_spans, base, wl.text.size)
      end

      # The same answer from spans and an offset the caller already has,
      # which is what the wrap measurement needs and the click path does
      # not.
      #
      # **Split out because the convenient form above is two hidden
      # costs per call**, and `#body_measure_with` is called several
      # times per line per wrap: `#rich_display_spans` is a `BodyMemo`
      # whose validation compares *every* line object in the buffer, and
      # `#body_offset_of` walks the rows above. One click pays both
      # happily; a wrap of a 60 KB note pays them thousands of times,
      # which is the identical trap `#body_measure_with`'s own comment
      # documents for the token array -- and it would have been
      # reintroduced one arm over from where it is explained.
      def rich_face_ranges_at(spans : Array(RichText::Span), base : Int32,
                              length : Int32) : Array({Int32, Int32, Fonts::Face})
        faces = [] of {Int32, Int32, Fonts::Face}
        line_spans = RichText.slice(spans, base, base + length)
        RichText.runs(line_spans, length).each do |(from, to, span)|
          face = rich_face(span)
          faces << {from, to, face} unless face.regular?
        end
        faces
      end

      # Every logical row's start offset, once, so a wrap measurement
      # can convert a `wl` to a span offset in O(1) instead of walking
      # the rows above it -- which over a whole note is the difference
      # between linear and quadratic.
      def rich_line_starts(editor : RaylibWidgets::TextEditor) : Array(Int32)
        starts = Array(Int32).new(editor.line_count)
        offset = 0
        editor.line_count.times do |row|
          starts << offset
          offset += editor.line(row).size + 1
        end
        starts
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
        # #476: where each raw line starts in `source`, which `base` is not
        # -- `base` counts the *displayed* text, ids gone.
        raw_start = 0
        # #574: built once, so each line's alignment reads characters in
        # constant time rather than re-walking the body.
        align_source = SourceAlign::Source.new(source)
        source.split('\n').each_with_index do |raw, row|
          line = BodyDisplay.visible(raw, hidden[row]? || BodyDisplay::NONE)
          before_count = lines.size
          unless line.empty?
            line_spans = RichText.slice(display_spans, base, base + line.size)
            links = rich_link_ranges(raw, hidden[row]? || BodyDisplay::NONE)
            spans = [] of StyledSpan
            RichText.runs(line_spans, line.size).each do |(from, to, span)|
              # **An image span draws a picture in place of its anchor**
              # (#91). The run is exactly the anchor character, so
              # emitting the image here and not the text is the whole of
              # it: the character is never drawn, the picture occupies
              # its position, and `StyledSpan#box` declares the width the
              # way #84's placement already expects.
              #
              # `#append_image_source` is markdown's own path with the
              # markdown removed -- resolution, absence, the texture
              # cache, the fit and all four failure labels -- so a
              # richtext image that is missing, absent or undecodable
              # reports the identical `state` through `body_images` as a
              # markdown one. Two producers of that contract could
              # disagree; one cannot.
              #
              # No alt text: richtext has no syntax, so there is nowhere
              # for a person to have written one. The failure marker
              # falls back to `[image <label>: <name>]`, which names the
              # file.
              #
              # **Read-only path only.** The editing view shows the
              # anchor rather than the picture -- burl does not render
              # while you type, in any format, and
              # `drop-image-inline.rules` states that rule for markdown
              # in its own words.
              if src = span.try(&.image_src)
                append_image_source(spans, src, "", size, rich_face(span), false)
                next
              end
              append_rich_run(spans, line, from, to, rich_color(span), size, links, rich_face(span))
            end
            # #476: the source each drawn character came from, before the
            # wrap splits the runs -- see `StyledSpan#src`.
            attach_source(spans, (0...spans.size).to_a, raw_start, raw_start + raw.size, align_source)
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
          raw_start += raw.size + 1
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
                                  links : Array({Int32, Int32, Burl::WikiLinks::Ref}),
                                  face : Fonts::Face = Fonts::Face::Regular) : Nil
        rich_link_pieces(from, to, links).each do |(piece_from, piece_to, ref)|
          # The face goes on every piece, for the same reason the colour
          # does: a link cut out of a bold run is still bold.
          # `StyledSpan` has taken a face since #64 and a richtext body
          # had never asked for one -- ticket #95 is that sentence
          # stopping being true.
          # **The rule's second bit** (#97). `#dangling_link?` is keyed
          # on `{id, target}` (#42), which is what makes
          # `[[Text::<dead id>]]` dangling while a plain `[[Text]]`
          # beside it is live -- the two read identically and point at
          # different things.
          #
          # Only a wikilink can be asked: "resolves to no note in this
          # database" is not a question a URL has an answer to, which is
          # the same `is_a?` the editing view's colour makes for the same
          # reason.
          kind = if ref.nil?
                   LinkRule::Kind::None
                 elsif dangling_ref?(ref)
                   LinkRule::Kind::Broken
                 else
                   LinkRule::Kind::Solid
                 end
          spans << StyledSpan.new(line[piece_from...piece_to], color, size, ref,
            underline: kind, face: face)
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
      # The face rides along as a fifth element rather than being
      # recomputed at the draw (tickets #95, #96). A link piece inherits
      # the face of the run it was cut out of, which is what keeps
      # `**a [[link]] b**` emboldened across the cut -- the same reason
      # the colour has always ridden along.
      def rich_segment_link_runs(wl : RaylibWidgets::TextEditor::WrappedLine) : Array({Int32, Int32, Raylib::Color, Symbol?, Fonts::Face})
        base = rich_segment_runs(wl)
        links = rich_link_ranges(@body_editor.line(wl.logical_row),
          body_hidden_runs[wl.logical_row]? || BodyDisplay::NONE)
        if links.empty?
          return base.map { |(from, to, color, face)| {from, to, color, nil.as(Symbol?), face} }
        end
        shifted = links.map do |(from, to, ref)|
          {from - wl.start_col, to - wl.start_col, ref}
        end
        runs = [] of {Int32, Int32, Raylib::Color, Symbol?, Fonts::Face}
        base.each do |(from, to, color, face)|
          rich_link_pieces(from, to, shifted).each do |(piece_from, piece_to, ref)|
            runs << {piece_from, piece_to, color, (ref ? :link : nil).as(Symbol?), face}
          end
        end
        runs
      end

      # The strip itself. Drawn after the body's text rather than before
      # it so that a long first line can never paint over a button --
      # nothing here clips, and z-order is the cheapest way to be sure.
      def draw_rich_toolbar : Nil
        # Asked fresh here rather than remembered: the answer depends on
        # the caret and the selection, both of which move without
        # anything calling into this file. A `toggled` set at press time
        # would be right for one frame and then quietly wrong.
        rich_toolbar_state
        rich_toolbar.buttons.each do |button|
          b = button.bounds
          x, y, w, h = b.x, b.y, b.w, b.h
          if swatch = RICH_TOOLBAR_SWATCHES[button.action]?
            Raylib.draw_rectangle(x, y, w, h,
              Raylib::Color.new(r: swatch[0], g: swatch[1], b: swatch[2], a: 255_u8))
          else
            Raylib.draw_rectangle(x, y, w, h, rich_toolbar_bg_color)
            # Centred by measuring the label with the same primitive it
            # is drawn with, not by a guessed half-width -- `MENU_FONT_SIZE`
            # is the app's other fixed chrome size (the popup menus'),
            # deliberately not `@settings.font_size`: a button 22px wide
            # cannot grow with the document's font.
            label_w = measure_text(button.label, MENU_FONT_SIZE)
            draw_text(button.label, x + (w - label_w) // 2, y + 1, MENU_FONT_SIZE, Chrome.ink)
          end
          draw_rich_toolbar_toggle(button, x, y, w, h)
        end
      end

      # The bar under a button that says what its `toggled` is.
      #
      # **An underline rather than a background**, and that is the whole
      # reason this is a separate method: two of the four buttons ARE a
      # background -- the swatches are a rectangle of their own colour --
      # so a lit state expressed as a fill would be invisible on half the
      # strip and would change what a swatch means on the other half. A
      # bar underneath is the one treatment that reads the same on a
      # letter and on a colour.
      #
      # Three states, three widths, and the middle one is the point:
      #
      #   Off            nothing drawn
      #   On             a full-width bar
      #   Indeterminate  a half-width bar, centred
      #
      # `Indeterminate` is a mixed selection, and ADR-0020's objection to
      # the two-state button is precisely that it had to draw that case
      # as one of the other two. A half bar is neither on nor off to look
      # at, which is what the state means.
      private def draw_rich_toolbar_toggle(button : RaylibWidgets::Button,
                                           x : Int32, y : Int32, w : Int32, h : Int32) : Nil
        case button.toggled
        in RaylibWidgets::Button::Toggle::Off
          # Nothing. Deliberately not a bar in the background colour: an
          # unlit button and a button whose owner never set a state must
          # look identical, because they are the same claim.
        in RaylibWidgets::Button::Toggle::On
          Raylib.draw_rectangle(x, y + h - RICH_TOOLBAR_BAR_H, w, RICH_TOOLBAR_BAR_H,
            rich_toolbar_bar_color)
        in RaylibWidgets::Button::Toggle::Indeterminate
          half = w // 2
          Raylib.draw_rectangle(x + (w - half) // 2, y + h - RICH_TOOLBAR_BAR_H, half,
            RICH_TOOLBAR_BAR_H, rich_toolbar_bar_color)
        end
      end
    end
  end
end
