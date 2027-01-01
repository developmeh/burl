require "raylib-widgets/button"
require "raylib-widgets/syntax_highlighter"
require "./app"
require "./app_context_pane"

module Burl
  module UI
    # The raylib half of ticket #160: the EXTENSION control in the
    # CONTEXT column, and the verb behind it.
    #
    # Its own file reopening `App`, on the pattern `app_reflow.cr` and
    # `app_attachments.cr` set -- one feature's state, geometry, drawing
    # and click handling together rather than three halves of it
    # scattered through `app.cr`, `app_draw.cr` and `app_context_pane.cr`
    # by *kind*. It keeps this ticket's footprint in
    # `app_context_pane.cr` down to a single call in `#draw_context_pane`,
    # which is what #158 wanted from its own file while #160 was in
    # flight in the same column.
    #
    # Nothing here knows what a keyword is. `SyntaxHighlighter` owns the
    # profiles and the normalisation, has never heard of raylib, and is
    # specced without a window; this file knows what a pixel is and which
    # note is selected.
    @[Part("window")]
    class App
      # --- the surface ---------------------------------------------------
      #
      # The gesture resolves through `App#build_actions` like every other
      # input path here. An input path with no entry in that table is
      # invisible to the render harness by construction, which is the
      # whole reason `PopupMenu` and `RaylibWidgets::Button` carry an
      # action string instead of a callback.

      EXTENSION_LABEL = "EXTENSION"

      # The extensions offered, in the order they are drawn, and the
      # label used to clear one.
      #
      # **This is an offer, not the authority.**
      # `SyntaxHighlighter::LANGUAGES` decides what any given string
      # *means*, `notes.extension` carries no CHECK constraint, and
      # `burl-mcp` can set an extension that is not on this list. Such a
      # note is not broken: `#language` answers `SHARED` for anything it
      # does not recognise, which is byte-for-byte the colouring an
      # untagged fence already gets. What this list is, is the set burl
      # can *offer* with a straight face -- one button per profile that
      # actually exists, so a button never promises highlighting the
      # tokenizer cannot deliver.
      #
      # Five, matching the five profiles, which are the four languages
      # this repository is written in plus Python. Growing the table
      # grows this list; nothing else has to change.
      EXTENSION_CHOICES = [".cr", ".py", ".sql", ".nix", ".sh"]

      # Clearing is a choice on the same row grid rather than a separate
      # gesture, because "no extension" is a real state a code note can
      # be in and not an absence of one -- `#language` reads it as the
      # language-less rules, exactly as a bare ```` ``` ```` fence is
      # read. A control that could only ever *add* an extension would
      # make that state unreachable once left.
      EXTENSION_NONE_LABEL  = "none"
      EXTENSION_NONE_ACTION = "set-extension-none"

      # Chrome sizes, fixed rather than `@settings.font_size`, the same
      # call the rest of this column makes (`CONTEXT_FONT_SIZE`): the
      # column is 170px wide whatever the document's font is doing, and a
      # button that grew with it would run out of column.
      EXTENSION_FONT_SIZE = CONTEXT_SECTION_FONT_SIZE
      EXTENSION_BTN_H     = ROW_HEIGHT - 6
      EXTENSION_BTN_W     = 46
      EXTENSION_GAP       =  6

      # Two rows of three rather than one row of six, and the arithmetic
      # is the reason. Since #451 that arithmetic is written against
      # the column's *narrowest* width rather than its current one: the
      # column is resizable now, and whatever it is dragged or
      # remembered at it can always be squeezed back to
      # `Settings::MIN_CONTEXT_PANE_W` (170), which leaves 158 inside
      # once `CONTEXT_PAD` is taken off either side. Six buttons
      # wide enough for `.nix` do not fit in 158; three at 46 with a 6px
      # gap come to 150 and do. A wider column simply leaves air to the
      # right of them -- this row does not reflow, and #451 kept 170 as
      # the floor precisely so that it never has to.
      EXTENSION_PER_ROW = 3

      # Filled rectangles, never `draw_rectangle_lines` -- HANDOFF.md
      # records that primitive rasterising ~122 pixels differently
      # between hardware GL and llvmpipe, which would make these goldens
      # meaningful only on the renderer they were recorded with.
      private def extension_button_bg_color : Raylib::Color
        Chrome.control
      end

      private def extension_button_text_color : Raylib::Color
        Chrome.ink
      end

      private def extension_button_disabled_color : Raylib::Color
        Chrome.hint
      end

      # The note's current extension, drawn as a filled swatch rather
      # than as a `[x]` prefix: there is no room for two more glyphs in a
      # 46px button, and the context menu's own marker convention exists
      # because a `PopupMenu` row is a line of text. Same job either way
      # -- this is a *state* display and not six buttons, and a control
      # that offered five languages without saying which one is live
      # would leave the user's only way of finding out being to look at
      # how the body is coloured.
      private def extension_button_on_color : Raylib::Color
        Chrome.control_on
      end

      EXTENSION_BUTTON_ON_TEXT = Raylib::RAYWHITE

      # One button per extension, at this section's fixed width.
      #
      # A class method rather than a `.map` written inline below, and the
      # reason is a Crystal scoping rule worth writing down rather than
      # rediscovering: the body of a block inside an *instance-variable
      # initializer* does not resolve the enclosing class's own
      # constants. `EXTENSION_BTN_W` in there is `undefined constant`,
      # and so is a bare `App`. Hoisting the block into an ordinary
      # class method puts it back in normal scope, which is what lets
      # both rows be built from `EXTENSION_CHOICES` and
      # `.extension_action` -- the whole point of having either.
      def self.extension_buttons(choices : Array(String)) : Array(RaylibWidgets::Button)
        choices.map do |ext|
          RaylibWidgets::Button.new(ext, extension_action(ext), width: EXTENSION_BTN_W)
        end
      end

      # Row one, `.cr` `.py` `.sql`. Built from `EXTENSION_CHOICES` so
      # the list above is the only place the set is written down.
      @extension_row_one : RaylibWidgets::ButtonRow = RaylibWidgets::ButtonRow.new(
        Burl::UI::App.extension_buttons(EXTENSION_CHOICES[0, EXTENSION_PER_ROW]),
        gap: EXTENSION_GAP, height: EXTENSION_BTN_H)

      # Row two, the rest plus `none`. The clear button is appended here
      # rather than living in `EXTENSION_CHOICES`, because that list is
      # extensions and `none` is not one -- everything that reads the
      # list (the buttons, the action table, `#extension_button_current?`)
      # would otherwise need a special case for the entry that is not a
      # string the tokenizer has ever heard of.
      @extension_row_two : RaylibWidgets::ButtonRow = RaylibWidgets::ButtonRow.new(
        Burl::UI::App.extension_buttons(EXTENSION_CHOICES[EXTENSION_PER_ROW..]) +
        [RaylibWidgets::Button.new(EXTENSION_NONE_LABEL, EXTENSION_NONE_ACTION,
          width: EXTENSION_BTN_W)],
        gap: EXTENSION_GAP, height: EXTENSION_BTN_H)

      # The action name for "give the selected note this extension". One
      # function rather than two spellings, for the reason
      # `App.format_action` next door gives: the button the row builds
      # and the entry `#build_actions` registers cannot drift apart, and
      # if they ever do, `#handle_extension_click`'s `@actions[action]?`
      # guard raises by name instead of silently doing nothing.
      #
      # The dot is dropped from the action name and kept on the label.
      # `set-extension-cr` reads as an action; `set-extension-.cr` reads
      # as a typo, and every other name in that table is dot-free.
      def self.extension_action(extension : String) : String
        "set-extension-#{extension.lchop('.')}"
      end

      # Shown for a `'code'` note, and absent otherwise -- the way this
      # pane already degrades when there is nothing to say.
      #
      # **Deliberately not gated on `editing_body?`, which is where this
      # differs from #158's REFLOW section one slot up.** That section is
      # gated because its two verbs act on the selection or the caret,
      # and neither of those is a thing the user is looking at outside
      # `Mode::EditBody` -- a button acting on a caret you cannot see
      # reflows whichever paragraph you last left it in. An extension has
      # no such dependency: it is a property of the note, the note is
      # named by the tree selection, and the tree selection is visible in
      # every mode. Setting a file's extension is not an editing act, and
      # a control that vanished when you stopped typing would be saying
      # it was.
      #
      # So this section behaves like BACKLINKS, LINKS OUT and
      # ATTACHMENTS above it, which are also drawn on the selection
      # rather than on the mode, rather than like the one section
      # directly above it.
      #
      # `@body_format`, not `@tree.selected_row.try(&.item.format)`, for
      # the reason `#draw_body_pane` reads the same ivar: the two agree
      # for all but the length of a flush, and during that flush the row
      # is the note being arrived at while this is the note being drawn.
      #
      # Last in the column, which it can be at the same time REFLOW is
      # because the two are mutually exclusive by construction -- one
      # wants `"markdown"`, the other `"code"`. Appearing and
      # disappearing at the bottom is only safe because nothing above it
      # moves when it does.
      def extension_section_visible? : Bool
        @body_format == "code"
      end

      # --- geometry ------------------------------------------------------
      #
      # Pure functions of the list sizes above them, like every other
      # section in this column and for the reason `app_attachments.cr`'s
      # geometry note gives: `#run_script` replays `click:x:y` before the
      # first frame is drawn, so a rectangle a *draw* wrote down is a
      # rectangle a scripted click has nothing to resolve against.

      # The same slot `#context_reflow_top` names, computed rather than
      # borrowed. Sharing the expression instead of the method keeps the
      # two features independent: they cannot both be visible, so they
      # cannot collide, and neither has to know the other exists to stay
      # correct.
      def context_extension_top : Int32
        # Under CITATIONS when it is drawn (plan note 188, app_citations.cr).
        context_after_citations_top
      end

      # Its label and two button rows. No trailing gap: nothing follows.
      def context_extension_height : Int32
        extension_section.height(ROW_HEIGHT)
      end

      # Lays both rows out. Called from the draw *and* from the hit test,
      # so the rectangle a click is resolved against and the rectangle
      # the glyphs went into are one computation.
      private def place_extension_buttons! : Nil
        x = @context_pane_x + CONTEXT_PAD
        top = context_extension_top
        pad = (ROW_HEIGHT - EXTENSION_BTN_H) // 2
        @extension_row_one.place(x, top + ROW_HEIGHT + pad)
        @extension_row_two.place(x, top + ROW_HEIGHT * 2 + pad)
      end

      # The band the EXTENSION controls occupy, for the one caller that
      # has to know before the click is routed anywhere -- see
      # `#update_edit_body`'s click-away arm (app_body.cr), where a press
      # in this column while editing would otherwise flush the body and
      # leave `Mode::Tree` before the click was routed, landing it on a
      # section that no longer existed. That is the bug HANDOFF records
      # as invisible to the scripted harness, and it is invisible for a
      # structural reason: a scripted `click:x:y` calls `#handle_click`
      # directly with the mode still `EditBody`.
      #
      # A pure geometry predicate, deliberately *not* a second dispatch:
      # what actually happens to the click is still
      # `#handle_context_click` -> `#handle_extension_click` ->
      # `@actions[name]`, exactly as a scripted `click:x:y` reaches it.
      def in_extension_controls?(px : Int32, py : Int32) : Bool
        return false unless extension_section_visible?
        # `@panes.context.contains_x?`, not `@context_pane_x` directly
        # (#217) -- the x half of the test now asks the pane Clay
        # placed. The y band below stays its own arithmetic: it clamps
        # to whichever is smaller of the section's own bottom and
        # `content_h`, which a single `Rect#contains_y?` cannot express.
        return false unless @panes.context.contains_x?(px)
        # From the header, not the row under it: the chevron on it is this
        # section's own control (#493), and a press there that left the editor
        # first would hide the section it was meant to collapse (plan 285).
        top = context_extension_top
        bottom = {context_extension_top + context_extension_height, content_h}.min
        py >= top && py < bottom
      end

      # --- drawing -------------------------------------------------------

      def draw_extension_section(x : Int32) : Nil
        top = context_extension_top
        # Wholly inside the scrolling viewport, both edges (#327), the
        # rule every control section in this column keeps -- see
        # `#context_band_inside?` for why a hit-testable control may not
        # be clipped where a row of text may. What used to keep this
        # column's ink inside the `context` region `app_manifest.cr`
        # declares is now `#draw_context_pane`'s scissor, which is a
        # stronger promise than a guard per section could make.
        return unless context_band_inside?(top, context_extension_height)
        draw_context_row(x, top, extension_section.header_text, context_section_color,
          CONTEXT_SECTION_FONT_SIZE)
        # Before the placement, for the reason `#draw_reflow_section`
        # states: a placed `Button` is hit-testable whether or not it
        # was drawn, so a closed chevron must return above this line.
        return if extension_section.collapsed?
        place_extension_buttons!
        draw_extension_row(@extension_row_one)
        draw_extension_row(@extension_row_two)
      end

      # A label centred by measuring it with the same primitive it is
      # drawn with, not by a guessed half-width -- the call
      # `#draw_reflow_row` and `#draw_rich_toolbar` both already make,
      # for the same reason: the UI font is proportional.
      private def draw_extension_row(row : RaylibWidgets::ButtonRow) : Nil
        row.buttons.each do |button|
          b = button.bounds
          on = extension_button_current?(button)
          Raylib.draw_rectangle(b.x, b.y, b.w, b.h,
            on ? extension_button_on_color : extension_button_bg_color)
          label_w = measure_text(button.label, EXTENSION_FONT_SIZE)
          color = if !button.enabled?
                    extension_button_disabled_color
                  elsif on
                    EXTENSION_BUTTON_ON_TEXT
                  else
                    extension_button_text_color
                  end
          draw_text(button.label, b.x + (b.w - label_w) // 2,
            b.y + (b.h - EXTENSION_FONT_SIZE) // 2, EXTENSION_FONT_SIZE, color)
        end
      end

      # Is this the button for the extension the note actually has?
      #
      # Compared through `SyntaxHighlighter.language` rather than by
      # string equality, so a note whose extension is `"cr"`, `".CR"` or
      # `"Crystal"` -- all of which `burl-mcp` can write and all of which
      # colour identically -- lights the `.cr` button rather than none of
      # them. The alternative is a control that says "no extension" about
      # a note that visibly has one.
      #
      # `none` is the button for a note with no extension at all, which
      # is why that arm is asked first: `#language` answers `SHARED` for
      # nil *and* for an unrecognised string, so testing the profile
      # alone would light `none` for a note whose extension is `.rb`.
      private def extension_button_current?(button : RaylibWidgets::Button) : Bool
        current = @body_extension
        return current.nil? if button.action == EXTENSION_NONE_ACTION
        return false unless current
        RaylibWidgets::SyntaxHighlighter.language(current) ==
          RaylibWidgets::SyntaxHighlighter.language(button.label)
      end

      # --- clicks --------------------------------------------------------

      # A left-click in the EXTENSION section: true when it was one of
      # the six buttons, false for anything else so the caller carries on
      # routing.
      #
      # Dispatched through `@actions` by name, the same way the
      # rich-text toolbar, the REFLOW row, the settings panel and the
      # File menu route their entries, and the `raise` is the same one
      # `app_reflow.cr` carries: a button naming an action the table does
      # not have is a build error waiting to be a silent no-op.
      def handle_extension_click(px : Int32, py : Int32) : Bool
        return false unless extension_section_visible?
        place_extension_buttons!
        action = @extension_row_one.click(px, py) || @extension_row_two.click(px, py)
        return false unless action
        unless act = @actions[action]?
          raise "burl: extension button #{action.inspect} has no matching action"
        end
        act.call
        true
      end

      # --- the verb --------------------------------------------------------

      # Give the selected note an extension, or take its extension away.
      #
      # Structurally `#set_selected_format!` next door, minus the body
      # flush: that method flushes first because `#flush_body!` decides
      # what to write from `@body_format`, so a flush afterwards would
      # apply the new format's rules to the old format's edit. Nothing
      # about `#flush_body!` reads `extension`, so there is no such
      # ordering hazard here and no reason to make an unrelated write.
      #
      # A no-op on the extension the note already has, so clicking the
      # lit button costs nothing -- notably not an `updated_at` bump via
      # schema.sql's `notes_set_updated_at`, which now watches this
      # column and would hand one to every note whose button was clicked
      # twice. The same guard `#set_selected_format!` opens with, for the
      # same reason.
      #
      # **The body is never rewritten, in either direction.** There is
      # nothing to rewrite: an extension changes which keyword table the
      # tokenizer reads, and not one byte of what it reads. The stronger
      # form of that rule -- that switching *format* into and out of
      # `'code'` adds no comment markers and strips no fences -- lives on
      # `#set_selected_format!`, which `'code'` obeys by doing nothing
      # special.
      def set_selected_extension!(extension : String?) : Nil
        return unless row = @tree.selected_row
        id = row.item.id
        return if row.item.extension == extension

        # Named when another program's lock refuses it (plan 285,
        # lane-busy2: probe P2 found it refused through the frame's
        # backstop, which says only "could not make that change").
        return unless refusing("change the extension") { @notes.set_extension(id, extension) }

        # `Note` is an immutable struct and the tree holds a snapshot of
        # them, so the row this method was handed still says the old
        # extension -- and the next draw reads its lit button from
        # exactly that row. Same re-snapshot `#set_selected_format!` and
        # `#flush_body!` do after a write, and for the same reason.
        @tree.replace_items(@notes.all)
        # `#sync_body_to_selection!` will not fix `@body_extension` for
        # us: it returns early when the selected id has not changed,
        # which is exactly this case. Same hand-correction
        # `#set_selected_format!` makes to `@body_format` one line over,
        # and for the same reason -- the pane reads the ivar, not the
        # row.
        @body_extension = extension if id == @body_note_id
        # The `.burl` on disk now disagrees with SQLite about this note,
        # same as every other structural edit -- announce it to the tail
        # autosaver rather than waiting for the next body edit.
        @tail_autosaver.edited
      end

      # The highlighting profile the body pane should tokenise under, or
      # `nil` for a note that is not code.
      #
      # This is the whole of what `'code'` means to the renderer, and it
      # is deliberately this small. **A code note is a note whose entire
      # body is one fenced block** -- so there is no new rendering path
      # here, only the existing one told which language it is in without
      # a fence line to read it off. `BodyTokens.for_lines` already
      # tokenises the inside of a fence with a profile
      # (`SyntaxHighlighter.tokenize_code`, ticket #157) and already
      # resolves a tag through `#language` (ticket #160's first half);
      # what a code note changes is only where the tag comes from.
      #
      # `#language` normalises, so `".cr"`, `"cr"` and `"Crystal"` all
      # arrive at one profile, and anything unrecognised -- or nothing at
      # all -- arrives at `SHARED`, which is byte-for-byte the rules an
      # untagged fence gets. A code note therefore degrades to exactly
      # today's colouring rather than to none.
      def code_language : RaylibWidgets::SyntaxHighlighter::Language?
        return nil unless @body_format == "code"
        RaylibWidgets::SyntaxHighlighter.language(@body_extension)
      end
    end
  end
end
