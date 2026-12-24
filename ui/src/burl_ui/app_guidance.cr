require "./app"
require "./guidance_write_fault"
require "./app_guidance_leave"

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
    # `App::GuidanceView` is refreshed in `#refresh_guidance_view!`
    # whenever `App::GuidanceMarksKey` moves, and both surfaces read it.
    # They must never disagree: the section says in words whether this note is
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

      # The box's heading while a removal of the note's guidance waits for a
      # press here, in red (Paul, REVIEW 2561).
      GUIDANCE_REMOVED_HEADER = "GUIDANCE - removed"
      GUIDANCE_PAD            =  6
      GUIDANCE_FONT           = 13

      # Note 203, option B (Paul, 2026-09-26, via the coordinator: "option B,
      # with the wording as drawn and the editor never closing on a
      # failure"). A write that fails keeps the editor open with the text,
      # says so on one line under the box, and the footer's save slot says
      # `GUIDANCE_NOT_SAVED` until a write succeeds.
      #
      # The drawn wording is for a busy file. A write can also fail for
      # other reasons (a full disk), where "the file is busy" would be
      # false, so those say the file could not be written instead -- the
      # same sentence otherwise.
      GUIDANCE_NOT_SAVED_BUSY  = "Not saved: the file is busy. Your text is still here - leave the editor to try again."
      GUIDANCE_NOT_SAVED_OTHER = "Not saved: the file could not be written. Your text is still here - leave the editor to try again."
      GUIDANCE_NOT_SAVED       = "guidance not saved"
      # A fork's guidance from home (plan 412, F1b), which no retry can
      # write, with the footer's reason (Footer::GUIDANCE_FROM_HOME_REASON).
      GUIDANCE_NOT_SAVED_FROM_HOME = "Not saved: #{Footer::GUIDANCE_FROM_HOME_REASON}. Leave the editor again to drop your text."

      # The inline line, while a failed write stands; nil otherwise.
      @guidance_write_failed : String? = nil
      # Armed by the `guidance-write-fails` script step only.
      @guidance_write_fault_armed = false
      # The note the box was opened on, by stable id, and its title then
      # (plan 285, GUIDEHIDESTRAND). Every write of the box goes to this
      # note, never to the selection: another program deleting it clamps
      # the tree's selection onto the next row, and a write to the
      # selection put this text over that note's guidance.
      @guidance_note_sid : String? = nil
      @guidance_note_title = ""
      # The box's text as it opened: what a keep compares with, so a box
      # left untouched keeps nothing and leaves the clipboard alone.
      @guidance_opened_text = ""
      # The guidance source's token walk, one line per edit (`BodyTokens::LineCache`).
      @guidance_token_cache = BodyTokens::LineCache.new

      def guidance_write_failed : String?
        @guidance_write_failed
      end

      def arm_guidance_write_fault! : Nil
        @guidance_write_fault_armed = true
      end

      # The error line is a row of the section, below the text, while the
      # editor is open over a failed write.
      private def guidance_error_shown? : Bool
        @mode == Mode::EditGuidance && !@guidance_write_failed.nil?
      end

      # The failure line wrapped to the section's width, one row each. At
      # 1280 wide it is the one line note 203 drew; at the harness's 800
      # the body pane is 160 px and the sentence would otherwise run across
      # the CONTEXT column -- and a clipped line loses "your text is still
      # here", the half that matters. Capped at four rows, `Footer.wrap`'s
      # own guard against a message eating what it is drawn over.
      private def guidance_error_lines : Array(String)
        failed = @guidance_write_failed
        return [] of String unless failed && guidance_error_shown?
        width = guidance_header_bounds[2] - 2 * GUIDANCE_PAD
        Footer.wrap(failed, width, 4) { |s| measure_text(s, GUIDANCE_FONT) }
      end

      # A lock, not a broken file: SQLite's BUSY (5) or LOCKED (6), extended
      # codes masked to their primary code, or burl's own `CheckpointBusy`.
      private def busy?(ex : SQLite3::Exception) : Bool
        return true if ex.is_a?(Burl::Database::CheckpointBusy)
        code = ex.code
        return false unless code.is_a?(Int)
        {5, 6}.includes?(code & 0xff)
      end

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

      # Which note's guidance box is on screen, or nil.
      #
      # **One note id rather than a set, and that IS the "no memory"
      # rule** (Paul: *"it doesn't need a memory so it can go away if I
      # leave the note"*). `#guidance_shown?` compares it to the
      # current selection, so moving to another note makes the box
      # hidden without anything having to clear it, and coming back
      # does not bring it back. There is no state to forget to reset.
      #
      # A `Set` would have held one entry per note visited and needed
      # clearing on selection change -- the shape that produces "I left
      # and came back and it was still open", which is the behaviour
      # he ruled against.
      #
      # Not persisted anywhere: no `file_settings` row, no
      # `settings.json` field. The persisted answer about guidance is
      # the `enable` pin, and that is a different question.
      @guidance_shown_note : Int64? = nil

      def guidance_shown? : Bool
        return false unless id = @tree.selected_row.try(&.item.id)
        @guidance_shown_note == id
      end

      # The CONTEXT column's `[ show ]` / `[ hide ]`, and the ONLY
      # show/hide there is. The box header's expand/collapse toggle was
      # removed with it: shown means expanded.
      #
      # **Hiding the box while it is being edited SAVES first** (Paul,
      # 2026-09-24: "I cannot hide guidance if guidance is being
      # edited"). It leaves through `#leave_guidance_editor!`, the exit
      # Escape takes, so the write and the autosaver's `edited` happen
      # exactly as they do there -- including un-accepting the guidance
      # when the text changed, which he accepted as the cost. Hiding
      # without leaving would strand the mode on a box nobody can see,
      # and leaving without saving would discard what was typed.
      #
      # **A refused write keeps the box shown** (plan 285,
      # GUIDEHIDESTRAND). The leave returns with the mode still
      # `EditGuidance` and the refusal line under the box, and that line
      # is the only place the person learns why; hiding here would hide
      # it and strand the mode. A from-home refusal's second leave drops
      # the text and leaves, so a second `[ hide ]` does hide.
      def toggle_guidance_box! : Nil
        return unless id = @tree.selected_row.try(&.item.id)
        return unless guidance_editor_left?
        @guidance_shown_note = guidance_shown? ? nil : id
      end

      # Shows the box without ever hiding it -- the strip's first
      # press, and `#enter_guidance_editor!`'s precondition.
      def show_guidance_box! : Nil
        return unless id = @tree.selected_row.try(&.item.id)
        @guidance_shown_note = id
      end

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

      # --- the section above the text --------------------------------------

      # The box is on screen **iff the CONTEXT column says so**.
      #
      # This used to be a gate -- `own || inherits || blocked` -- and
      # deleting it is the change Paul asked for: *"I don't want the
      # slice perm, I want to only show when I press the button in
      # context and go away when I toggle it off."*
      #
      # The gate is gone rather than inverted, and that matters for the
      # add path. It answered "is there anything to show", which made
      # the box unreachable on a note with no guidance -- the one note
      # where you most need it, because the box is the only way into
      # the editor. *"Show is the same as add when missing."*
      def guidance_section_shown? : Bool
        guidance_shown?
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
      # **Rendered as markdown since ADR-0045**, by
      # `#guidance_markdown_rows` (its own file): muted, hard line breaks,
      # links as text. The wrap is the body's own face-aware `#wrap_rows`,
      # so a rule still breaks at a word and never at the pane edge.
      #
      # **"None of its own", never "no guidance".** A note that inherits
      # a prohibition from three levels up is governed by it, and "no
      # guidance" would be the note view actively denying something
      # true. The gutter mark is deliberately silent about inheritance;
      # silence is not a denial.
      def guidance_reading_rows : Array(StyledLine)
        return [] of StyledLine unless view = guidance_view
        if removed = guidance_removed
          return guidance_removed_rows(removed)
        end
        if view.shown.empty?
          return [StyledLine.new([StyledSpan.new("(none of its own)", Palette.muted, @settings.font_size)], 0)]
        end
        _, _, w, _ = guidance_header_bounds
        width = {w - 2 * GUIDANCE_PAD, 1}.max
        guidance_under_notice(guidance_notice_rows, guidance_markdown_rows(view.shown, width))
      end

      # How many rows the box holds this frame: the source's wrapped rows
      # while it is being edited, the rendered rows otherwise. The one
      # count the height, the scroll and the wheel all read.
      def guidance_row_count : Int32
        @mode == Mode::EditGuidance ? guidance_edit_lines.size : guidance_reading_rows.size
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
        want = GUIDANCE_HEADER_H + guidance_row_count * ROW_HEIGHT + GUIDANCE_PAD
        want += guidance_error_lines.size * ROW_HEIGHT
        # The sentence is not counted against the cap: the text keeps the
        # rows it has without it, and the box is that much taller while
        # the sentence is up (DESIGN 2658).
        {want, guidance_section_max_h + guidance_notice_h}.min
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
        TEXT_TOP + note_find_inset + path_row_h + conflict_notice_h + history_band_h + (rich_toolbar_reserved? ? RICH_TOOLBAR_H : 0) +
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
        return false unless guidance_shown?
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

      # What the header says: **a plain label**, per the approved frame.
      #
      # It used to be the box's show/hide control (`>` / `v`) and to
      # carry the cascade's verdict (`- accepted`, `- not accepted`).
      # Both are gone:
      #
      # - the CONTEXT column's `[ show ]` / `[ hide ]` is now the only
      #   show/hide, so shown means expanded and there is no second
      #   control for one box;
      # - `- accepted` / `- not accepted` came from the CASCADE, which
      #   this surface is no longer allowed to show. Acceptance is the
      #   strip's subject, and the strip speaks only about this note's
      #   own guidance.
      #
      # `- disabled` stays, sourced from the file's `enable` pin rather
      # than from a `BlockedKind`: the pin is a fact about the file,
      # not about a cascade, and the frame keeps it.
      #
      # ASCII only, `app_empty_state.cr`'s rule.
      def guidance_header_text : String
        return "" unless view = guidance_view
        return GUIDANCE_REMOVED_HEADER if guidance_removed
        view.enabled ? "GUIDANCE" : "GUIDANCE - disabled"
      end

      # How the selected note's guidance lines stand against its stored
      # text (`Burl::Guidance::Standing`): the one answer the box's notice
      # and the frame's manifest read. `None` with no note selected.
      def guidance_standing : Burl::Guidance::Standing
        guidance_view.try(&.standing) || Burl::Guidance::Standing::None
      end

      # --- drawing the section ---------------------------------------------

      # Note 203's failure line, in the section's bottom rows so it holds
      # when the section is capped. Its own method so `#draw_guidance_section`
      # stays under arch-lib's 60-line branching-def rule.
      private def draw_guidance_error(x : Int32, y : Int32) : Nil
        error_lines = guidance_error_lines
        return if error_lines.empty?
        error_y = y + guidance_section_h - error_lines.size * ROW_HEIGHT
        error_lines.each_with_index do |text, i|
          draw_text(text, x + GUIDANCE_PAD, error_y + i * ROW_HEIGHT + (ROW_HEIGHT - GUIDANCE_FONT) // 2,
            GUIDANCE_FONT, Chrome.error)
        end
        widest = error_lines.max_of { |t| measure_text(t, GUIDANCE_FONT) }
        record_region("body.guidance.error", x + GUIDANCE_PAD, error_y, widest,
          error_lines.size * ROW_HEIGHT)
      end

      # Zero pixels and no region when there is nothing to say, which is
      # what keeps a guidance-free notebook's frames identical to what
      # they were before this feature.
      def draw_guidance_section : Nil
        @drawn_guidance_carets.clear
        return unless guidance_section_shown?
        x, y, w, h = guidance_header_bounds
        # The header's own rule along the bottom, so the section reads
        # as a band the text starts under rather than as two lines that
        # happen to be above it. `draw_hrule` rather than a line
        # primitive: `checks.burl-gl-primitives` refuses anything whose
        # coverage is decided by a device-space tie-break.
        draw_text(guidance_header_text, x, y + (h - GUIDANCE_FONT) // 2,
          GUIDANCE_FONT, guidance_removed ? Chrome.error : Palette.muted)
        draw_hrule(x, y + h - 1, w, guidance_removed ? Chrome.error : Palette.muted)
        # Recorded whether open or shut. The rectangle IS the control --
        # a press anywhere in the band toggles -- so the manifest has to
        # carry it for the frame to be checkable, and a region that
        # appeared only when expanded would be missing from exactly the
        # frames where somebody is about to click it.
        record_region("body.guidance", x, y, w, guidance_section_h)
        line_y = y + h + 1
        editing = @mode == Mode::EditGuidance
        # **The one place the offset is applied**, and it is applied to
        # WHAT IS DRAWN rather than to where anything is. The box, its
        # header and its height are the same whatever this returns;
        # only the text inside moves. That is what keeps the note's own
        # text, its caret and eleven files of hit tests still while
        # somebody scrolls the block above them.
        unless editing
          draw_guidance_reading(x + GUIDANCE_PAD, line_y)
          return
        end
        rows = guidance_scrolled_rows
        first = @guidance_scroll.offset
        # While editing, where each drawn row sits in the buffer, the
        # selections, and a space's width for a band that runs past a
        # line's end -- the body pane's three inputs to the same band.
        positions = editing ? guidance_row_positions : [] of Tuple(Int32, Int32, Int32)
        selections = editing ? @guidance_editor.selection_ranges : [] of {RaylibWidgets::TextEditor::Pos, RaylibWidgets::TextEditor::Pos}
        eol_width = measure_text(" ", @settings.font_size)
        # The source's markdown tokens, one list per logical line: the
        # note editor's colouring (ADR-0045, wireframe W3).
        # Every frame, with no memo: the cache makes that one line's walk
        # after an edit and none otherwise (plan 1509, sweep hit 4).
        source_tokens = BodyTokens.for_lines(@guidance_editor.text.split('\n'), cache: @guidance_token_cache)
        rows.each_with_index do |line, i|
          pos = positions[first + i]?
          # The selection, drawn first so it is behind the glyphs: the
          # body editor's band (Paul, 2026-09-24), from the same
          # `RaylibWidgets::BodySelection.band` and in the same
          # `HIGHLIGHT`, with both edges measured as a prefix of the row.
          if pos
            row, from, _ = pos
            wl = RaylibWidgets::TextEditor::WrappedLine.new(row, from, line)
            last_segment = positions[first + i + 1]?.try(&.[0]) != row
            selections.each do |(sel_from, sel_to)|
              next unless band = RaylibWidgets::BodySelection.band(wl, sel_from, sel_to, last_segment)
              band_from, band_to, band_eol = band
              band_x = x + GUIDANCE_PAD + measure_text(line[0, band_from], @settings.font_size)
              band_end = x + GUIDANCE_PAD + measure_text(line[0, band_to], @settings.font_size)
              band_end += eol_width if band_eol
              Raylib.draw_rectangle(band_x, line_y - 2, band_end - band_x, ROW_HEIGHT, HIGHLIGHT)
            end
          end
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
          if pos
            draw_guidance_source_row(line, pos[0], pos[1], x + GUIDANCE_PAD, line_y, source_tokens)
          else
            draw_text(line, x + GUIDANCE_PAD, line_y, @settings.font_size, Palette.text)
          end
          # Every caret, on the row its LOGICAL position maps to --
          # offset into the window, because `#guidance_caret_row`
          # counts from the top of the whole block and this loop counts
          # from the top of what is showing. Comparing the two directly
          # would put the caret on the wrong row the moment the box is
          # scrolled, which is the same one-arithmetic-per-consumer bug
          # the section's own origin exists to prevent, one box in.
          #
          # Measured from the SEGMENT's start, not the logical line's: a
          # caret on a wrapped continuation row used to be measured from
          # column 0 of the whole line, and drew that many characters too
          # far right. Every caret rather than the first, because the box
          # now has Ctrl+click and Ctrl+D.
          if pos
            _, from, _ = pos
            @guidance_editor.cursors.each do |state|
              cur = state.cursor
              next unless guidance_visual_row(cur, positions) == first + i
              upto = (cur.col - from).clamp(0, line.size)
              cx = x + GUIDANCE_PAD + measure_text(line[0, upto], @settings.font_size)
              Raylib.draw_rectangle(cx, line_y, 2, @settings.font_size, Palette.marker)
              @drawn_guidance_carets << {first + i, upto}
            end
          end
          line_y += ROW_HEIGHT
        end
        draw_guidance_error(x, y)
      end

      # Where this frame drew each guidance caret, as `{row, col}`: the
      # row counted from the top of the whole block, as
      # `#guidance_caret_row` counts, and the column into that drawn row.
      # The manifest's `guidance_carets` (BUG GUIDECARET): a caret is two
      # pixels, so a caret on the wrong row is a golden diff that reads
      # as noise.
      @drawn_guidance_carets = [] of {Int32, Int32}

      # --- the box's scrollbar (BUG GUIDEBAR, Paul 2026-10-17) -----------
      #
      # The note pane's bar, the same `PaneScrollbar`, in the same gutter
      # at the same x, beside the box rather than inside it: Paul's (b) on
      # REVIEW note 754, frame `b-gutter-split.svg`. The note bar starts
      # below the box while the box is shown (`#body_scrollbar_bounds`),
      # so each bar sits beside what it scrolls and no text moves. Reading
      # and editing draw the same bar (754, Q2), and a box that fits draws
      # none, so a clipped block and a complete one never look alike.

      @guidance_bar = PaneScrollbar.new

      # The track, when the box is shown and its block does not fit. It
      # runs beside the box's rows, 4 px inside the header's rule and the
      # box's foot. Read after this frame's rows were counted, so the
      # totals are the ones just drawn.
      def guidance_scrollbar_bounds : Tuple(Int32, Int32, Int32, Int32)?
        return nil unless guidance_section_shown?
        return nil if @guidance_scroll.max_offset.zero?
        top = guidance_section_top + GUIDANCE_HEADER_H + BODY_SCROLLBAR_MARGIN
        h = guidance_section_h - GUIDANCE_HEADER_H - 2 * BODY_SCROLLBAR_MARGIN
        return nil if h <= 0
        {@body_pane_x + @body_pane_width + BODY_SCROLLBAR_INSET, top, BODY_SCROLLBAR_W, h}
      end

      # Is this point on the bar this frame drew? A press here is the
      # bar's, so the editor's click-away (`#update_edit_guidance`) lets
      # it through instead of saving and leaving.
      def on_guidance_scrollbar?(px : Int32, py : Int32) : Bool
        return false unless track = @guidance_bar.track
        x, y, w, h = track
        px >= x && px < x + w && py >= y && py < y + h
      end

      def update_guidance_scroll_drag : Nil
        # Decorate mode (plan 186 slice 9): a press picks, it does not drag.
        return if decorating? && !@guidance_bar.dragging?
        @guidance_bar.update(@guidance_scroll, Raylib.get_mouse_x, Raylib.get_mouse_y,
          Raylib::MouseButton::Left.pressed?, Raylib::MouseButton::Left.down?)
      end

      # Drawn beside `#draw_body_scrollbar`, after the body pane's
      # scissor closes: the bar is in the gutter, outside the pane.
      def draw_guidance_scrollbar : Nil
        track = guidance_scrollbar_bounds
        @guidance_bar.drawn(track)
        return unless track
        x, y, w, h = track
        draw_panel_scrollbar(x, y, w, h, @guidance_scroll.thumb(h))
        record_region("body.guidance.scrollbar", x, y, w, h)
      end

      # --- the accept strip ------------------------------------------------

      # Up when the SELECTED note's OWN guidance is unaccepted, and not
      # waved away.
      #

      # Zero when absent, so `#content_h` is the expression it always
      # was and no pane moves. One definition, so "the strip is
      # showing" and "the layout is one strip shorter" cannot get out
      # of step.
      def guidance_offer_h : Int32
        guidance_offer_visible? ? GUIDANCE_OFFER_H : 0
      end

      # `{x, y, w, h}` -- full width, stacked ABOVE the shader offer
      # and the search drawer.
      #
      # Defined against `#footer_y` rather than `#content_h`, because
      # `#content_h` is defined against this and the loop would close.
      # The two strips below it are subtracted here for the same reason
      # `#search_drawer_bounds` subtracts `#shader_offer_h`: each strip
      # sits above the ones nearer the footer.
      def guidance_offer_bounds : Tuple(Int32, Int32, Int32, Int32)
        {0, footer_y - shader_offer_h - search_drawer_h - GUIDANCE_OFFER_H,
         @window_w, GUIDANCE_OFFER_H}
      end

      # **Own guidance only.** It used to fire on the cascade's
      # `blocked`, which could be an ancestor three levels up -- so the
      # strip named a note that was not on screen. Paul ruled the UI
      # does not show the cascade, and the amendment's answer for
      # ancestors is the CONTEXT links, which let you go and accept it
      # where it lives.
      #
      # Also down while the pin is off: `- disabled` is the header's
      # job, and a strip offering an agreement that would change
      # nothing is the control-that-does-nothing failure.
      def guidance_offer_visible? : Bool
        return false unless view = guidance_view
        return false unless view.enabled
        return false if view.shown.empty? && view.removed.nil?
        # Lines no stored text names: there is nothing a press could
        # accept, and a button that does nothing is not offered.
        return false if view.standing.not_in_force?
        return false if view.own_accepted
        !@guidance_dismissed.includes?(view.note_id)
      end

      def guidance_offer_message : String
        return "" unless view = guidance_view
        title = @notes.find(view.note_id).try(&.title) || ""
        if removed = view.removed
          sid = @notes.find(view.note_id).try(&.stable_id) || ""
          return Burl::Guidance::Blocked.new(note_stable_id: sid, note_title: title,
            kind: Burl::Guidance::BlockedKind::Unaccepted, writer: removed.writer, removed: true).reason
        end
        "this machine has not accepted #{title.inspect}'s guidance"
      end

      # The buttons, right-aligned, and **the first one depends on
      # whether the box is on screen**.
      #
      # Hidden: `[Show to accept]`, which reveals the box. Shown:
      # `[Accept guidance]`, which agrees.
      #
      # **That is Paul's "reading and agreeing are separate acts",
      # expressed as two gestures rather than as a refusal.** You
      # cannot agree to rules you have not been shown, and rather than
      # greying a button or refusing a press, the strip names the next
      # action and then becomes the agreement. A person who means to
      # accept presses twice; a person who presses once has read
      # something.
      #
      # "Not now" stays rightmost -- the right-hand end is where a
      # confirming click goes by reflex, and the confirming click here
      # tells a model it may act on somebody else's instructions.
      def guidance_offer_buttons : Array(ShaderOfferButton)
        return [] of ShaderOfferButton unless guidance_offer_visible?
        _, bar_y, bar_w, _ = guidance_offer_bounds
        y = bar_y + (GUIDANCE_OFFER_H - GUIDANCE_OFFER_BTN_H) // 2
        specs = [] of Tuple(String, String)
        accept = guidance_view.try(&.removed) ? "Accept removal" : "Accept guidance"
        specs << (guidance_shown? ? {accept, "accept-guidance"} : {"Show to accept", "show-guidance-box"})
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
        draw_hrule(x, y, w, shader_offer_line_color)
        buttons = guidance_offer_buttons
        @drawn_guidance_offer_buttons = buttons
        # `panel.guidance_offer` before `panel`, and the order is load-bearing:
        # `Regions.innermost` keeps the earlier of two equal-area regions
        # (strict `<`), so this order is what makes the specific name win the
        # tie. See the note on the panel block in `app_regions.cr`.
        # Declared by the strip's kit Surface (#571 slice 3), at the point
        # in the draw it always was, so the region order is unchanged.
        each_kit_surface_region(kit_surface(HostSurface::Id::GuidanceOffer),
          RaylibCompose::Rect.new(x, y, w, h)) { |name, rx, ry, rw, rh| record_region(name, rx, ry, rw, rh) }
        text_limit = (buttons.first?.try(&.x) || (x + w)) - GUIDANCE_OFFER_PAD
        text_x = x + GUIDANCE_OFFER_PAD
        text_y = y + (h - GUIDANCE_OFFER_FONT_SIZE) // 2
        message = Footer.truncate(guidance_offer_message, {text_limit - text_x, 0}.max) do |candidate|
          measure_text(candidate, GUIDANCE_OFFER_FONT_SIZE)
        end
        draw_text(message, text_x, text_y, GUIDANCE_OFFER_FONT_SIZE, shader_offer_text_color)
        buttons.each do |button|
          Raylib.draw_rectangle(button.x, button.y, button.w, button.h, SHADER_OFFER_BTN_BG)
          draw_thin_outline(button.x, button.y, button.w, button.h, shader_offer_line_color)
          label_w = measure_text(button.label, GUIDANCE_OFFER_FONT_SIZE)
          draw_text(button.label,
            button.x + (button.w - label_w) // 2,
            button.y + (button.h - GUIDANCE_OFFER_FONT_SIZE) // 2,
            GUIDANCE_OFFER_FONT_SIZE, shader_offer_text_color)
        end
      end

      # The press, `#update_shader_offer`'s shape: swallow anything
      # landing in the strip so a click on its background does not fall
      # through to whatever the pane above would have done with it.
      #
      # Declined, wherever the press lands, while the open menu or panel is
      # one that closes on a press outside it (`#open_panel_clicks_away?`):
      # that press closes it and does nothing else, here as over the panes.
      # Taking it left the menu open over a strip press (plan 285, BUG
      # STRIPMENU, measured on a real display). Under a panel that stays
      # open, a press beside it on the strip is still the strip's, and only
      # a press on the panel itself is not.
      private def update_guidance_offer : Bool
        return false unless guidance_offer_visible?
        return false unless Raylib::MouseButton::Left.pressed?
        return false if open_panel_clicks_away?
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

      # Accepts **the selected note's own guidance**, and nothing else.
      #
      # It used to accept the cascade's BLOCKER, which could be an
      # ancestor three levels up -- so pressing Accept here agreed to
      # rules belonging to a note that was not on screen and whose text
      # you had not been shown. Paul's design removes that: the UI does
      # not show the cascade, and an ancestor's guidance is accepted by
      # going there, which is what the CONTEXT "from above" links are
      # for.
      #
      # **This is the last `cascade` call that was left in `ui/`.** With
      # it gone the rule is structural: the UI cannot show what it does
      # not compute.
      #
      # `Guidance#accept!` reads the hash itself rather than taking one
      # from here, so a stale view cannot accept a version nobody is
      # looking at, and it returns nil if the object has gone.
      def accept_guidance! : Nil
        return unless id = @tree.selected_row.try(&.item.id)
        guidance = Burl::Guidance.new(@db.db)
        # A removal that waits is what the strip offers on a note with no
        # guidance ("Accept removal"); it reads the file itself, as
        # `#accept!` does.
        begin
          guidance.accept!(id) unless guidance.accept_removal!(id)
        rescue ex : Burl::AcceptSignature::NoKey
          # This computer's key could not be read or made, so no press was
          # recorded and the strip stays as it was.
          return say_status!(ex.message || "Not accepted")
        end
        @tail_autosaver.edited
        # Re-read rather than patch: the marks, the strip and the
        # CONTEXT links all derive from the database.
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
        return unless note = @tree.selected_row.try(&.item)
        id = note.id
        return if gesture_refused?("edit guidance")
        # Nothing is edited while a removal waits (REVIEW 2561, frame note
        # 2): the box shows what goes, and the press comes first.
        return if Burl::Guidance.new(@db.db).removed(id)
        # A fork's guidance from home is refused before anything is typed
        # (plan 412, F1b), so the box never shows an edit the file will
        # not keep. Asked of the database, not `@guidance_from_home`,
        # which is the last frame's answer.
        if Burl::ReadOnly.from_home?(@db.db, id)
          say_refusal!(Footer.guidance_from_home_refused)
          return
        end
        @guidance_write_failed = nil
        @guidance_kept_at_quit = nil
        @guidance_shown_note = id
        @guidance_note_sid = note.stable_id
        @guidance_note_title = note.title
        guidance = Burl::Guidance.new(@db.db)
        own = guidance.of(id).map(&.text)
        # A stored text with no lines: the editor opens on that text, the
        # one the box drew, so leaving it saves those lines and removes
        # nothing (plan 2542, REVIEW 2656).
        own = guidance.reading(id).lines if own.empty?
        @guidance_opened_text = own.join("\n")
        @guidance_editor = RaylibWidgets::TextEditor.new(@guidance_opened_text)
        @mode = Mode::EditGuidance
      end

      # Leaving, which writes. So does Ctrl+S (`#save_guidance_in_place!`)
      # since the box shares the body editor's keys -- Paul ruled it saves
      # and stays, as it does in a note -- and the two go through the one
      # `#write_guidance!` below, so neither can skip the autosaver.
      #
      # **`Guidance#set` re-hashes the guidance object, so an edit
      # UN-ACCEPTS it** -- the acceptance row names a hash and the hash
      # has moved. That is the whole point rather than a side effect: a
      # person who agreed to one set of instructions has not agreed to
      # the next one, and the strip comes back on its own to say so.
      #
      # **Written as the document it is (ADR-0045)**: blank lines and
      # leading whitespace are kept, because guidance is markdown and a
      # paragraph break, a nested list and an indented code block are all
      # made of them. Only TRAILING blank lines are trimmed, so the
      # object's hash does not depend on newlines nobody can see. It used
      # to strip every line and drop every blank, when a line was a rule.
      def leave_guidance_editor! : Nil
        # A from-home refusal cannot succeed on a retry, so a second leave
        # after its line goes without writing, as that line says, instead
        # of holding the box open for good. Here and not in
        # `#write_guidance!`: only a leave means "drop", and Ctrl+S taking
        # this branch would clear the line and save with the text unkept
        # (burl-support, S1).
        if @guidance_write_failed == GUIDANCE_NOT_SAVED_FROM_HOME
          close_guidance_editor!
          return
        end
        return unless write_guidance!
        @mode = Mode::Tree
      end

      # Out of the editor without a write, with its line cleared, or the
      # footer's save slot would go on saying "guidance not saved" about
      # text that is gone or kept elsewhere. Here because this file writes
      # the mode and the line (`checks.burl-seams`).
      def close_guidance_editor! : Nil
        @guidance_write_failed = nil
        @mode = Mode::Tree
      end

      # The quit keep's half of `#close_guidance_editor!`: its line goes,
      # since the text is kept, and the mode stays as the frame showed it
      # (GUIDEHIDESTRAND residual N2). A quit retried while a lock is held
      # asks again, and `#write_guidance!` answers from this rather than
      # keeping a second time (burl-support N1: one file per retry). It is
      # the TEXT kept, not that a keep happened: frames run while the quit
      # waits, the box still takes typing, and text typed after the keep
      # is new text that has to be kept too (burl-support T1).
      @guidance_kept_at_quit : String? = nil

      def mark_guidance_kept_at_quit! : Nil
        @guidance_write_failed = nil
        @guidance_kept_at_quit = @guidance_editor.text
      end

      # Ctrl+S in the box: write the guidance now and keep editing, then
      # save the file the way the body's Ctrl+S does.
      private def save_guidance_in_place! : Nil
        return unless write_guidance!
        @actions["save"].call
      end

      # The write, shared by leaving and by Ctrl+S, to the note the box was
      # opened on. False when the editor was never opened on one, so a
      # caller knows nothing was written.
      #
      # `at_quit`: the keep's write without its leave, as every quit keep
      # is (`#keep_edits_for_quit`): the mode stays what the frame showed
      # (GUIDEHIDESTRAND residual N2).
      private def write_guidance!(at_quit : Bool = false) : Bool
        return false unless sid = @guidance_note_sid
        return true if at_quit && @guidance_kept_at_quit == @guidance_editor.text
        note = (found = @notes.resolve_stable_id(sid)) ? @notes.find(found) : nil
        # Gone or archived since the box opened: nothing is written to it
        # or to anything else, and the text is kept as an archived body's
        # is (`#keep_refused_buffer!`). The leave goes, since no retry can
        # write it; it used to be refused as "could not be written" on
        # every leave, so the box could not be left. A note moved into
        # Deleted is read-only the same way (ADR-0066).
        if note.nil? || note.read_only?
          keep_unwritable_guidance!(note.nil? ? Recovered::Why::Deleted : Recovered::Why::Archived, close: !at_quit)
          return true
        end
        id = note.id
        lines = @guidance_editor.text.split('\n')
        while lines.last?.try(&.blank?)
          lines.pop
        end
        # **Unchanged text is not written.** Opening the editor and
        # pressing Escape without typing must leave the guidance accepted
        # (ADR-0045). `Guidance#set` also writes nothing for unchanged
        # text, so this return now saves a write transaction; the
        # acceptance would survive without it.
        merkle = @guidance_write_fault_armed ? GuidanceWriteFaultMerkle.new(@db.db) : nil
        guidance = Burl::Guidance.new(@db.db, merkle: merkle)
        # Unless the lines are not the stored text: then leaving saves
        # them as they are, so the text in force is the text on screen
        # (`Burl::Guidance#set`; plan 2542, REVIEW 2656).
        return true if guidance.of(id).map(&.text) == lines && guidance.reading(id).standing.agrees?
        begin
          guidance.set(id, lines)
        rescue Burl::ReadOnly::FromHomeRefused
          # Before the generic arm, which would call this a file that
          # could not be written. Reached only when the pin arrived while
          # the box was open: `#enter_guidance_editor!` refuses otherwise.
          @guidance_write_failed = GUIDANCE_NOT_SAVED_FROM_HOME
          return false
        rescue ex : SQLite3::Exception
          # Note 203: the editor stays open with the text (the caller sees
          # false and does not leave), the section says why, the footer's
          # save slot agrees. `Guidance#set` rolls the rows and the rehash
          # back together, so nothing half-applied is left behind.
          @guidance_write_failed = busy?(ex) ? GUIDANCE_NOT_SAVED_BUSY : GUIDANCE_NOT_SAVED_OTHER
          # Nothing at the notebook's path: the text is kept in the
          # recovered file from this refusal on, not only at quit (plan
          # 285, BUG KEEPEDITS).
          keep_away_edits! if ex.is_a?(Burl::PathEmptyRefused)
          return false
        end
        @guidance_write_failed = nil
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
        true
      end

      # One frame of the box being edited.
      #
      # **The editing itself is `#update_editor_input`, the body editor's
      # own code** (Paul, 2026-09-24): keys, clicks, drags, double-clicks,
      # Shift-selection, Ctrl+A/C/X/V, undo, word moves, Home/End, Tab,
      # Ctrl+D, the character pump and the wheel. This method used to
      # carry its own smaller copy of each, and every gap in that copy
      # was a gesture that silently did nothing here -- the wheel (#327's
      # third site), typing (a pump nobody called), and Ctrl+C.
      #
      # What stays here is only what belongs to the box: Escape, the
      # CONTEXT column's `[ hide ]`, and a press outside the box.
      private def update_edit_guidance : Nil
        return if left_moved_guidance_box?
        # Escape, in the body's order: extra carets go first, then the
        # editor (`#editor_escape!`).
        return if escape_editor?
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        return if Raylib::MouseButton::Left.pressed? && guidance_editor_press?(mx, my)
        update_editor_input(mx, my)
      end

      # Up, Down, Home and End by VISUAL ROW, for every caret -- the box's
      # half of `#input_move_visual`.
      #
      # By visual row because the box wraps by MEASURED PIXELS
      # (`#wrap_source_rows`; burl's font is not monospace), while
      # `TextEditor#move_up` takes a `WrapSpec` in which a bare `Int32`
      # means COLUMNS. Handing the widget a column count would move a
      # caret by one arithmetic over text drawn by another.
      # `#guidance_row_positions` is the one wrap both the drawing and
      # this walk read.
      #
      # The column is kept as an OFFSET INTO THE VISUAL ROW, so moving
      # down a ragged block lands under the caret rather than at the
      # start of a line; Home and End go to that row's ends.
      private def guidance_move_visual(kind : Symbol, extending : Bool) : Nil
        rows = guidance_row_positions
        @guidance_editor.move_each do |state|
          cur = state.cursor
          here = guidance_visual_row(cur, rows)
          row, from, to = rows[here]
          target = case kind
                   when :home then RaylibWidgets::TextEditor::Pos.new(row: row, col: from)
                   when :end  then RaylibWidgets::TextEditor::Pos.new(row: row, col: to)
                   else
                     want = (here + (kind == :up ? -1 : 1)).clamp(0, {rows.size - 1, 0}.max)
                     w_row, w_from, w_to = rows[want]
                     into = {cur.col - from, 0}.max
                     RaylibWidgets::TextEditor::Pos.new(row: w_row, col: {w_from + into, w_to}.min)
                   end
          RaylibWidgets::TextEditor::CursorState.new(target, extending ? (state.anchor || cur) : nil)
        end
      end

      # The buffer position under a pixel in the box, for a click, a drag,
      # a Shift-click and a Ctrl-click; nil above the box's rows. Below the
      # last row lands on it, the way a click under a note's text lands on
      # its last line.
      #
      # Each boundary is measured as a PREFIX of the row, the rule the
      # body's selection band states: the caret and the band are placed
      # by measuring the same prefix, so a click and the caret it leaves
      # land on the same pixel.
      def guidance_position_at(mx : Int32, my : Int32) : RaylibWidgets::TextEditor::Pos?
        x, y, _, h = guidance_header_bounds
        top = y + h + 1
        return nil if my < top
        rows = guidance_row_positions
        index = {@guidance_scroll.offset + (my - top) // ROW_HEIGHT, rows.size - 1}.min
        row, from, to = rows[index]
        line = @guidance_editor.line(row)
        px = mx - (x + GUIDANCE_PAD)
        col = from
        while col < to
          left = measure_text(line[from, col - from], @settings.font_size)
          right = measure_text(line[from, col + 1 - from], @settings.font_size)
          break if px < (left + right) // 2
          col += 1
        end
        RaylibWidgets::TextEditor::Pos.new(row: row, col: col)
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
        rows = (guidance_section_h - GUIDANCE_HEADER_H - GUIDANCE_PAD) // ROW_HEIGHT
        rows -= guidance_error_lines.size
        {rows, 1}.max
      end

      # The rows this frame draws, and the one place the offset is
      # applied. Called by the draw loop and by nothing that computes a
      # height.
      def guidance_scrolled_rows : Array(String)
        rows = guidance_edit_lines
        sync_guidance_scroll!(rows.size)
        rows[@guidance_scroll.offset, guidance_visible_rows]? || [] of String
      end

      # The same window over the READ-ONLY rendering (ADR-0045).
      def guidance_scrolled_reading_rows : Array(StyledLine)
        rows = guidance_reading_rows
        sync_guidance_scroll!(rows.size)
        rows[@guidance_scroll.offset, guidance_visible_rows]? || [] of StyledLine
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
        return false unless guidance_shown?
        x, y, w, _ = guidance_header_bounds
        h = guidance_section_h
        return false unless mx >= x && mx < x + w && my >= y && my < y + h
        sync_guidance_scroll!(guidance_row_count)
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
