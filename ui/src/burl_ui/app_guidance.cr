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
        return false unless view = guidance_view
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
        return [] of String unless view = guidance_view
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

      # Is this point in the section's BODY -- inside the box, below
      # the header -- with the box open?
      #
      # **This is the gesture that makes "editable in place" reachable
      # by a person**, and it was missing. `edit-guidance` was in the
      # action table with no key and no click on it, so the only way
      # into the editor was a scripted step dispatching the action
      # directly. The render scenario passed and proved a path nobody
      # has.
      #
      # Found by driving the real binary on a real display, which is
      # the only instrument that can see it: a scenario reaches the
      # action table by construction, so "can a person do this" is not
      # a question it asks.
      #
      # Clicking the text is the right gesture for editing text, and it
      # keeps the two acts apart the way Paul asked: the HEADER toggles
      # (reading), the BODY edits, and neither accepts.
      def guidance_body_at?(px : Int32, py : Int32) : Bool
        return false unless guidance_section_shown? && guidance_expanded?
        x, y, w, h = guidance_header_bounds
        px >= x && px < x + w && py >= y + h && py < y + guidance_section_h
      end

      # The section as a whole -- header or text -- for the one caller
      # that needs to know the press is not the body's.
      #
      # **`Mode::EditBody` reaches presses through a different path than
      # `Mode::Tree` does**, and the guidance arms live in
      # `#handle_click`, which only the second one calls. Measured on a
      # real display: clicking the section's text from the tree entered
      # the editor; the identical click while editing the note's body
      # changed nothing at all. A dead click, in the surface whose whole
      # promise is "editable in place".
      #
      # That is #327's shape exactly -- a gesture wired into one of two
      # press paths -- and it is the third time in this ticket that only
      # the real binary could see it. A render scenario dispatches
      # actions directly, so it cannot ask whether a person has a path.
      #
      # The fix is to tell `PressRoute` the press is not in the body
      # pane, rather than to add an arm: the table already routes an
      # outside-the-pane press to `LeaveAndClick`, which leaves the
      # editor and calls `#handle_click` -- where the two guidance arms
      # already are. One expression, and no second copy of the routing.
      def guidance_at?(px : Int32, py : Int32) : Bool
        guidance_header_at?(px, py) || guidance_body_at?(px, py)
      end

      # What the header says. ASCII only, for `app_empty_state.cr`'s
      # reason: `Fonts.load` rasterises raylib's default 95-glyph set
      # and anything outside it draws as a tofu box.
      #
      # **Disabled is said in WORDS, not by greying.** Paul asked to
      # watch this: disabled must not look actionable and must not look
      # like a control that is merely broken. The tree mark solved the
      # same shape by using two SHAPES rather than a colour and never
      # dimming either, and this is that answer in the vocabulary this
      # surface has -- the header is text, so the text says it. Greying
      # the block would be `.dimmed`, which is `desaturated`, which
      # this codebase's palette note says means "less than fully real"
      # -- and disabled guidance is entirely real. It is the one thing
      # a person needs to read in order to decide about enabling.
      #
      # The rules themselves stay in `Palette.muted`, the colour they
      # are in when the pin is on. A block that changed colour when it
      # stopped being in force would be saying the same thing twice,
      # once in a way somebody can read and once in a way they have to
      # be told.
      def guidance_header_text : String
        return "" unless view = guidance_view
        marker = guidance_expanded? ? "v" : ">"
        state = if (blocked = view.blocked) && blocked.kind.disabled?
                  "disabled"
                elsif view.blocked
                  "not accepted"
                elsif view.accepted
                  "accepted"
                else
                  "" # nothing to accept: it inherits nothing and owns nothing unread
                end
        label = view.own.empty? ? "GUIDANCE - none of its own" : "GUIDANCE"
        text = state.empty? ? "#{marker} #{label}" : "#{marker} #{label} - #{state}"
        # **Truncated to the box, because the header is where the state
        # word lives and a clipped state word is a wrong one.**
        #
        # Measured: `- disabled for this file` ran off the pane and
        # drew as `- disabled for this`, with the noun that says WHAT
        # is disabled missing. That is the half-a-sentence failure the
        # rules themselves hit earlier in this ticket, in the one line
        # a person reads to decide about enabling.
        #
        # The wording is short enough to fit now, so this truncation
        # should never fire. It is here because the next state word
        # will be written by somebody who cannot see this pane, and a
        # header that clips silently is indistinguishable from one that
        # says something shorter on purpose.
        _, _, hw, _ = guidance_header_bounds
        text = Footer.truncate(text, {hw - 2 * GUIDANCE_PAD, 0}.max) do |candidate|
          measure_text(candidate, GUIDANCE_FONT)
        end
        text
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
        editing = @mode == Mode::EditGuidance
        # **The one place the offset is applied**, and it is applied to
        # WHAT IS DRAWN rather than to where anything is. The box, its
        # header and its height are the same whatever this returns;
        # only the text inside moves. That is what keeps the note's own
        # text, its caret and eleven files of hit tests still while
        # somebody scrolls the block above them.
        rows = guidance_scrolled_rows
        first = @guidance_scroll.offset
        rows.each_with_index do |line, i|
          # **A `[[wiki link]]` in guidance draws as TEXT and is not a
          # link**, and this line is where that is true rather than
          # where it is enforced. `#draw_text` is a raw glyph draw with
          # no parsing in it, and this loop never adds to
          # `@drawn_body_links`, which is the list `#body_link_at`
          # answers from -- so there is nothing to click and nothing
          # that resolves.
          #
          # Pinned rather than assumed because the hazard is specific
          # and the ticket names it: a link would make guidance depend
          # on a note that **may itself be unaccepted**, which is the
          # hole inversion arriving through a reference. An agent
          # following one would read rules from a level the cascade
          # deliberately withheld.
          #
          # The backend half holds the same line: `#accepted_text`
          # joins block objects' raw `.text`, and `Guidance#set` does
          # not call `#sync_links!` the way a note body's write does.
          # `guidance-wiki-link-as-text` is the frame.
          draw_text(line, x + GUIDANCE_PAD, line_y, @settings.font_size, Palette.muted)
          # The caret, on the row the cursor's LOGICAL line maps to --
          # offset into the window, because `#guidance_caret_row`
          # counts from the top of the whole block and this loop counts
          # from the top of what is showing. Comparing the two directly
          # would put the caret on the wrong row the moment the box is
          # scrolled, which is the same one-arithmetic-per-consumer bug
          # the section's own origin exists to prevent, one box in.
          if editing && (first + i) == guidance_caret_row
            cx = x + GUIDANCE_PAD + measure_text(line[0, {guidance_caret_col, line.size}.min],
              @settings.font_size)
            Raylib.draw_rectangle(cx, line_y, 2, @settings.font_size, Palette.marker)
          end
          line_y += ROW_HEIGHT
        end
        draw_guidance_scroll_hint(x, y + h + 1, w, guidance_section_h - h - 1)
      end

      # A 2px thumb down the right edge, showing which part of the block
      # is on screen. Drawn only when the box can actually scroll, so a
      # section that fits carries no furniture.
      #
      # **Without it a clipped block and a complete one look identical**,
      # and the person is being asked to agree to the whole thing. That
      # is the difference between a box that scrolls and a box that
      # hides text, which is what Paul called idiotic, correctly.
      #
      # **The thumb alone, with no track behind it.** A track wants a
      # fainter grey than `muted` and there is no such role: `.dimmed`
      # is `desaturated`, which this file's own note says means "less
      # than fully real" and is the wrong thing to say about a
      # scrollbar. `palette.cr` is explicit that a colour outside the
      # scheme is not derived by eye (#164/#172), so the choice is a
      # thumb with no track rather than a new grey. It reads as a
      # position indicator either way.
      #
      # Filled rectangles on integer bounds: `burl-gl-primitives`
      # refuses anything whose coverage is decided by a device-space
      # tie-break.
      private def draw_guidance_scroll_hint(x : Int32, y : Int32, w : Int32,
                                            track_h : Int32) : Nil
        return if @guidance_scroll.max_offset.zero?
        return if track_h <= 0
        start, len = @guidance_scroll.thumb(track_h)
        Raylib.draw_rectangle(x + w - GUIDANCE_PAD, y + start, 2, {len, 2}.max,
          Palette.muted)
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
        return false unless view = guidance_view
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
        return "" unless view = guidance_view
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
        return [] of ShaderOfferButton unless view = guidance_view
        return [] of ShaderOfferButton unless blocked = view.blocked
        _, bar_y, bar_w, _ = guidance_offer_bounds
        y = bar_y + (GUIDANCE_OFFER_H - GUIDANCE_OFFER_BTN_H) // 2
        specs = [] of Tuple(String, String)
        # **No Accept for `Unreadable` and none for `Disabled`, and the
        # reasons are different.**
        #
        # Unreadable: there is nothing to accept -- the object behind
        # the rows cannot be read, so there is no hash to record.
        #
        # Disabled: there is something to accept and accepting it would
        # change nothing, because the pin is a separate switch and is
        # off. A button that records an acceptance while the guidance
        # stays out of force is the worst of the three states this
        # feature has: the person has agreed, the strip goes away, and
        # nothing they agreed to is in effect. Offering it would be the
        # control-that-does-nothing failure #510 cost two days.
        #
        # What turns it on is pinning `guidance_enable`, which is a
        # file setting and not this strip's business -- the strip's
        # message names the pin so the next action is findable.
        unless blocked.kind.unreadable? || blocked.kind.disabled?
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
      # **Reads the database rather than the cached view, and the
      # reason has CHANGED -- this paragraph is history, not a live
      # justification.**
      #
      # It was written because `@guidance_view` did not exist before
      # frame 1, so a scripted run reached this and did nothing.
      # `#guidance_view` builds on demand now, so that hazard is gone
      # and reading it here would be correct.
      #
      # The direct read stays anyway, for a different and smaller
      # reason: this method WRITES, and a write should act on what the
      # database says at the moment of the press rather than on a view
      # built for a frame that has already been drawn. The rows can
      # have moved in between.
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
        # Same as `#leave_guidance_editor!`: a write that does not tell
        # the tail autosaver never reaches the file. Found by running
        # the question down the list of writers rather than waiting to
        # meet it -- accepting is the one place where "it looked like
        # it worked and did not persist" would be worst, because the
        # strip goes away and the next launch brings it back with no
        # explanation.
        @tail_autosaver.edited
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
      # Loads from the DATABASE, and the paragraph that used to be here
      # explained that `@guidance_view` did not exist before frame 1.
      # **That hazard is retired** -- `#guidance_view` builds on demand
      # now, after the same bug turned up a third time in
      # `#handle_guidance_wheel` and fixing it per-caller stopped being
      # defensible.
      #
      # The direct read stays because this loads an EDITING BUFFER, and
      # the buffer should start from what is stored rather than from a
      # view assembled for a frame that has already been drawn.
      #
      # Still the note's OWN lines, never the cascade: an inherited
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
        # **Tell the autosaver, or the edit never reaches the file.**
        #
        # `Guidance#set` commits to the connection; `Database#save` --
        # the WAL checkpoint and the lean-tail rebuild -- is what the
        # tail autosaver drives, and it only runs when something has
        # said `edited`. Nothing here said it.
        #
        # Measured on a real display: typed into the section, pressed
        # Escape, watched the new text appear in the box, and read the
        # `.burl` from another process 45 seconds later. The row was
        # unchanged. **The edit was visible and was not saved** -- which
        # is the worst shape this could have taken, because the app
        # tells you it worked.
        #
        # `#leave_body_editor!`'s path reaches the same saver through
        # `#flush_body!`; this one had no such path and needed its own.
        @tail_autosaver.edited
      end

      private def update_edit_guidance : Nil
        # **The THIRD wheel site, and it is the one #327 is a warning
        # about.** The CONTEXT column shipped scrolling everywhere
        # except while editing, because an arm was added to one
        # `Raylib.get_mouse_wheel_move` call and not the other -- and no
        # scenario could see it, since a scripted `*-wheel:` step calls
        # the handler directly and never reads the real wheel.
        #
        # This mode had no wheel read at all. A person scrolling the
        # guidance box, then typing in it, would have found the box
        # stopped scrolling at the moment they started editing it --
        # which is the exact shape of that bug, in the surface that
        # introduced the rule.
        wheel = Raylib.get_mouse_wheel_move
        handle_guidance_wheel(Raylib.get_mouse_x, Raylib.get_mouse_y, wheel)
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
        # **Up and down move by VISUAL ROW, matching the body editor.**
        #
        # This was logical-line motion, and the reason was real:
        # `TextEditor#move_up` takes a `WrapSpec` where a bare `Int32`
        # means COLUMNS (`text_editor.cr:401`), while this box wraps by
        # MEASURED PIXELS through `#wrap_source_rows`, because burl's
        # font is not monospace. Handing the widget a column count would
        # have been a caret moved by one arithmetic over text drawn by
        # another.
        #
        # The box now owns its own wrap, so the mapping is ours to do
        # and the divergence is not worth keeping: a caret that skips a
        # whole wrapped rule on one press, in a box that looks exactly
        # like the note under it where the same press moves one row, is
        # a difference somebody notices long before they work out why.
        #
        # `#guidance_row_positions` is the one wrap both the drawing and
        # this walk read -- the section's own version of the rule
        # `#body_text_top` enforces one level up.
        if Raylib::KeyboardKey::Up.pressed? || Raylib::KeyboardKey::Down.pressed?
          step = Raylib::KeyboardKey::Up.pressed? ? -1 : 1
          rows = guidance_row_positions
          cur = @guidance_editor.cursors.first.cursor
          here = rows.index { |r| r[0] == cur.row && r[1] <= cur.col && cur.col <= r[2] }
          here ||= rows.rindex { |r| r[0] == cur.row } || 0
          want = (here + step).clamp(0, {rows.size - 1, 0}.max)
          row, from, to = rows[want]
          # The column is kept as an OFFSET INTO THE VISUAL ROW, so
          # moving down a ragged block lands under the pointer rather
          # than at the start of a line.
          into = {cur.col - rows[here][1], 0}.max
          col = {from + into, to}.min
          @guidance_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row: row, col: col))
        end
        follow_guidance_caret!
        # **The character pump, and its absence is what made this mode
        # unable to type.**
        #
        # `#type_char` has had a `Mode::EditGuidance` arm since this
        # feature was written, and nothing called it: raylib queues
        # typed characters separately from key-press events, and a mode
        # that never drains the queue receives none of them.
        # `GetCharPressed` returns 0 once it is empty.
        #
        # Measured on a real display with the window's focus asserted:
        # typing five characters into the open editor changed ZERO
        # pixels. The dispatch existed, the arm existed, the mode was
        # live, and there was no pump.
        #
        # **This is `#draw_guidance_mark` again** -- written, reachable
        # in principle, called by nothing -- in a second place in the
        # same ticket. A typecheck cannot see it, a render scenario
        # cannot see it (a `type:` step calls `#type_char` directly,
        # which is the half that worked), and a golden records the text
        # not changing. Only the real binary can.
        while (ch = Raylib.get_char_pressed) != 0
          type_char(ch.chr)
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

      # Every visual row of the buffer as `{logical_row, from_col,
      # to_col}` -- the SAME wrap `#guidance_edit_lines` draws and
      # `#guidance_caret_row` counts.
      #
      # One walk, three consumers. The box's own instance of the rule
      # `#body_text_top` enforces one level up: a caret placed by one
      # wrap over text drawn by another is off by however much the two
      # disagree, and they disagree exactly where a line is long.
      #
      # **The caret and the text share ONE wrap, and they share it only
      # as long as nobody gives this box a second one.** That is the
      # invariant to protect here, the same way the cap is what keeps
      # `#guidance_section_h` invariant under scrolling. Three callers
      # read this walk -- the drawing, the arrow keys, and
      # `#guidance_caret_row` -- and the failure a fourth wrap would
      # cause is a caret moved by one arithmetic over text drawn by
      # another, off by exactly however much the two disagree, which is
      # wherever a line is long. It is the trap this avoided rather
      # than one it solved.
      def guidance_row_positions : Array(Tuple(Int32, Int32, Int32))
        _, _, w, _ = guidance_header_bounds
        width = {w - 2 * GUIDANCE_PAD, 1}.max
        size = @settings.font_size
        out = [] of Tuple(Int32, Int32, Int32)
        @guidance_editor.text.each_line.with_index do |line, row|
          wrap_source_rows(line, width, size).each { |from, to| out << {row, from, to} }
        end
        out << {0, 0, 0} if out.empty?
        out
      end

      # Which VISUAL row the caret is on, counted from the top of the
      # whole block -- the draw loop subtracts the scroll offset.
      #
      # Reads `#guidance_row_positions`, the same walk the arrows and
      # the drawing read. It used to do its own pass over the same
      # wrap, which is two implementations of one thing agreeing until
      # somebody edits one -- and the disagreement would show as a
      # caret one row off in a box where the text is right.
      def guidance_caret_row : Int32
        cur = @guidance_editor.cursors.first.cursor
        rows = guidance_row_positions
        rows.index { |r| r[0] == cur.row && r[1] <= cur.col && cur.col <= r[2] } ||
          rows.rindex { |r| r[0] == cur.row } || 0
      end

      def guidance_caret_col : Int32
        @guidance_editor.cursors.first.cursor.col
      end

      # --- scrolling inside the box ----------------------------------------

      # The section's own scroll, per note.
      #
      # **The offset is NEVER in `#guidance_section_h`'s arithmetic, and
      # that is the load-bearing property of this whole file.** The
      # height feeds `#guidance_section_rows`, which feeds
      # `#body_text_top`, which 18 sites read -- so a height that moved
      # while you scrolled would drag the note's text, its caret and
      # every hit test in eleven files along with it. You would be
      # scrolling one box and watching a different one move.
      #
      # It holds without a guard, and the cap is why:
      #
      #   below the cap  the box is exactly as tall as its content and
      #                  `#max_offset` is 0, so there is nothing to
      #                  scroll and nothing that could move
      #   at the cap     the height IS the cap, a constant -- so the
      #                  moment scrolling becomes possible the height
      #                  has already stopped being able to change
      #
      # **The instinct that breaks it is making the box grow to fit its
      # content.** That is the change to refuse; scrolling is what was
      # bought instead of it.
      #
      # A `Scrollbar` rather than a bare `Int32` because clamping an
      # offset by hand is a second implementation of `#max_offset` that
      # gets one end wrong -- usually the end you reach by scrolling
      # back up past the top.
      @guidance_scroll = RaylibWidgets::Scrollbar.new

      # Which note the offset belongs to, so arriving on another note
      # does not inherit it.
      #
      # Scrolled to line 40 of a long block and then selecting a note
      # with four lines of guidance would show an empty box with no
      # gesture that explains it -- the wheel would work, but only
      # upward, from a position nothing on screen accounts for.
      @guidance_scroll_note : Int64? = nil

      # How many rows of guidance the box can show at its current
      # height. At least one: a box showing zero rows is one whose
      # scroll cannot be understood from looking at it.
      def guidance_visible_rows : Int32
        {(guidance_section_h - GUIDANCE_HEADER_H - GUIDANCE_PAD) // ROW_HEIGHT, 1}.max
      end

      # The rows this frame draws, and the one place the offset is
      # applied. Called by the draw loop and by nothing that computes a
      # height.
      def guidance_scrolled_rows : Array(String)
        rows = @mode == Mode::EditGuidance ? guidance_edit_lines : guidance_section_lines
        sync_guidance_scroll!(rows.size)
        rows[@guidance_scroll.offset, guidance_visible_rows]? || [] of String
      end

      # Re-clamped every frame against what is actually there, and
      # reset when the selection moves.
      #
      # `#update` is given the real totals rather than remembered ones:
      # the content changes under this as somebody types, and a
      # `max_offset` computed from a stale total is an offset that
      # scrolls past the end of a block that just got shorter.
      private def sync_guidance_scroll!(total : Int32) : Nil
        id = @tree.selected_row.try(&.item.id)
        if id != @guidance_scroll_note
          @guidance_scroll_note = id
          @guidance_scroll.scroll_to(0)
        end
        @guidance_scroll.update(total, guidance_visible_rows)
      end

      # The wheel, `#handle_context_wheel`'s contract exactly: true when
      # this surface consumed it, so the caller can offer it onward.
      #
      # **Pointer-owned, not focus-owned or mode-owned.** The thing
      # under your pointer moves, which is the one rule a person does
      # not have to be told. A focus rule would mean the same gesture
      # over the same pixels doing different things depending on where
      # the caret is.
      #
      # False when the box cannot scroll, so a wheel over an unscrolled
      # section falls through to the note's text rather than being
      # swallowed by a box that had nothing to do with it.
      def handle_guidance_wheel(mx : Int32, my : Int32, wheel : Float32) : Bool
        return false if wheel == 0
        return false unless guidance_section_shown? && guidance_expanded?
        x, y, w, _ = guidance_header_bounds
        h = guidance_section_h
        return false unless mx >= x && mx < x + w && my >= y && my < y + h
        rows = @mode == Mode::EditGuidance ? guidance_edit_lines : guidance_section_lines
        sync_guidance_scroll!(rows.size)
        return false if @guidance_scroll.max_offset.zero?
        @guidance_scroll.scroll(-(wheel * 3).to_i)
        true
      end

      # Keeps the caret in the box while typing. The caret's row, not
      # the cursor's logical line: `#guidance_caret_row` already maps
      # one to the other through the same wrap the drawing uses.
      private def follow_guidance_caret! : Nil
        return unless @mode == Mode::EditGuidance
        sync_guidance_scroll!(guidance_edit_lines.size)
        @guidance_scroll.ensure_visible(guidance_caret_row)
      end
    end
  end
end
