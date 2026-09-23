require "./app"

module Burl
  module UI
    # #525's guidance section: the block above the body text that says
    # what a model reading this note has been told to do, and the strip
    # at the bottom that is how a person agrees to it.
    #
    # `backend/src/burl/guidance.cr` holds the storage, the cascade and
    # the acceptance; what is here is the App's own state (is the
    # section expanded, has the strip been waved away for this note),
    # the geometry, the input and the drawing -- the same "one surface's
    # own state, drawing and manifest support in its own reopened-class
    # file" split `app_empty_state.cr`, `app_footer.cr` and
    # `app_shader_offer.cr` already follow.
    #
    # ## Two surfaces, one record
    #
    # `App::GuidanceView` is refreshed once per frame in
    # `#refresh_guidance_view!` and both surfaces read it. They must
    # never disagree: the section says in words whether this note is
    # accepted and the strip offers the button, and a frame where those
    # two differ is a person pressing Accept on a note that already is.
    #
    # ## The section is RESERVED, not floated -- and so is the strip
    #
    # The section's height enters `#body_text_top` through
    # `#guidance_section_top`, so the body text starts below it and no
    # line is drawn under it. The strip comes out of `#content_h`
    # exactly as `SHADER_OFFER_H` does, so no pane is drawn under that
    # either. Neither needs the render harness's occlusion mechanism,
    # which exists because a covered row is a row the rules cannot
    # assert ink for.
    #
    # **Both are exactly zero pixels when there is nothing to say**:
    # `#guidance_section_rows` and `#guidance_offer_h` return 0, the
    # draws return before drawing, and every frame of a notebook with no
    # guidance in it is byte-identical to one from before this feature.
    # That is the requirement the design was chosen to meet rather than
    # a happy property of it.
    #
    # ## Why the strip is at the bottom and looks like the shader offer
    #
    # Paul, ruling on a header button: *"bottom like the shader offer
    # same shape lets not be special."* Accepting guidance and trusting
    # a file's GLSL are the same kind of act -- agreeing that something
    # somebody else wrote may act on your behalf -- so they get the same
    # affordance in the same place, and the safe answer sits under the
    # reflex for the same reason.
    class App
      # The section's chrome. Fixed, not derived from `ROW_HEIGHT` or
      # the document font, for `FOOTER_H`'s reason: this is chrome, and
      # the note's font grid is not its business. The LINES inside it
      # are the document's text and do use the body font.
      GUIDANCE_HEADER_H = 20
      GUIDANCE_PAD      =  6
      GUIDANCE_FONT     = 13

      # The strip at the bottom, the shader offer's numbers exactly --
      # not similar to them, the same, because "lets not be special"
      # means a person cannot tell the two surfaces apart by eye.
      GUIDANCE_OFFER_H         = 28
      GUIDANCE_OFFER_FONT_SIZE = 14
      GUIDANCE_OFFER_BTN_GAP   =  6
      GUIDANCE_OFFER_BTN_PAD   =  8
      GUIDANCE_OFFER_BTN_H     = 20
      GUIDANCE_OFFER_PAD       = 10

      # At most a third of the body pane, and the cap is a layout
      # decision rather than a safety one.
      #
      # An expanded section shrinks `#body_visible_rows`, which floors
      # at 1 -- so without a cap a long guidance block on a short window
      # could leave one row of the note visible. A section that can hide
      # the note is worse than one that has to scroll inside itself.
      #
      # It is a fraction rather than a row count because the failure is
      # proportional: the same eight lines are fine on a tall window and
      # are the whole pane on a short one.
      GUIDANCE_MAX_PANE_FRACTION = 3

      # --- state ----------------------------------------------------------

      # Collapsed by default, per note. Expanding is how you READ it;
      # agreeing is the strip, and Paul ruled those are two acts.
      @guidance_expanded = Set(Int64).new

      # Waved away for this note, this session. Per NOTE rather than per
      # file, unlike `@shader_offer_dismissed`: the shader question is
      # asked once about a whole `.burl`, and this one is asked again
      # about every note you walk onto. Dismissing on one note and
      # having it stay dismissed on the next would hide the prohibition
      # you had not seen yet.
      @guidance_dismissed = Set(Int64).new

      # The strip's buttons as drawn, for the manifest -- filled at
      # paint time and emptied when the strip is not up, so the
      # manifest can never claim a rectangle the frame does not carry.
      @drawn_guidance_offer_buttons = [] of ShaderOfferButton

      # Expanded is keyed on the TREE's selection, not on
      # `@guidance_view.note_id`, and that is not a stylistic choice.
      #
      # `@guidance_view` is refreshed in `#update_after_layout`, which
      # runs inside the frame loop. `BURL_UI_SCRIPT` dispatches through
      # `#build_actions` in `#run_script`, which completes BEFORE frame
      # 1 -- so a scripted `toggle-guidance-section` fires while the
      # view is still nil, returns early, and the frame photographs a
      # section that was never opened.
      #
      # Measured rather than reasoned: the first run of
      # `guidance-section-open` drew a collapsed header with the toggle
      # in its script. It looked exactly like a toggle that does not
      # work, which is what somebody would have gone looking for.
      #
      # The tree's selection is available at script time, so keying on
      # it makes the scripted path and the pointer path the same path.
      def guidance_expanded? : Bool
        return false unless id = @tree.selected_row.try(&.item.id)
        @guidance_expanded.includes?(id)
      end

      def toggle_guidance_section! : Nil
        return unless id = @tree.selected_row.try(&.item.id)
        if @guidance_expanded.includes?(id)
          @guidance_expanded.delete(id)
        else
          @guidance_expanded << id
        end
      end

      # --- the section above the text --------------------------------------

      # Shown when there is something true to say: this note carries
      # guidance of its own, or it inherits some, or the cascade is
      # blocked.
      #
      # Not shown for a note with nothing anywhere -- that frame has no
      # question in it, and a section saying "no guidance" on every note
      # in a notebook that uses none is chrome charging rent.
      def guidance_section_shown? : Bool
        return false unless view = @guidance_view
        !view.own.empty? || view.inherits || !view.blocked.nil?
      end

      # The lines the section draws when open, ALREADY WRAPPED to the
      # pane -- so the height below and the draw loop count the same
      # list rather than two lists that agree until a sentence is long.
      #
      # Wrapped rather than truncated, because this is text somebody has
      # to READ before pressing Accept. The first frame of this section
      # drew `Never widen a public` and stopped at the pane edge: a
      # rule cut in half, which is worse than no rule shown at all,
      # since the half that survives can invert the meaning of the half
      # that does not.
      #
      # `#wrap_source_rows` is the body pane's own wrapper, reused
      # rather than reimplemented -- a second wrapper is a second set of
      # break decisions, and the guidance would then wrap differently
      # from the note under it in the same pane at the same width.
      #
      # **"None of its own", never "no guidance".** A note that inherits
      # a prohibition from three levels up is governed by it, and "no
      # guidance" would be the note view actively denying something
      # true. The gutter mark is deliberately silent about inheritance;
      # silence is not a denial.
      def guidance_section_lines : Array(String)
        return [] of String unless view = @guidance_view
        return ["(none of its own)"] if view.own.empty?
        _, _, w, _ = guidance_header_bounds
        width = {w - 2 * GUIDANCE_PAD, 1}.max
        size = @settings.font_size
        out = [] of String
        view.own.each do |line|
          wrap_source_rows(line, width, size).each do |from, to|
            out << line[from...to]
          end
        end
        out
      end

      # The section's height: the header, the lines when it is open, and
      # the air under them -- capped.
      #
      # **The same list the draw loop counts, editing included.** While
      # `Mode::EditGuidance` is up the rows come from the BUFFER, so a
      # line typed into it reserves its space in the same frame it
      # appears. Counting the database's rows here would leave a new
      # line drawn past the reserved height -- clipped, with the caret
      # in it, which is the caret disappearing as you type.
      def guidance_section_h : Int32
        return 0 unless guidance_section_shown?
        return GUIDANCE_HEADER_H unless guidance_expanded?
        rows = @mode == Mode::EditGuidance ? guidance_edit_lines : guidance_section_lines
        want = GUIDANCE_HEADER_H + rows.size * ROW_HEIGHT + GUIDANCE_PAD
        {want, guidance_section_max_h}.min
      end

      # The cap, in pixels, and never less than the header: a pane too
      # short to hold even the collapsed header would otherwise make the
      # section negative-height, and a clamped-to-zero section is one
      # whose own toggle draws nothing.
      private def guidance_section_max_h : Int32
        {content_h // GUIDANCE_MAX_PANE_FRACTION, GUIDANCE_HEADER_H}.max
      end

      # ...and in `ROW_HEIGHT` rows, rounded up, which is what
      # `#body_text_top` adds and `#body_visible_rows` subtracts. Zero
      # when the section is not shown, so every other frame is unmoved.
      #
      # `#virtual_header_rows` is the precedent and this is a copy of
      # it, deliberately: two blocks above the text measured in
      # different units is how they end up disagreeing about where the
      # text starts.
      def guidance_section_rows : Int32
        return 0 unless guidance_section_shown?
        (guidance_section_h + ROW_HEIGHT - 1) // ROW_HEIGHT
      end

      # Where the section itself starts: the end of everything above it,
      # which is what `#body_text_top` used to be.
      def guidance_section_top : Int32
        TEXT_TOP + (rich_toolbar_reserved? ? RICH_TOOLBAR_H : 0) +
          virtual_header_rows * ROW_HEIGHT
      end

      # The header's rectangle -- the band a press toggles.
      def guidance_header_bounds : Tuple(Int32, Int32, Int32, Int32)
        {body_text_x, guidance_section_top,
         @body_pane_x + @body_pane_width - body_text_x, GUIDANCE_HEADER_H}
      end

      # Is this point in the header band? False whenever the section is
      # not shown, so a caller never has to ask both -- `#shader_offer_button_at`'s
      # contract, and the reason the press arm above is one `elsif`.
      def guidance_header_at?(px : Int32, py : Int32) : Bool
        return false unless guidance_section_shown?
        x, y, w, h = guidance_header_bounds
        px >= x && px < x + w && py >= y && py < y + h
      end

      # What the header says. ASCII only, for `app_empty_state.cr`'s
      # reason: `Fonts.load` rasterises raylib's default 95-glyph set
      # and anything outside it draws as a tofu box.
      def guidance_header_text : String
        return "" unless view = @guidance_view
        marker = guidance_expanded? ? "v" : ">"
        state = if view.blocked
                  "not accepted"
                elsif view.accepted
                  "accepted"
                else
                  "" # nothing to accept: it inherits nothing and owns nothing unread
                end
        label = view.own.empty? ? "GUIDANCE - none of its own" : "GUIDANCE"
        state.empty? ? "#{marker} #{label}" : "#{marker} #{label} - #{state}"
      end

      # --- drawing the section ---------------------------------------------

      # Zero pixels and no region when there is nothing to say, which is
      # what keeps a guidance-free notebook's frames identical to what
      # they were before this feature.
      def draw_guidance_section : Nil
        return unless guidance_section_shown?
        x, y, w, h = guidance_header_bounds
        # The header's own rule along the bottom, so the section reads
        # as a band the text starts under rather than as two lines that
        # happen to be above it. `draw_hrule` rather than a line
        # primitive: `checks.burl-gl-primitives` refuses anything whose
        # coverage is decided by a device-space tie-break.
        draw_text(guidance_header_text, x, y + (h - GUIDANCE_FONT) // 2,
          GUIDANCE_FONT, Palette.muted)
        draw_hrule(x, y + h - 1, w, Palette.muted)
        # Recorded whether open or shut. The rectangle IS the control --
        # a press anywhere in the band toggles -- so the manifest has to
        # carry it for the frame to be checkable, and a region that
        # appeared only when expanded would be missing from exactly the
        # frames where somebody is about to click it.
        record_region("body.guidance", x, y, w, guidance_section_h)
        return unless guidance_expanded?
        line_y = y + h + 1
        limit = y + guidance_section_h
        editing = @mode == Mode::EditGuidance
        # One list for both states. While editing it is the BUFFER, so
        # a keystroke shows immediately; otherwise it is the database.
        # Reading the note's rows mid-edit would draw the last saved
        # version under a caret standing in the new one.
        lines = editing ? guidance_edit_lines : guidance_section_lines
        lines.each_with_index do |line, i|
          # Clipped by the cap rather than scrolled: the section is
          # capped at a third of the pane, and a line starting past the
          # cap is not drawn. Scrolling inside the section is a second
          # scrollable surface in a pane that already has one, and #525
          # is not the ticket that buys it.
          break if line_y + ROW_HEIGHT > limit
          draw_text(line, x + GUIDANCE_PAD, line_y, @settings.font_size, Palette.muted)
          # The caret, on the row the cursor's LOGICAL line maps to.
          #
          # `guidance_edit_lines` wraps, so a logical line can occupy
          # several drawn rows and this puts the caret on the first of
          # them. That is a known coarseness rather than an oversight:
          # the motions are logical-line motions for the reason
          # `#update_edit_guidance` gives, so a caret drawn per visual
          # row would be more precise than the thing it tracks.
          if editing && i == guidance_caret_row
            cx = x + GUIDANCE_PAD + measure_text(line[0, {guidance_caret_col, line.size}.min],
              @settings.font_size)
            Raylib.draw_rectangle(cx, line_y, 2, @settings.font_size, Palette.marker)
          end
          line_y += ROW_HEIGHT
        end
      end

      # --- the accept strip ------------------------------------------------

      # Up when this note's cascade is blocked by something a person can
      # DO something about, and not waved away.
      #
      # `Unreadable` is deliberately included: there is nothing to
      # accept, and the strip says so with only the dismiss button. A
      # note whose guidance object cannot be read is the fail-closed
      # case, and a surface that went quiet for it would be the one
      # place this feature stops telling the truth.
      def guidance_offer_visible? : Bool
        return false unless view = @guidance_view
        return false unless view.blocked
        !@guidance_dismissed.includes?(view.note_id)
      end

      # Zero when absent, so `#content_h` is the expression it always
      # was and no pane moves. One definition, so "the strip is showing"
      # and "the layout is one strip shorter" cannot get out of step --
      # `#shader_offer_h`'s rule and `#rich_toolbar_reserved?`'s.
      def guidance_offer_h : Int32
        guidance_offer_visible? ? GUIDANCE_OFFER_H : 0
      end

      # `{x, y, w, h}` -- full width, stacked ABOVE the shader offer and
      # the search drawer.
      #
      # Defined against `#footer_y` rather than `#content_h`, because
      # `#content_h` is defined against this and the loop would close.
      # The two strips below it are subtracted here for the same reason
      # `#search_drawer_bounds` subtracts `#shader_offer_h`: each strip
      # sits above the ones nearer the footer, and the chain is written
      # the same way on both ends of the window.
      def guidance_offer_bounds : Tuple(Int32, Int32, Int32, Int32)
        {0, footer_y - shader_offer_h - search_drawer_h - GUIDANCE_OFFER_H,
         @window_w, GUIDANCE_OFFER_H}
      end

      # What the strip says. It names the note whose guidance is
      # blocking, which is often NOT the note on screen: the level
      # standing between this note and a readable cascade may be three
      # ancestors up, and accepting THAT is what unblocks reading here.
      #
      # `Blocked#reason` is built on the record in the backend so the
      # sentence is written once for the CLI, the MCP and this.
      def guidance_offer_message : String
        return "" unless view = @guidance_view
        return "" unless blocked = view.blocked
        blocked.reason
      end

      # The buttons, right-aligned, laid out from the right edge inward
      # -- `#shader_offer_buttons`'s layout exactly.
      #
      # **"Not now" is the rightmost, and here it matters more than it
      # does there.** The right-hand end is where a confirming click
      # goes by reflex, and the confirming click is the one that tells a
      # model it may act on somebody else's instructions. Putting the
      # safe answer under the reflex costs a deliberate user one moment
      # of aim.
      #
      # An `Unreadable` block offers no Accept at all. There is nothing
      # to accept -- the object behind the rows cannot be read -- and a
      # button that could only fail is worse than its absence.
      def guidance_offer_buttons : Array(ShaderOfferButton)
        return [] of ShaderOfferButton unless view = @guidance_view
        return [] of ShaderOfferButton unless blocked = view.blocked
        _, bar_y, bar_w, _ = guidance_offer_bounds
        y = bar_y + (GUIDANCE_OFFER_H - GUIDANCE_OFFER_BTN_H) // 2
        specs = [] of Tuple(String, String)
        unless blocked.kind.unreadable?
          specs << {"Accept guidance", "accept-guidance"}
        end
        specs << {"Not now", "dismiss-guidance-offer"}
        widths = specs.map do |spec|
          measure_text(spec[0], GUIDANCE_OFFER_FONT_SIZE) + 2 * GUIDANCE_OFFER_BTN_PAD
        end
        total = widths.sum + GUIDANCE_OFFER_BTN_GAP * (widths.size - 1)
        x = bar_w - GUIDANCE_OFFER_PAD - total
        buttons = [] of ShaderOfferButton
        specs.each_with_index do |spec, i|
          buttons << ShaderOfferButton.new(spec[0], spec[1], x, y, widths[i],
            GUIDANCE_OFFER_BTN_H)
          x += widths[i] + GUIDANCE_OFFER_BTN_GAP
        end
        buttons
      end

      # The button under the point, or nil -- including nil whenever the
      # strip is not up, so a caller never has to check both. Same
      # contract as `#shader_offer_button_at`.
      def guidance_offer_button_at(px : Int32, py : Int32) : ShaderOfferButton?
        return nil unless guidance_offer_visible?
        guidance_offer_buttons.find do |b|
          px >= b.x && px < b.x + b.w && py >= b.y && py < b.y + b.h
        end
      end

      # Drawn after the panes and before the footer, exactly where
      # `#draw_shader_offer` is drawn and for its reason: nothing is
      # under it, because it is reserved out of `#content_h` rather than
      # floated over anything.
      def draw_guidance_offer : Nil
        unless guidance_offer_visible?
          # Emptied rather than left stale. The manifest reports the
          # frame that was drawn, and a dismissed strip still listing
          # its buttons would be the manifest claiming clickable
          # rectangles that are not on screen.
          @drawn_guidance_offer_buttons = [] of ShaderOfferButton
          return
        end
        x, y, w, h = guidance_offer_bounds
        Raylib.draw_rectangle(x, y, w, h, SHADER_OFFER_BG)
        draw_hrule(x, y, w, SHADER_OFFER_LINE)
        buttons = guidance_offer_buttons
        @drawn_guidance_offer_buttons = buttons
        record_region("guidance_offer", x, y, w, h)
        text_limit = (buttons.first?.try(&.x) || (x + w)) - GUIDANCE_OFFER_PAD
        text_x = x + GUIDANCE_OFFER_PAD
        text_y = y + (h - GUIDANCE_OFFER_FONT_SIZE) // 2
        message = Footer.truncate(guidance_offer_message, {text_limit - text_x, 0}.max) do |candidate|
          measure_text(candidate, GUIDANCE_OFFER_FONT_SIZE)
        end
        draw_text(message, text_x, text_y, GUIDANCE_OFFER_FONT_SIZE, SHADER_OFFER_TEXT)
        buttons.each do |button|
          Raylib.draw_rectangle(button.x, button.y, button.w, button.h, SHADER_OFFER_BTN_BG)
          draw_thin_outline(button.x, button.y, button.w, button.h, SHADER_OFFER_LINE)
          label_w = measure_text(button.label, GUIDANCE_OFFER_FONT_SIZE)
          draw_text(button.label,
            button.x + (button.w - label_w) // 2,
            button.y + (button.h - GUIDANCE_OFFER_FONT_SIZE) // 2,
            GUIDANCE_OFFER_FONT_SIZE, SHADER_OFFER_TEXT)
        end
      end

      # The press, `#update_shader_offer`'s shape: swallow anything
      # landing in the strip so a click on its background does not fall
      # through to whatever the pane above would have done with it.
      private def update_guidance_offer : Bool
        return false unless guidance_offer_visible?
        return false unless Raylib::MouseButton::Left.pressed?
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        x, y, w, h = guidance_offer_bounds
        return false unless mx >= x && mx < x + w && my >= y && my < y + h
        if overlay = modal_overlay_bounds
          ox, oy, ow, oh = overlay
          return false if mx >= ox && mx < ox + ow && my >= oy && my < oy + oh
        end
        if button = guidance_offer_button_at(mx, my)
          @actions[button.action].call
        end
        true
      end

      # --- the two decisions -------------------------------------------

      # Accepts the BLOCKING level, which is often not the note on
      # screen. `Guidance#accept!` reads the hash itself rather than
      # taking one from here, so a stale view cannot accept a version
      # nobody is looking at.
      #
      # **Reads the database, not `@guidance_view`, and the rule is
      # general: no guidance action may read a post-layout view.**
      # `@guidance_view` is built in `#update_after_layout`;
      # `#run_script` finishes before frame 1, so anything gated on it
      # returns early for every scripted run and the frame photographs a
      # surface that was never touched.
      #
      # This one is not reachable from a script TODAY -- the only way in
      # is a press on a strip that exists in a drawn frame -- so it was
      # not broken, it was untestable. A scenario ending
      # `...,accept-guidance` would have done nothing at all and
      # recorded a golden faithfully showing that nothing happened.
      # Two of these were found by cropping frames; these two were found
      # by running the rule against the list of new actions instead.
      def accept_guidance! : Nil
        return unless id = @tree.selected_row.try(&.item.id)
        guidance = Burl::Guidance.new(@db.db)
        return unless blocked = guidance.cascade(id).blocked
        return if blocked.kind.unreadable?
        return unless target = @notes.resolve_stable_id(blocked.note_stable_id)
        guidance.accept!(target)
        # Re-read rather than assume. `#accept!` can return nil -- the
        # rows can have gone between the frame that drew the button and
        # the press -- and a view patched by hand here would report
        # accepted for a note the database does not.
        refresh_guidance_marks!
      end

      # Waved away for this note, this session. Not persisted: a
      # dismissal that survived a restart would mean opening a notebook
      # with a prohibition already hidden, which is the one state this
      # surface exists to stop somebody arriving at without noticing.
      #
      # Keyed on the selection for the reason above.
      def dismiss_guidance_offer! : Nil
        return unless id = @tree.selected_row.try(&.item.id)
        @guidance_dismissed << id
      end

      # --- editing in place ------------------------------------------------

      # The guidance buffer. Its own `TextEditor` rather than a second
      # use of `@body_editor`, because the two hold different documents
      # and flush to different tables -- sharing one would mean a note's
      # body and its guidance could not both be mid-edit, and worse,
      # that a mistaken flush writes one into the other.
      @guidance_editor = RaylibWidgets::TextEditor.new

      # Entering. Expands first: you cannot type into a section you
      # cannot see, and an edit mode whose surface is collapsed is a
      # keystroke going somewhere invisible.
      #
      # Loads from the DATABASE, not from `@guidance_view`, and this is
      # the second method to need that correction. `@guidance_view` is
      # built in `#update_after_layout`, inside the frame loop;
      # `BURL_UI_SCRIPT` dispatches through `#build_actions` in
      # `#run_script`, which finishes BEFORE frame 1. A method gated on
      # the view returns early for every scripted run, and the frame
      # photographs a surface that was never entered.
      #
      # `#toggle_guidance_section!` had the identical bug and was fixed
      # first; this one was written afterwards, one screen away, and
      # inherited it anyway. Both are keyed on the tree's selection now,
      # which exists at script time and at pointer time alike.
      #
      # Loading the note's OWN lines, never the cascade: an inherited
      # rule belongs to the ancestor that wrote it, and editing it here
      # would write a copy while leaving the original still governing.
      def enter_guidance_editor! : Nil
        return unless id = @tree.selected_row.try(&.item.id)
        @guidance_expanded << id
        own = Burl::Guidance.new(@db.db).of(id).map(&.text)
        @guidance_editor = RaylibWidgets::TextEditor.new(own.join("\n"))
        @mode = Mode::EditGuidance
      end

      # Leaving, which is the only place the write happens.
      #
      # **`Guidance#set` re-hashes the guidance object, so an edit
      # UN-ACCEPTS it** -- the acceptance row names a hash and the hash
      # has moved. That is the whole point rather than a side effect: a
      # person who agreed to one set of instructions has not agreed to
      # the next one, and the strip comes back on its own to say so.
      #
      # Blank lines are dropped. A guidance line is a rule, an empty
      # rule is not one, and keeping them would make the object's hash
      # depend on trailing newlines somebody cannot see.
      def leave_guidance_editor! : Nil
        return unless id = @tree.selected_row.try(&.item.id)
        lines = @guidance_editor.text.lines.map(&.strip).reject(&.empty?)
        Burl::Guidance.new(@db.db).set(id, lines)
        @mode = Mode::Tree
        # Re-read rather than patch: the marks, the section and the
        # strip all derive from the database, and a view edited by hand
        # here would disagree with it until the next frame refreshed it
        # anyway.
        refresh_guidance_marks!
      end

      private def update_edit_guidance : Nil
        if Raylib::KeyboardKey::Escape.pressed?
          leave_guidance_editor!
          return
        end
        if Raylib::KeyboardKey::Enter.pressed?
          @guidance_editor.insert_char('\n')
          return
        end
        if Raylib::KeyboardKey::Backspace.pressed?
          @guidance_editor.delete_backward
          return
        end
        @guidance_editor.move_left if Raylib::KeyboardKey::Left.pressed?
        @guidance_editor.move_right if Raylib::KeyboardKey::Right.pressed?
        # **Up and down move by LOGICAL line, not by visual row, and
        # that is a deliberate refusal of the widget's own motion.**
        #
        # `TextEditor#move_up` takes a `WrapSpec`, and a bare `Int32`
        # there means COLUMNS (`text_editor.cr:401` turns it into
        # `WrapWidth.columns`). This section wraps by MEASURED PIXELS,
        # through `#wrap_source_rows`, because burl's font is not
        # monospace and a column wrap would draw ragged. So the two
        # disagree about where a row ends, and a caret moved by one
        # arithmetic over text drawn by another is the
        # cursor-misalignment bug this codebase has found by hand twice.
        #
        # Logical-line motion has no such disagreement: it does not ask
        # where a row ends. It is also what a person expects in a block
        # of three or four rules, each one a line.
        if Raylib::KeyboardKey::Up.pressed? || Raylib::KeyboardKey::Down.pressed?
          step = Raylib::KeyboardKey::Up.pressed? ? -1 : 1
          lines = @guidance_editor.text.lines
          cur = @guidance_editor.cursors.first.cursor
          row = (cur.row + step).clamp(0, {lines.size - 1, 0}.max)
          col = {cur.col, lines[row]?.try(&.size) || 0}.min
          @guidance_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row: row, col: col))
        end
      end

      # What the section shows while it is being edited: the buffer, not
      # the database.
      #
      # One method for both states so the draw loop cannot show stale
      # rows mid-edit -- the same reason `#body_text` reads the editor
      # rather than the note while `EditBody` is up.
      def guidance_edit_lines : Array(String)
        _, _, w, _ = guidance_header_bounds
        width = {w - 2 * GUIDANCE_PAD, 1}.max
        size = @settings.font_size
        out = [] of String
        @guidance_editor.text.each_line do |line|
          wrap_source_rows(line, width, size).each { |from, to| out << line[from...to] }
        end
        out.empty? ? [""] : out
      end

      # Which DRAWN row the caret's logical line starts on, and the
      # column within that logical line.
      #
      # Two methods rather than a tuple because they are read in
      # different places and one of them is inside a loop; and computed
      # from the same wrap the drawing uses, so they cannot disagree.
      def guidance_caret_row : Int32
        cur = @guidance_editor.cursors.first.cursor
        _, _, w, _ = guidance_header_bounds
        width = {w - 2 * GUIDANCE_PAD, 1}.max
        size = @settings.font_size
        row = 0
        @guidance_editor.text.lines.each_with_index do |line, i|
          return row if i == cur.row
          row += wrap_source_rows(line, width, size).size
        end
        row
      end

      def guidance_caret_col : Int32
        @guidance_editor.cursors.first.cursor.col
      end
    end
  end
end
