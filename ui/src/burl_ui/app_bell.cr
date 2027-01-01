require "./app"
require "./bell_face"
# The full Updates view, which 'Open Updates' opens (plan 369 slice 3).
require "./app_updates_draw"
# The popup's Changes and Questions tabs (BELLTABS, REVIEW 1165).
require "./app_bell_tabs"
require "./app_bell_to_accept"
require "./app_to_accept_page_draw"
require "./app_trust_since"
require "./app_bell_trust"
# Clear all and its Undo strip (REVIEW 1522 S4).
require "./app_clear_all"

module Burl
  module UI
    # The footer bell and its popup (plan 369 slice 2, REVIEW 1135; frames
    # U2-U5, U12c). Each piece to its frame:
    #
    # - **U2 / U3**: at the chips' left edge, minus PAD, a bell drawn from
    #   filled rectangles, then two numbers, "changed | questions" (item
    #   2): notes with lines changed since you looked, filled in the lit
    #   chip's blue, and open questions, outlined in the link colour. A
    #   zero is drawn muted, so each number keeps its place, and the whole
    #   bell is muted at 0 | 0. With tracking off there is one number, the
    #   questions (item 9b).
    # - **U4**: a click opens a popup above the footer, its right edge on
    #   the bell's: the count line, then at most 5 notes changed since you
    #   looked, newest first, each its title, then when · what changed,
    #   with '? N open' on a note holding an unanswered question. A click
    #   on a row opens the note with its changes shown.
    # - **U5**: from an idle bell, the empty state (item 3).
    # - **U12c**: with tracking off, the notes holding open questions,
    #   newest asked first, and a one-line strip whose 'Turn it on' opens
    #   Settings (Paul, 2026-11-05: "Open Settings") and turns nothing on.
    # - 'Open Updates' opens the full view (slice 3, `app_updates.cr`).
    #
    # Esc or a click outside closes the popup, as the frames' captions say.
    #
    # **Every rectangle here is computed, never remembered from a draw.** A
    # script runs its steps before the first frame, so a click target set
    # while drawing is not there for a scripted `click:` to land on. The
    # bell anchors to `FooterSurface.chips_left`, the arithmetic the
    # footer's own draw uses, and the popup's targets come from
    # `#bell_targets`, which the draw reads too.
    @[Part("window")]
    class App
      # What the bell counts, from the last refresh; nil before the first.
      @bell : Burl::Bell::Summary? = nil
      # The counts' engine, which keeps each note's open questions by its
      # hash (`Burl::Bell`). It holds the file's database, so a switch to
      # another file drops it (`#reset_to!`).
      @bell_engine : Burl::Bell? = nil
      # Its last answer and what it was computed under (`Bell::Memo`). It
      # holds the file's database too, and goes with the engine.
      @bell_memo : Burl::Bell::Memo? = nil

      enum BellTarget
        Row
        OpenUpdates
        TurnOn
        # A tab in the header row; its payload is the tab's value.
        Tab
        # A Remarks row (REVIEW 1522); its payload is the row's index, since
        # one note can hold two remarked lines.
        RemarkRow
        # Clear all on the count line, and the strip's Undo (S4, 369-R3/R4).
        ClearAll
        # On the To accept tab: a row's Not now, its payload the row's
        # note and kind, and the foot's Show them.
        NotNow
        ShowPutOff
        # On the To accept tab: the link to the To accept page (REVIEW 3101).
        OpenToAccept
        # The Changes tab's row for trust (REVIEW 3080); a press opens Identity.
        TrustRow
        Undo
      end

      # Where the bell's parts go, right to left from `right` (U3): the
      # questions' number, a separator and the remarks' number (REVIEW
      # 1522, frame 369-R1), then a separator and the changed number when
      # tracking is on, then the glyph at `left`.
      record BellParts, left : Int32, right : Int32, changed_x : Int32, changed_w : Int32,
        open_x : Int32, open_w : Int32, remarks_x : Int32, remarks_w : Int32

      # U2-U5's geometry, read off the frames' generator
      # (`U-frames-generator-r2.sh`, attached to REVIEW 1135).
      BELL_FONT      =  11
      BELL_GLYPH_W   =  14
      BELL_POPUP_W   = 440
      BELL_ROW_PITCH =  44
      BELL_STRIP     = "Changes are not tracked in this notebook."
      BELL_TURN_ON   = "Turn it on"
      BELL_OPEN      = "Open Updates →"

      # --- the counts --------------------------------------------------------

      # Called by `#refresh_seen!`, which runs wherever what the counts read
      # can have moved: a note loaded or left, a flush, an outside write.
      # `unseen` is the ids that refresh just asked for, nil with tracking
      # off. A refused read keeps the last answer, as the marks do.
      #
      # The open questions are scanned here only up to `BELL_INLINE` notes.
      # A file just opened has every note to scan, about 560 ms on
      # burl.burl, so the rest go to a job (plan 196) and the bell keeps
      # its last count until that lands. An in-memory notebook has no path
      # to open a second handle on, so it scans everything here.
      private def refresh_bell!(seen : Burl::Seen, unseen : Array(Int64)?) : Nil
        # What waits for an accept is read again when the popup next asks.
        forget_to_accept!
        engine = @bell_engine ||= Burl::Bell.new(@db.db, @notes)
        # Reused while nothing the bell reads has changed (plan 1509 (i),
        # `Bell::Memo`): most refreshes change nothing it counts.
        memo = @bell_memo ||= Burl::Bell::Memo.new(@db, engine)
        @bell = memo.summary(seen, unseen, budget: @db.in_memory? ? nil : BELL_INLINE, news: remark_news)
        scan_bell_off_frame!(engine) unless engine.unscanned.empty?
        # The full view's rows read the same refresh, and the same
        # questions the bell just counted.
        refresh_updates!(seen)
        # Whose trust changed since Identity was last opened, read again
        # when identity rows have landed.
        trust_since_ask!
      rescue SQLite3::Exception
      end

      # About 0.4 ms a note: one edited note, or a few, stay on the frame.
      BELL_INLINE = 32
      BELL_JOB    = "bell-questions"

      # One scan at a time. A refresh while it runs leaves its notes for the
      # refresh that the landing runs.
      private def scan_bell_off_frame!(engine : Burl::Bell) : Nil
        return if @jobs.busy?(BELL_JOB)
        ids = engine.unscanned.dup
        path = @db.path
        @jobs.submit(BELL_JOB) do
          scanned = App.bell_scan_off_frame(path, ids)
          -> { bell_scan_landed!(engine, scanned) }
        end
      end

      # The work, off the frame, on a read-only handle of its own (ADR-0050
      # B). Each note is read with its hash in one transaction
      # (`Bell.scan_notes`); a snapshot around it was refused as a nested
      # transaction, and the rescue below turned that into no answer. A class
      # method, so it cannot reach an `App` ivar by accident. Nil when the
      # file could not be read: the count is a hint, and the next refresh
      # asks again, where a raise would reach the frame (`Jobs#submit`).
      def self.bell_scan_off_frame(path : String, ids : Array(Int64)) : Hash(Int64, {String, Array(Int32)})?
        reader = Burl::Database.open_reader(path)
        begin
          Burl::Bell.scan_notes(reader.db, ids)
        ensure
          reader.close
        end
      rescue ex : SQLite3::Exception | Burl::Database::NotFoundError
        # Said, not swallowed: a quiet nil is how a refused nested
        # transaction once read as "no open questions".
        STDERR.puts "burl: the bell could not scan #{ids.size} note(s) for open questions: #{ex.message}"
        nil
      end

      # On the frame. Dropped if the file was switched while it ran: the
      # engine it was for is gone.
      private def bell_scan_landed!(engine : Burl::Bell, scanned : Hash(Int64, {String, Array(Int32)})?) : Nil
        return unless scanned && engine.same?(@bell_engine)
        engine.absorb(scanned)
        refresh_seen!
      end

      # REVIEW 1135 item 4's first run on this device, before the refresh
      # diffs anything: the notes with no baseline are marked seen, once.
      # Never waits for the lock, as `#adopt_seen_switch!` does not: a busy
      # file catches up at the next refresh, and until then keeps the old
      # rule, under which a note with no row shows nothing.
      private def catch_up_seen!(seen : Burl::Seen) : Nil
        Burl::WriteTransaction.with_busy_timeout(0) { seen.catch_up! }
      rescue SQLite3::Exception
      end

      private def forget_bell! : Nil
        @bell_engine = nil
        @bell_memo = nil
        @bell = nil
        drop_to_accept!
        drop_trust_since!
      end

      # --- the bell (U2, U3) -------------------------------------------------

      # Where the zones left of the chips and Sync end.
      private def footer_chips_left : Int32
        footer_mode_chips_left - footer_sync_room
      end

      # The chips' left edge as the footer lays it out, from the same
      # answers its draw asks for.
      private def footer_mode_chips_left : Int32
        save_w = measure_text(footer_save_state, FOOTER_FONT_SIZE)
        chips = footer_read_only? ? [{Footer::READ_ONLY, true}] : footer_chips
        widths = chips.map { |(label, _)| measure_text(label, FOOTER_FONT_SIZE) + 2 * FooterSurface::CHIP_PAD }
        FooterSurface.chips_left(footer_rect, save_w, widths)
      end

      private def bell_parts(right : Int32) : BellParts?
        bell = @bell || return nil
        open_w = measure_text(bell.open.to_s, BELL_FONT, Fonts::Face::Bold) + 8
        open_x = right - open_w
        remarks_w = measure_text(bell.remarks.to_s, BELL_FONT, Fonts::Face::Bold) + 8
        remarks_x = open_x - 9 - 3 - remarks_w
        number = bell_changes_number(bell)
        unless number
          return BellParts.new(left: remarks_x - 4 - BELL_GLYPH_W, right: right,
            changed_x: remarks_x, changed_w: 0, open_x: open_x, open_w: open_w,
            remarks_x: remarks_x, remarks_w: remarks_w)
        end
        changed_w = measure_text(number.to_s, BELL_FONT, Fonts::Face::Bold) + 8
        changed_x = remarks_x - 9 - 3 - changed_w
        BellParts.new(left: changed_x - 4 - BELL_GLYPH_W, right: right,
          changed_x: changed_x, changed_w: changed_w, open_x: open_x, open_w: open_w,
          remarks_x: remarks_x, remarks_w: remarks_w)
      end

      # `footer.bell`, from the layout rather than the last frame.
      def footer_bell_bounds : Tuple(Int32, Int32, Int32, Int32)?
        parts = bell_parts(footer_chips_left - FooterSurface::PAD) || return nil
        footer = footer_rect
        {parts.left, footer.y + 2, parts.right - parts.left, footer.h - 4}
      end

      # `FooterSurface::Host`: drawn with its right edge at `right`; its
      # left edge, or nil before the first refresh.
      def footer_bell(right : Int32, y : Int32, h : Int32) : Int32?
        bell = @bell || return nil
        parts = bell_parts(right) || return nil
        if number = bell_changes_number(bell)
          draw_bell_number(number, parts.changed_x, parts.changed_w, y, filled: true)
          draw_text_centred("|", parts.remarks_x - 6, y, Chrome.hint, Fonts::Face::Regular)
        end
        # Outlined like the questions' number, as 369-R1 draws it.
        draw_bell_number(bell.remarks, parts.remarks_x, parts.remarks_w, y, filled: false)
        draw_text_centred("|", parts.open_x - 6, y, Chrome.hint, Fonts::Face::Regular)
        draw_bell_number(bell.open, parts.open_x, parts.open_w, y, filled: false)
        draw_bell_glyph(parts.left, y, bell_idle?(bell) ? Chrome.hint : Palette.text)
        parts.left
      end

      # A count: muted when it is 0; else the changed count filled in the
      # lit chip's blue with background ink, the questions outlined in the
      # link colour (U3).
      private def draw_bell_number(n : Int32, x : Int32, w : Int32, y : Int32, filled : Bool) : Nil
        text = n.to_s
        if n.zero?
          draw_text_centred(text, x + w // 2, y, Chrome.hint, Fonts::Face::Bold)
        elsif filled
          Raylib.draw_rectangle(x, y + 3, w, 15, Chrome.accent)
          draw_text_centred(text, x + w // 2, y, Palette.background, Fonts::Face::Bold)
        else
          draw_thin_outline(x, y + 3, w, 15, Palette.link)
          draw_text_centred(text, x + w // 2, y, Palette.link, Fonts::Face::Bold)
        end
      end

      # The footer's 11 px text, centred on `cx` in the 15 px band at y + 3.
      private def draw_text_centred(text : String, cx : Int32, y : Int32, color : Raylib::Color, face : Fonts::Face) : Nil
        draw_text(text, cx - measure_text(text, BELL_FONT, face) // 2, y + 5, BELL_FONT, color, face)
      end

      # Filled rectangles only, as the frames draw it: no bell glyph is in
      # `Fonts::CODEPOINTS`, and `checks.burl-gl-primitives` refuses lines.
      private def draw_bell_glyph(x : Int32, y : Int32, color : Raylib::Color) : Nil
        Raylib.draw_rectangle(x + 4, y + 3, 6, 2, color)
        Raylib.draw_rectangle(x + 2, y + 5, 10, 7, color)
        Raylib.draw_rectangle(x, y + 12, 14, 2, color)
        Raylib.draw_rectangle(x + 5, y + 15, 4, 2, color)
      end

      def in_footer_bell?(px : Int32, py : Int32) : Bool
        return false unless b = footer_bell_bounds
        x, y, w, h = b
        px >= x && px < x + w && py >= y && py < y + h
      end

      # The held-open footer keeps the notebook's name beside the bell too.
      # The width alone, laid out against any edge: where the bell sits
      # depends on the save line, and the held-open save line is the very
      # text this width is asked for (`#held_failure_text`), so asking
      # `#footer_bell_bounds` here recursed until the stack ran out.
      def footer_bell_w : Int32
        bell_parts(0).try { |parts| parts.right - parts.left } || 0
      end

      # --- the popup (U4, U5, U12c) -----------------------------------------

      # The bell, clicked, is `#bell_footer_click!` (`app_bell_tabs.cr`):
      # "open-bell" opens the popup, and "escape" closes it as it closes any
      # panel.
      def close_bell! : Nil
        @actions["escape"].call if @mode == Mode::Bell
      end

      def bell_counted? : Bool
        !@bell.nil?
      end

      # Each tab lists its own rows (BELLTABS): Changes the notes changed
      # since you looked, Questions the notes holding open questions.
      private def bell_row_ids(bell : Burl::Bell::Summary) : Array(Int64)
        case @bell_tab
        in .questions? then bell.asking.map(&.note_id)
        in .remarks?   then bell.remarking.map(&.note_id)
        in .changes?   then bell.tracking ? bell.updates.map(&.note_id) : [] of Int64
        in .to_accept? then to_accept_items.compact_map(&.open)
        end
      end

      # Changes with tracking off: only why it is empty, and 'Turn it on'
      # (BT4b).
      private def bell_untracked_changes?(bell : Burl::Bell::Summary) : Bool
        @bell_tab.changes? && !bell.tracking
      end

      # The popup's height for what the tab holds: U4 is 188 with two rows,
      # each row 44 more; empty is U5's 118, and BT4b's 124 for 'Turn it on'.
      private def bell_popup_h(bell : Burl::Bell::Summary) : Int32
        rows = bell_row_ids(bell).size + bell_trust_rows
        return to_accept_popup_h if @bell_tab.to_accept? && to_accept_put_off > 0
        return 124 if rows.zero? && @bell_tab.to_accept? && to_accept_unread?
        return (bell_untracked_changes?(bell) ? 124 : 118) if rows.zero?
        return to_accept_popup_h if @bell_tab.to_accept?
        144 + (rows - 1) * BELL_ROW_PITCH
      end

      # Above the footer, 4 px clear of it, right edge on the bell's: the box
      # that is drawn, and that a press inside lands in.
      #
      # U4 puts it there "so it stays left of CONTEXT (x 1059)". The bell
      # moves with the save line, though, and a short one ("saved 14:32")
      # puts it far enough right that the popup and its shadow would cover
      # CONTEXT's rule, so the right edge stops left of CONTEXT whatever the
      # bell does.
      #
      # In a narrow window there is less than U4's 440 px left of CONTEXT,
      # so the popup gives up width, down to `BELL_POPUP_MIN_W`
      # (burl-coordinator, 2026-11-05). **Below that it does cover CONTEXT**:
      # it keeps the minimum and starts at the window's left edge.
      def bell_popup_bounds : Tuple(Int32, Int32, Int32, Int32)
        right = footer_chips_left - FooterSurface::PAD
        context = @panes.context
        right = {right, context.x - 1 - BELL_SHADOW}.min if context.w > 0
        h = @bell.try { |bell| bell_popup_h(bell) } || 118
        w = right.clamp(BELL_POPUP_MIN_W, BELL_POPUP_W)
        {({right - w, 0}.max), content_h - 4 - h, w, h}
      end

      # The narrowest the popup gets, set for slice 2's one-line strip
      # (about 336 px at 11 px with the box's insets), which BELLTABS
      # moved onto two lines. The two tabs fit (BT5). A row's title, its
      # '? N open' marker and its date fit too; what changed is cut with
      # ".." where it runs out (`#draw_bell_updates`).
      BELL_POPUP_MIN_W = 340

      # U4 draws a shadow 3 px right and below the box. The panel's
      # declared rectangle covers it, so the shadow is ink inside a region;
      # it crosses the gap between the body and CONTEXT, which no pane owns.
      BELL_SHADOW = 3

      def bell_panel_bounds : Tuple(Int32, Int32, Int32, Int32)
        x, y, w, h = bell_popup_bounds
        {x, y, w + BELL_SHADOW, h + BELL_SHADOW}
      end

      # What a press in the popup can land on, where the draw puts it: the
      # two tabs, each row's band, 'Turn it on' and 'Open Updates'.
      private def bell_targets : Array({BellTarget, Tuple(Int32, Int32, Int32, Int32), Int64?})
        targets = [] of {BellTarget, Tuple(Int32, Int32, Int32, Int32), Int64?}
        bell = @bell || return targets
        x, y, w, h = bell_popup_bounds
        bell_tab_rects(bell).each { |(tab, _, rect)| targets << {BellTarget::Tab, rect, tab.value.to_i64} }
        to_accept_targets(x, y, w).each { |target| targets << target } if @bell_tab.to_accept?
        above = bell_trust_rows
        targets << {BellTarget::TrustRow, {x + 5, y + 54, w - 10, BELL_ROW_PITCH}, nil} if above > 0
        (@bell_tab.to_accept? ? [] of Int64 : bell_row_ids(bell)).each_with_index do |id, i|
          kind, payload = @bell_tab.remarks? ? {BellTarget::RemarkRow, i.to_i64} : {BellTarget::Row, id}
          targets << {kind, {x + 5, y + 54 + (i + above) * BELL_ROW_PITCH, w - 10, BELL_ROW_PITCH}, payload}
        end
        if bell_untracked_changes?(bell)
          turn_w = measure_text(BELL_TURN_ON, BELL_FONT)
          # Under the trust row's tab line it is at the line's right, where Clear all goes.
          place = above > 0 ? {x + w - 10 - turn_w, y + 28, turn_w, 16} : {x + 10, y + 54, turn_w, 16}
          targets << {BellTarget::TurnOn, place, nil}
        end
        if bell_clear_place(bell)
          cw = measure_text(CLEAR_ALL, BELL_FONT)
          targets << {BellTarget::ClearAll, {x + w - 10 - cw, y + 28, cw, 16}, nil}
        end
        if bell_cleared
          uw = measure_text(UNDO, BELL_FONT, Fonts::Face::Bold)
          targets << {BellTarget::Undo, {x + w - 10 - uw, y + h - 30, uw, 18}, nil}
        else
          targets << {BellTarget::OpenUpdates, {x + 10, y + h - 26, measure_text(BELL_OPEN, 13), 18}, nil}
        end
        targets
      end

      # Where Clear all would clear from the tab showing: Changes or
      # Remarks, while it lists something (369-R3); nil elsewhere.
      private def bell_clear_place(bell : Burl::Bell::Summary) : ClearPlace?
        return nil if bell_row_ids(bell).empty?
        case @bell_tab
        in .changes?   then ClearPlace::BellChanges
        in .remarks?   then ClearPlace::BellRemarks
        in .questions? then nil
        in .to_accept? then nil
        end
      end

      # The strip for the tab showing, if one was cleared there.
      private def bell_cleared : Cleared?
        case @bell_tab
        in .changes?   then cleared_at(ClearPlace::BellChanges)
        in .remarks?   then cleared_at(ClearPlace::BellRemarks)
        in .questions? then nil
        in .to_accept? then nil
        end
      end

      # Text at an SVG baseline: the frames place text by baseline, raylib
      # by the top of its glyph box.
      private def bell_text(text : String, x : Int32, baseline : Int32, size : Int32, color : Raylib::Color,
                            face : Fonts::Face = Fonts::Face::Regular) : Int32
        draw_text(text, x, baseline - size * 4 // 5, size, color, face)
        measure_text(text, size, face)
      end

      private def draw_bell_popup : Nil
        bell = @bell || return
        x, y, w, h = bell_popup_bounds
        Raylib.draw_rectangle(x + BELL_SHADOW, y + BELL_SHADOW, w, h, Raylib::Color.new(r: 0, g: 0, b: 0, a: 31))
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, Chrome.border)
        record_thin_outline("panel.bell.border", x, y, w, h)
        rule = Raylib::Color.new(r: 0xD0, g: 0xD0, b: 0xD0, a: 255)
        # The tabs, where the title was (REVIEW 1165 item 1).
        # The To accept tab's number is on every tab row: asked for here, off
        # the frame, and drawn when it lands.
        to_accept_ask!
        draw_bell_tabs(bell)
        if bell_row_ids(bell).empty? && bell_trust_rows.zero? && !(@bell_tab.to_accept? && to_accept_put_off > 0)
          draw_bell_empty(bell, x, y)
        else
          line = bell_line(bell)
          room = w - 20 - (bell_clear_place(bell) ? measure_text(CLEAR_ALL, BELL_FONT) + 12 : 0)
          turn_on = bell_untracked_changes?(bell)
          room -= measure_text(BELL_TURN_ON, BELL_FONT) + 12 if turn_on
          bell_text(Footer.truncate(line, room) { |s| measure_text(s, 13) }, x + 10, y + 40, 13, Palette.text)
          if bell_clear_place(bell)
            bell_text(CLEAR_ALL, x + w - 10 - measure_text(CLEAR_ALL, BELL_FONT), y + 40, BELL_FONT, Palette.link)
          end
          bell_text(BELL_TURN_ON, x + w - 10 - measure_text(BELL_TURN_ON, BELL_FONT), y + 40, BELL_FONT, Palette.link) if turn_on
          Raylib.draw_rectangle(x + 10, y + 50, w - 20, 1, rule)
          case @bell_tab
          in .questions? then draw_bell_asking(bell, x, y, w)
          in .remarks?   then draw_bell_remarking(bell, x, y, w)
          in .changes?
            draw_bell_trust_row(x, y, w) if bell_trust_rows > 0
            draw_bell_updates(bell, x, y, w)
          in .to_accept? then draw_bell_to_accept(x, y, w)
          end
        end
        if cleared = bell_cleared
          # 369-R4: the strip takes the foot row while it offers Undo.
          Raylib.draw_rectangle(x + 1, y + h - 32, w - 2, 28, cleared_band)
          bell_text(cleared.label, x + 10, y + h - 14, BELL_FONT, Palette.text)
          uw = measure_text(UNDO, BELL_FONT, Fonts::Face::Bold)
          bell_text(UNDO, x + w - 10 - uw, y + h - 14, BELL_FONT, Palette.link, Fonts::Face::Bold)
        else
          Raylib.draw_rectangle(x + 10, y + h - 34, w - 20, 1, rule)
          bell_text(BELL_OPEN, x + 10, y + h - 12, 13, Palette.link)
        end
        bell_targets.each do |(kind, rect, _)|
          name = case kind
                 in .row?, .remark_row?, .trust_row? then "panel.bell.row"
                 in .clear_all?                      then "panel.bell.clear_all"
                 in .not_now?                        then "panel.bell.not_now"
                 in .show_put_off?                   then "panel.bell.show_put_off"
                 in .open_to_accept?                 then "panel.bell.open_to_accept"
                 in .undo?                           then "panel.bell.undo"
                 in .open_updates?                   then "panel.bell.open_updates"
                 in .turn_on?                        then "panel.bell.turn_on"
                 in .tab?                            then "panel.bell.tab"
                 end
          record_region(name, *rect)
        end
      end

      # An empty tab: U5's sentence on Changes, "No open questions." on
      # Questions (BT3), and with tracking off Changes says why, over 'Turn
      # it on' (BT4b).
      private def draw_bell_empty(bell : Burl::Bell::Summary, x : Int32, y : Int32) : Nil
        if bell_untracked_changes?(bell)
          draw_bell_untracked(x, y)
        elsif @bell_tab.questions?
          bell_text("No open questions.", x + 10, y + 46, 13, Palette.text)
        elsif @bell_tab.to_accept?
          return draw_bell_to_accept_unread(x, y) if to_accept_unread?
          bell_text(to_accept_looking? ? ToAcceptFace::LOOKING : ToAcceptFace::EMPTY, x + 10, y + 46, 13, Palette.text)
        elsif @bell_tab.remarks?
          bell_text("No new remarks.", x + 10, y + 46, 13, Palette.text)
        else
          bell_text("Nothing has changed since you looked.", x + 10, y + 46, 13, Palette.text)
        end
      end

      # Why Changes lists no note with tracking off, over 'Turn it on'.
      private def draw_bell_untracked(x : Int32, y : Int32) : Nil
        bell_text(BELL_STRIP, x + 10, y + 46, 13, Palette.text)
        bell_text(BELL_TURN_ON, x + 10, y + 66, BELL_FONT, Palette.link)
      end

      # The To accept tab with no list, after a read that failed: two lines,
      # where the untracked Changes tab has its two.
      private def draw_bell_to_accept_unread(x : Int32, y : Int32) : Nil
        bell_text(ToAcceptFace::UNREAD[0], x + 10, y + 46, 13, Chrome.error)
        bell_text(ToAcceptFace::UNREAD[1], x + 10, y + 66, BELL_FONT, Chrome.hint)
      end

      private def draw_bell_updates(bell : Burl::Bell::Summary, x : Int32, y : Int32, w : Int32) : Nil
        return unless bell.tracking
        bell.updates.each_with_index do |row, i|
          ry = y + 70 + (i + bell_trust_rows) * BELL_ROW_PITCH
          draw_bell_row_title(row.title, row.open, x, ry, w)
          meta_x = x + 10
          meta_x += bell_text(BellFace.when_prefix(row.updated_at, CLOCK_OVERRIDE, TODAY_OVERRIDE), meta_x, ry + 18, 11, Chrome.hint)
          # In a narrow popup the parts can run past its edge: they stop there,
          # with "..", as every other line here is cut.
          parts = BellFace.what_parts(row.added, row.changed, row.removed)
          placed, cut = BellFace.fit_parts(parts, meta_x, x + w - 10) { |text| measure_text(text, 11) }
          placed.each do |(part, kind, part_x)|
            color = case kind
                    in .added?   then Palette.seen_added
                    in .changed? then Palette.text
                    in .removed? then Palette.seen_removed
                    in .remark?  then Palette.remark
                    end
            bell_text("#{part} ", part_x, ry + 18, 11, color)
          end
          cut.try { |cut_x| bell_text("..", cut_x, ry + 18, 11, Chrome.hint) }
        end
      end

      private def draw_bell_asking(bell : Burl::Bell::Summary, x : Int32, y : Int32, w : Int32) : Nil
        bell.asking.each_with_index do |row, i|
          ry = y + 70 + i * BELL_ROW_PITCH
          draw_bell_row_title(row.title, row.open, x, ry, w)
          asked = BellFace.asked_label(row.asked_ms, CLOCK_OVERRIDE, TODAY_OVERRIDE)
          meta = asked.empty? ? row.question : "#{asked}#{BellFace::SEP}#{row.question}"
          bell_text(Footer.truncate(meta, w - 20) { |s| measure_text(s, 11) }, x + 10, ry + 18, 11, Chrome.hint)
        end
      end

      # R1's rows: "note: line" as the title, then who and when, muted, and
      # the newest remark's first words and its new replies in the remark
      # colour, cut with "…" inside the quotes where the popup runs out.
      private def draw_bell_remarking(bell : Burl::Bell::Summary, x : Int32, y : Int32, w : Int32) : Nil
        bell.remarking.each_with_index do |row, i|
          ry = y + 70 + i * BELL_ROW_PITCH
          draw_bell_row_title("#{row.title}: #{row.line_text}", 0, x, ry, w)
          when_label = BellFace.when_label(row.at, CLOCK_OVERRIDE, TODAY_OVERRIDE)
          # A person's remark from another machine (Paul, 1522 item 6: only
          # this machine's are yours) is shown as its card shows it: the
          # time, and no device id.
          author = person?(row.author) ? "" : row.author
          head_w = measure_text(BellFace.remark_meta(author, when_label, "", 1, Int32::MAX) { 0 }[0], 11)
          head, quoted = BellFace.remark_meta(author, when_label, row.words, row.new_count,
            w - 20 - head_w) { |s| measure_text(s, 11) }
          meta_x = x + 10 + bell_text(head, x + 10, ry + 18, 11, Chrome.hint)
          bell_text(quoted, meta_x, ry + 18, 11, Palette.remark)
        end
      end

      # A row's title, and its '? N open' marker at the right (U4).
      private def draw_bell_row_title(title : String, open : Int32, x : Int32, ry : Int32, w : Int32) : Nil
        marker = BellFace.open_marker(open)
        room = w - 20 - (marker ? 70 : 0)
        bell_text(Footer.truncate(title, room) { |s| measure_text(s, 13) }, x + 10, ry, 13, Palette.link)
        return unless marker
        draw_thin_outline(x + w - 70, ry - 12, 60, 16, Palette.link)
        bell_text(marker, x + w - 65, ry, 11, Palette.link)
      end

      # --- input ------------------------------------------------------------

      private def update_bell : Nil
        return if dispatch_keys(Keys::Chain::BellCommit) { |row| fire!(row); true }
        return unless Raylib::MouseButton::Left.pressed?
        bell_click(Raylib.get_mouse_x, Raylib.get_mouse_y)
      end

      # Where a press goes while the popup is open, for the real mouse
      # (`#update_bell`) and a scripted `click:` (`#handle_click`) alike.
      # On the bell itself it closes, as the menu trigger closes its menu;
      # outside the popup it closes and does nothing else; on a target it
      # does what the target says.
      def bell_click(px : Int32, py : Int32) : Nil
        # The bell itself: its other number switches tabs, the number of
        # the tab showing closes the popup (BELLTABS).
        if in_footer_bell?(px, py)
          bell_footer_click!(footer_bell_tab_at(px))
          return
        end
        x, y, w, h = bell_popup_bounds
        unless px >= x && px < x + w && py >= y && py < y + h
          close_bell!
          return
        end
        hit = bell_targets.find do |(_, (tx, ty, tw, th), _)|
          px >= tx && px < tx + tw && py >= ty && py < ty + th
        end
        return unless hit
        kind, _, note_id = hit
        press_bell_target!(kind, note_id)
      end

      # What a press on a target of `kind` does, `payload` being the
      # target's (a row's note, a tab's value). Apart from `#bell_click`'s
      # hit test, so a headless spec, where no font measures a target's
      # width, can press one by its kind.
      def press_bell_target!(kind : BellTarget, payload : Int64?) : Nil
        note_id = payload
        case kind
        in .row?        then open_bell_row!(note_id)
        in .trust_row?  then open_bell_trust!
        in .remark_row? then note_id.try { |i| open_bell_remark!(i.to_i) }
        in .clear_all?
          bell = @bell || return
          place = bell_clear_place(bell) || return
          clear_all!(place, place.bell_remarks? ? bell.remarks : bell.changed)
        in .undo?           then undo_clear_all!
        in .not_now?        then note_id.try { |carried| to_accept_not_now!(carried) }
        in .show_put_off?   then to_accept_show_put_off!
        in .open_to_accept? then open_to_accept_page!
        in .tab?            then note_id.try { |v| pick_bell_tab!(BellFace::Tab.new(v.to_i)) }
          # The view's filter follows the tab (REVIEW 1165 item 4), with
          # tracking on only: off, the view opens on the strip, filter off
          # (Paul, 2026-11-06: "The strip, filter off").
          # From Remarks the view opens on its remarks chip (REVIEW 1522).
        in .open_updates?
          open_updates!(filter: @bell_tab.questions? && @bell.try(&.tracking) == true, remarks: @bell_tab.remarks?)
        in .turn_on?
          close_bell!
          @actions["settings"].call
        end
      end

      # A row: the note opened, in the reading view, with its changes
      # shown when its lines are marked (U4: "click a row: open the note").
      #
      # A Questions row opens its question where a search result or an
      # Updates row does: `#open_results_question!`, the reading view at
      # the heading with the reading caret on it (BELLCARET, Paul
      # 2026-11-18: "when i click a question from the bell the caret
      # should move to that quetion in thate note"; plan 369's Q6 for the
      # view). The heading is found by its stable id as the note is now,
      # so a line moved since the bell counted it is still found, and one
      # that is gone opens the note at the top and says so, as a
      # `burl://` link to a gone line does.
      private def open_bell_row!(note_id : Int64?) : Nil
        close_bell!
        id = note_id || return
        # A To accept row: the note alone. Accepting is done there.
        return navigate_to!(id) if @bell_tab.to_accept?
        if @bell_tab.questions? && (row = @bell.try(&.asking.find { |r| r.note_id == id }))
          open_bell_question!(id, row.line_id)
          return
        end
        navigate_to!(id)
        show_changes_view!
      end

      # The link's own guidance leave first, as `#follow_burl_link!` does.
      #
      # The heading is looked up in the BUFFER, not the stored rows: on the
      # note being edited, a line typed above the question and not yet
      # flushed puts the two one apart, and `#open_results_question!` reads
      # the buffer (burl-support's B2 on b60976a1). A buffer line keeps its
      # id, so this is exact.
      private def open_bell_question!(note_id : Int64, line_id : String?) : Nil
        return unless guidance_editor_left?(arrival: true)
        navigate_to!(note_id)
        # Unconditional, for `#follow_to_line!`'s reason: `#navigate_to!`
        # returns early when the pane already shows this note.
        sync_body_to_selection!
        return unless @tree.selected_row
        line = line_id.try { |id| annotation_buffer_row(id) }
        unless line
          follow_to_line!(note_id, nil, line_gone: !line_id.nil?)
          return
        end
        open_results_question!(line)
      end

      # A Remarks row (REVIEW 1522 item 1): the note opened with the caret
      # on the remarked line and its card open, which is what marks the
      # line's remarks read (item 2, `#open_remark_card!`). The line is
      # found by its stable id in the buffer as BELLCARET finds a
      # question's heading, and a line that is gone opens the note at the
      # top and says so.
      private def open_bell_remark!(index : Int32) : Nil
        row = @bell.try(&.remarking[index]?) || return
        close_bell!
        return unless guidance_editor_left?(arrival: true)
        navigate_to!(row.note_id)
        open_remark_line!(row.note_id, row.line_id)
      end

      # The note `note_id`, just navigated to, with the caret on the line
      # `line_id` and its card open; a line that is gone opens the note at
      # the top and says so. The bell's Remarks rows and the Updates view's
      # remark rows land here.
      private def open_remark_line!(note_id : Int64, line_id : String) : Nil
        sync_body_to_selection!
        return unless @tree.selected_row
        unless line = annotation_buffer_row(line_id)
          follow_to_line!(note_id, nil, line_gone: true)
          return
        end
        land_caret_on_line!(line)
        open_remark_card!(line_id)
      end

      # --- the manifest -----------------------------------------------------

      private def manifest_bell(j : JSON::Builder) : Nil
        bell = @bell || return
        j.field "bell" do
          j.object do
            j.field "tracking", bell.tracking
            j.field "changed", bell.changed
            j.field "open", bell.open
            j.field "remarks", bell.remarks
            j.field "idle", bell_idle?(bell)
            j.field "trust", BellFace.trust_row(trust_since, 100_000) { |text| measure_text(text, 13) } || ""
            j.field "popup", @mode == Mode::Bell
            j.field "tab", @bell_tab.to_s.underscore
            j.field "rows" do
              j.array do
                titles = case @bell_tab
                         in .questions? then bell.asking.map(&.title)
                         in .remarks?   then bell.remarking.map { |r| "#{r.title}: #{r.line_text}" }
                         in .changes?
                           row = BellFace.trust_row(trust_since, 100_000) { |text| measure_text(text, 13) }
                           [row].compact + (bell.tracking ? bell.updates.map(&.title) : [] of String)
                         in .to_accept? then to_accept_row_words
                         end
                titles.each { |t| j.string t }
              end
            end
          end
        end
      end
    end
  end
end
