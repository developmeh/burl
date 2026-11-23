require "./app"
require "./app_reading_remarks"

module Burl
  module UI
    # Plan 185 S2a: an annotated line carries a **remark mark** in the
    # body gutter, beside #338's conflict bar, and hovering a line in the
    # source editor tints it (frames A2, A3, C1, C4).
    #
    # ## The gutter has two tenants and one width
    #
    # `BODY_GUTTER_W` is 16px. The conflict bar and its digit keep the left
    # half (x 0-7); the remark bar sits at the right edge (x 13-15), where
    # A2/A3 put it. A line can carry both, and neither moves for the
    # other. Clicks are inert in this slice: the card they will open is
    # S2c.
    #
    # ## What a hover shows
    #
    # In edit mode, the line under the pointer is tinted in
    # `Palette.embed_band`, the transclusion card's band, because S2c's
    # expansion will be a card of that colour (C1). A remarked line also
    # shows how many remarks it has, muted, at the right. An unremarked
    # line shows a faint "+" in the remark half of the gutter instead
    # (C4), which S2d makes clickable. "- click to expand" is not
    # drawn until the click does that (coordinator, 2026-10-06).
    #
    # ## The reading view has its own mark
    #
    # This file draws the source editor's marks. A markdown note's reading
    # view draws a blue triangle instead, and the same cards, from
    # app_reading_remarks.cr (SLICE NAVREMARKS, REVIEW 1340).
    class App
      # The remark bar's x within the gutter: its right edge, so the
      # conflict bar and digit keep the left half (frame A3).
      REMARK_MARK_DX = BODY_GUTTER_W - BODY_MARK_W
      # Where the faint "+" sits in the gutter (frame C4).
      REMARK_PLUS_DX = 5
      # The "+" is the remark ink at 55% (frame C4's opacity), so it reads
      # as "you could" rather than "there is".
      REMARK_PLUS_ALPHA = 140_u8
      # The count's face size, the transclusion card header's (frame C1).
      REMARK_COUNT_SIZE = 12
      # How far the tint starts left of the text: frame C1's band starts
      # 2px before the line's first glyph.
      REMARK_TINT_LEAD = 2
      # The least room between the end of a hovered line's text and its
      # count; with less, the count is not drawn (D1).
      REMARK_COUNT_GAP = 12

      # Live remarks per line of the open note: line `stable_id` to how
      # many. Retired remarks have no line, so they are not here.
      @body_remarks = {} of String => Int32
      # File-wide lines with a live remark, for the footer (M2: the zone
      # says what the file is).
      @remarked_lines = 0
      # What the open note's remarks are, as a key for anything laid out
      # from them: each remark's id and whether it is removed or retired.
      # Its text, time and author never change once written. A count of
      # refreshes would not do: every outside write refreshes the remarks,
      # and the reading view would re-lay out the note for each one (the
      # BUG REPARSE examples in reparse_spec.cr).
      @remark_signature = ""

      # The open note's remarks as `#refresh_body_remarks!` last read them,
      # removed ones included: the reading view lays its cards out from
      # these inside the body's memo rather than reading the database
      # there, where a notebook moved away would refuse the read
      # (`PathEmptyRefused`; the away-* render scenarios).
      @body_remark_list = [] of Burl::Annotations::Annotation

      # The logical row the pointer rests on in the source editor, or nil.
      @body_line_hover : Int32? = nil
      # A script cannot move the pointer, so `line-hover:N` pins it, on
      # `@body_conflict_hover_pinned`'s pattern.
      @body_line_hover_pinned : Int32? = nil
      # What this frame drew, for the manifest: marks, and whether the
      # hover showed a "+" or a count.
      @drawn_remark_marks = 0
      @drawn_remark_plus = false
      @drawn_remark_count : Int32? = nil

      # Re-asked wherever `#refresh_body_conflicts!` is (selection load,
      # an external write) and after every flush, because a flush that
      # deletes a remarked line retires its remark (the triggers on
      # `blocks`) and the mark has to go with it.
      def refresh_body_remarks! : Nil
        @remarked_lines = @db.remarked_line_count
        counts = {} of String => Int32
        # Removed remarks too (ADR-0052's amendment): the R9 check and the
        # undo rows need them; every count below leaves them out.
        remarks = (id = @body_note_id) ? @notes.annotations(id, include_removed: true) : [] of Burl::Annotations::Annotation
        remarks.each do |remark|
          next if remark.retired? || remark.removed?
          counts[remark.line_stable_id] = counts.fetch(remark.line_stable_id, 0) + 1
        end
        @body_remarks = counts
        # The reading view lays its cards out inside the body's memo
        # (app_reading_remarks.cr), and a remark added, removed or found
        # changed moves none of that memo's other entries.
        @body_remark_list = remarks
        @remark_signature = remarks.join(',') { |r| "#{r.stable_id}:#{r.removed?}:#{r.retired?}" }
        note_present_remarks!(remarks)
        # Slice 3's CONTEXT rows, off the same read (app_annotations_context.cr).
        rebuild_annotation_rows!(remarks)
      end

      def remarked_lines : Int32
        @remarked_lines
      end

      # Whether this note's body reserves the remark half of the gutter.
      # Markdown only, and in **every mode** -- reading views included --
      # not only while editing (Paul, 2026-10-06, "16 px all the time").
      # It keys off the note, never the mode, because `app.cr`'s body
      # click switches to `EditBody` and then positions the caret, which
      # is "safe only because the body pane's origin does not depend on
      # the mode": an edit-only gutter would put that caret two
      # characters out on every click into a markdown note.
      def remark_gutter? : Bool
        @body_format == "markdown"
      end

      # --- hover ----------------------------------------------------------

      # Per frame, beside `#update_body_conflict_hover` and for its
      # reasons: a property of the pointer, not of a mode, and blocked
      # under a modal because the pointer is over the panel.
      private def update_body_line_hover : Nil
        unless editing_body? && remark_gutter? && modal_overlay_bounds.nil?
          @body_line_hover = nil
          return
        end
        if pinned = @body_line_hover_pinned
          @body_line_hover = pinned < @body_editor.line_count ? pinned : nil
          return
        end
        mx = Raylib.get_mouse_x
        my = Raylib.get_mouse_y
        @body_line_hover = @panes.body.contains?(mx, my) ? body_position_at(mx, my).try(&.row) : nil
      end

      # --- drawing --------------------------------------------------------

      # The hover's band, behind everything else on the row. Every
      # wrapped segment of the hovered line is tinted: the frame tints
      # "the WHOLE line".
      #
      # A line whose card is open takes `Palette.embed_band_mark` instead,
      # hovered or not (S2c, frame C2): the transclusion card's "this is
      # the line" tint, so the line and the card under it read as one.
      private def draw_body_line_tint(wl : RaylibWidgets::TextEditor::WrappedLine, y : Int32) : Nil
        expanded = @body_editor.line_id(wl.logical_row).try { |id| remark_card_open?(id) } || false
        return unless expanded || @body_line_hover == wl.logical_row
        x0 = body_text_x - REMARK_TINT_LEAD
        x1 = @body_pane_x + @body_pane_width
        Raylib.draw_rectangle(x0, y - 2, x1 - x0, ROW_HEIGHT, expanded ? Palette.embed_band_mark : Palette.embed_band)
        record_region(expanded ? "body.remark_line" : "body.line_hover", x0, y - 2, x1 - x0, ROW_HEIGHT)
      end

      # The remark mark, the faint "+", and the hover's count, for one
      # visible row. Only the line's **first** wrapped segment, on
      # `#draw_body_mark`'s reasoning: one line, one mark.
      private def draw_body_remark(wl : RaylibWidgets::TextEditor::WrappedLine, y : Int32) : Nil
        return unless wl.start_col.zero? && remark_gutter? && body_gutter_w > 0
        block = @body_editor.line_id(wl.logical_row)
        count = block.try { |b| @body_remarks[b]? } || 0
        hovered = @body_line_hover == wl.logical_row
        if count > 0
          x = @body_pane_x + REMARK_MARK_DX
          Raylib.draw_rectangle(x, y - 2, BODY_MARK_W, ROW_HEIGHT, Palette.remark)
          record_region("body.remark_mark", x, y - 2, BODY_MARK_W, ROW_HEIGHT)
          @drawn_remark_marks += 1
          # The mark's click target is the gutter's RIGHT half (frame A3:
          # "the conflict panel keeps priority on a click at x below
          # 408; the remark panel opens at 408 and right"), as drawn.
          if block
            half = BODY_GUTTER_W // 2
            @drawn_remark_hits << RemarkHit.new(block, @body_pane_x + half, y - 2, BODY_GUTTER_W - half, ROW_HEIGHT)
          end
        end
        return unless hovered
        if count > 0
          label = count == 1 ? "1 remark" : "#{count} remarks"
          w = measure_text(label, REMARK_COUNT_SIZE)
          x = @body_pane_x + @body_pane_width - w - REMARK_TINT_LEAD * 2
          # Only where it clears the line's own text (D1, a state no
          # frame showed: C1 was drawn at 1280, and a narrow pane put the
          # count on top of the words). Dropped rather than drawn over
          # text, because hiding what somebody is editing is worse than
          # hiding a number the mark already implies. `@drawn_remark_count`
          # stays nil, so the manifest reports what was drawn.
          text_end = body_text_x + prefix_width(wl.text, segment_face_ranges(wl), wl.text.size)
          if x >= text_end + REMARK_COUNT_GAP
            draw_text(label, x, y + 2, REMARK_COUNT_SIZE, Palette.muted)
            record_region("body.remark_count", x, y + 2, w, REMARK_COUNT_SIZE)
            @drawn_remark_count = count
          end
        else
          ink = Palette.remark
          faint = Raylib::Color.new(r: ink.r, g: ink.g, b: ink.b, a: REMARK_PLUS_ALPHA)
          x = @body_pane_x + REMARK_PLUS_DX
          draw_text("+", x, y, @settings.font_size, faint)
          record_region("body.remark_plus", x, y - 2, BODY_GUTTER_W - REMARK_PLUS_DX, ROW_HEIGHT)
          @drawn_remark_plus = true
          # Its click target, as drawn: the gutter's right half on this row
          # (S2d, frame C4 -> C5).
          half = BODY_GUTTER_W // 2
          @drawn_remark_plus_hit = {wl.logical_row, @body_pane_x + half, y - 2, BODY_GUTTER_W - half, ROW_HEIGHT}
        end
      end

      # The reading view's triangle and hover count are counted here too
      # (app_reading_remarks.cr), so the manifest reports what either view
      # drew.
      private def note_drawn_remark_mark! : Nil
        @drawn_remark_marks += 1
      end

      private def note_drawn_remark_count!(count : Int32) : Nil
        @drawn_remark_count = count
      end

      # Reset at the top of each body draw, with `@drawn_body_marks`.
      private def reset_drawn_remarks! : Nil
        @drawn_remark_marks = 0
        @drawn_remark_plus = false
        @drawn_remark_count = nil
        @drawn_remark_hits.clear
        @drawn_remark_cards.clear
        @remark_editor_rects.clear
        @drawn_remark_plus_hit = nil
        reset_drawn_remark_acts!
        # No slots unless this frame's edit path lays cards out
        # (`#refresh_remark_cards!`). The next frame's click reads the
        # slots this frame drew, so a reading-view frame must leave none:
        # app.cr's click into a body switches to EditBody and THEN places
        # the caret, and slots for cards that frame never drew would put
        # that caret rows away from where the person clicked.
        @body_card_slots = [] of BodyRows::Slot
      end

      # --- scripting ------------------------------------------------------

      # `annotate:row:text` -- a remark on line `row` of the open note,
      # through the real `Notes#annotate`, on `remote-write:`'s standing:
      # the corpus needs a state the UI cannot yet produce (S2d adds the
      # gesture). Inserting an `annotations` row by hand would skip the
      # merkle touch and the snapshot the backend takes under its lock.
      #
      # **Flushed first**, because a line typed in this session has no
      # `stable_id` until it is saved, and `annotate` refuses a line that
      # is not in `blocks`. A row past the end is a no-op, so a scenario
      # naming a line the note lacks fails on its `.rules` (no mark), not
      # on a raise inside a frame.
      def script_annotate!(row : Int32, text : String, author : String = Burl::DeviceId.current) : Nil
        id = @body_note_id || return
        flush_body!
        return if row < 0 || row >= @body_editor.line_count
        block = @body_editor.line_id(row) || return
        @notes.annotate(id, block, text, author, at: pinned_remark_at)
        refresh_body_remarks!
        # Someone else's remark reaches the app as an outside write, which
        # counts the bell again; a script writing one stands in for that, so
        # it counts too (REVIEW 1522 S2). Your own remark changes no count.
        refresh_seen! unless author == Burl::DeviceId.current
      end

      # `line-hover:row` -- pin the hover on line `row`.
      def script_line_hover!(row : Int32) : Nil
        @body_line_hover_pinned = row
        @body_line_hover = row
      end

      # --- manifest -------------------------------------------------------

      def drawn_remark_marks : Int32
        @drawn_remark_marks
      end

      def drawn_remark_plus? : Bool
        @drawn_remark_plus
      end

      def drawn_remark_count : Int32?
        @drawn_remark_count
      end

      def body_line_hover : Int32?
        @body_line_hover
      end

      # --- S2c: the card under a line (frames C2, C6) ---------------------
      #
      # A click on a remark mark opens a card UNDER its line, on the
      # transclusion card's look: a band in `Palette.embed_band` with a
      # link-coloured rule, indented `STRUCT_INDENT_PX` like a block quote.
      # It lists the line's remarks flat and in time order -- a muted
      # "23Aug2026 14:32 UTC" row over each wrapped text (an agent's remark names it
      # first: `#remark_meta_rows`) -- and ends in a
      # link-coloured "+ add remark" row (the 2026-10-04 ruling: one way to
      # add). The rows are S2b's `BodyRows` slots, so the caret, the click,
      # the scroll and Up/Down already step over them.
      #
      # **Inert apart from the mark's toggle.** No focus and no keys here:
      # the editor the add row turns into is lane-ann2d's (`#begin_remark!`),
      # and this file only exposes where its target is.

      # A mark's click target, as drawn: the right half of the gutter.
      record RemarkHit, line_id : String, x : Int32, y : Int32, w : Int32, h : Int32 do
        def covers?(px : Int32, py : Int32) : Bool
          px >= x && px < x + w && py >= y && py < y + h
        end
      end

      # One card as drawn, for the manifest and for the add row's hit test.
      record DrawnRemarkCard, line_id : String, row : Int32, remarks : Int32,
        x : Int32, y : Int32, w : Int32, h : Int32, add : {Int32, Int32, Int32, Int32}?

      # Open cards, per note and per session: note id to the line ids whose
      # card is open. Never saved, like C6's expand-all.
      @remark_cards = {} of Int64 => Set(String)
      # This frame's card rows, by line id, built before the draw so the
      # slots, the draw and the next frame's click all read one layout.
      @remark_card_lines = {} of String => Array(StyledLine)
      @drawn_remark_hits = [] of RemarkHit
      @drawn_remark_cards = [] of DrawnRemarkCard
      # The rows the source editor draws that are not in the buffer (S2b's
      # `BodyRows` slots): this frame's open cards. Declared here, beside
      # its only writers, `#refresh_remark_cards!` and
      # `#reset_drawn_remarks!`.
      @body_card_slots = [] of BodyRows::Slot
      # S2d integration: per open editor, the card row its box starts at and
      # how many rows it takes; and the box as last drawn, which is
      # `#remark_editor_rect` -- what lane-ann2d's clicks and caret read.
      @remark_card_editor = {} of String => {Int32, Int32}
      @remark_editor_rects = {} of String => {Int32, Int32, Int32, Int32}
      # The faint "+" as last drawn: its line's row and its rectangle.
      @drawn_remark_plus_hit : {Int32, Int32, Int32, Int32, Int32}? = nil

      # The row whose faint "+" is under the pointer, or nil.
      def remark_plus_at(px : Int32, py : Int32) : Int32?
        row, x, y, w, h = @drawn_remark_plus_hit || return nil
        px >= x && px < x + w && py >= y && py < y + h ? row : nil
      end

      # A press on the "+": the first remark on a line (frame C5). The card
      # opens -- and stays open once the remark is added, so it shows what
      # was written -- with its add row already turned into the editor.
      # `#begin_remark_at_row!` flushes first when the line was typed this
      # session and has no id yet.
      def start_first_remark!(row : Int32) : Nil
        begin_remark_at_row!(row)
        line_id = @body_editor.line_id(row) || return
        open_remark_card!(line_id) if remark_editing_line == line_id
      end

      # How many remarks a script has seeded, for the pinned `at`.
      @scripted_remarks = 0

      def remark_card_open?(line_id : String) : Bool
        (id = @body_note_id) ? (@remark_cards[id]?.try(&.includes?(line_id)) || false) : false
      end

      # Opening a card is reading it: its line's remarks stop being new to
      # you, however the card was opened -- the bell's row, the gutter, or
      # CONTEXT's list (REVIEW 1522 item 2, Paul 2026-11-18). The bell is
      # counted again when a mark was written.
      #
      # `read: false` opens it unread, for a caller opening many at once,
      # which then reads them all in one write (`#open_remark_cards!`).
      def open_remark_card!(line_id : String, read : Bool = true) : Nil
        id = @body_note_id || return
        (@remark_cards[id] ||= Set(String).new) << line_id
        mark_remarks_read!([line_id]) if read
      end

      # Many cards opened at once -- Expand all, a reading mark's lines --
      # read in one write and counted once (burl-support2, on S2).
      def open_remark_cards!(line_ids : Enumerable(String)) : Nil
        line_ids.each { |line_id| open_remark_card!(line_id, read: false) }
        mark_remarks_read!(line_ids)
      end

      private def mark_remarks_read!(line_ids : Enumerable(String)) : Nil
        return if line_ids.empty?
        refresh_seen! if remark_news.read_lines!(line_ids).wrote
      rescue SQLite3::Exception
      end

      # What is new in the margin for the person at this machine (S1).
      private def remark_news : Burl::RemarkNews
        Burl::RemarkNews.new(@db.db)
      end

      def close_remark_card!(line_id : String) : Nil
        id = @body_note_id || return
        @remark_cards[id]?.try(&.delete(line_id))
        # Its undo rows go with it (Paul, 2026-10-06: "until the card closes").
        forget_card_undo!(line_id)
      end

      def toggle_remark_card!(line_id : String) : Nil
        remark_card_open?(line_id) ? close_remark_card!(line_id) : open_remark_card!(line_id)
      end

      # Whether the pointer is over a remark card as drawn last frame: a
      # press there is the card's, never the caret's (F1).
      def remark_card_at?(px : Int32, py : Int32) : Bool
        @drawn_remark_cards.any? { |c| px >= c.x && px < c.x + c.w && py >= c.y && py < c.y + c.h }
      end

      # The line whose remark mark is under the pointer, by the marks as
      # drawn last frame, or nil.
      def remark_mark_at(px : Int32, py : Int32) : String?
        @drawn_remark_hits.find(&.covers?(px, py)).try(&.line_id)
      end

      # Rebuilds the open cards' rows and the slots they take, before the
      # body is laid out. Only while editing a markdown note: the reading
      # view lays its cards out as rows of its own (app_reading_remarks.cr),
      # and with no slots `BodyRows` is exactly the buffer's rows.
      private def refresh_remark_cards! : Nil
        @remark_card_lines.clear
        @remark_card_editor.clear
        forget_card_remarks!
        slots = [] of BodyRows::Slot
        id = @body_note_id
        open = id ? (@remark_cards[id]? || Set(String).new) : Set(String).new
        # The line an editor is open on always has its card (S2d: the
        # gutter's "+" opens one for a line with no remarks yet).
        editing = remark_editing_line
        if id && editing_body? && remark_gutter? && (!open.empty? || editing)
          by_line = card_remarks_of(@notes.annotations(id, include_removed: true).reject(&.retired?))
            .group_by(&.line_stable_id)
          @body_editor.line_count.times do |row|
            line_id = @body_editor.line_id(row) || next
            next unless open.includes?(line_id) || line_id == editing
            lines, editor = remark_card_rows(line_id, by_line[line_id]? || [] of Burl::Annotations::Annotation)
            @remark_card_editor[line_id] = editor if editor
            @remark_card_lines[line_id] = lines
            slots << BodyRows::Slot.new(after_row: row, rows: lines.size)
          end
        end
        @body_card_slots = slots
      end

      # One open card's rows, for either view, and where its editor's rows
      # start and how many there are when the editor is open on this line.
      #
      # S2d (frames C3, C5): the add row turns, in place, into the editor --
      # its text rows and its button row, sized by lane-ann2d's
      # `#remark_editor_rows` -- with the notice above it while a refused
      # draft is held.
      private def remark_card_rows(line_id : String, remarks : Array(Burl::Annotations::Annotation)) : {Array(StyledLine), {Int32, Int32}?}
        lines = remark_card_lines(line_id, remarks)
        return {lines, nil} unless line_id == remark_editing_line
        lines.pop
        width = remark_card_width
        if notice = remark_notice
          lines << remark_card_row([StyledSpan.new(notice, Chrome.error, EMBED_HEADER_SIZE)], width, false, false)
        end
        start = lines.size
        n = remark_editor_rows(remark_editor_box_width)
        n.times { |k| lines << remark_card_row([] of StyledSpan, width, false, k == n - 1) }
        {lines, {start, n}}
      end

      # One card's rows: the header, each remark's meta row and wrapped
      # text, and the add row. Every row is a whole `ROW_HEIGHT`, so the
      # card is whole rows (Paul, 2026-10-06) and `BodyRows.slot_rows` is
      # never needed for it.
      #
      # A remark this session removed, whose undo is still showing, is one
      # row, "remark removed - undo", in its place (R4), or "removed
      # elsewhere - undo" for another writer's removal (X1); the header counts
      # live remarks only, so a line's last one leaves "new remark" (R5).
      # Each remark's rows are recorded for the hover and the controls.
      private def remark_card_lines(line_id : String, remarks : Array(Burl::Annotations::Annotation)) : Array(StyledLine)
        width = remark_card_width
        inner = remark_editor_box_width
        live = remarks.count { |r| !r.removed? }
        header = case live
                 when 0 then "new remark"
                 when 1 then "1 remark on this line"
                 else        "#{live} remarks on this line"
                 end
        rows = [[StyledSpan.new(header, Palette.link, EMBED_HEADER_SIZE)]]
        ranges = [] of CardRemark
        remarks.each do |remark|
          first = rows.size
          if remark.removed?
            rows << remark_undo_spans(remark.stable_id)
            ranges << CardRemark.new(remark.stable_id, first, 1, true, first)
            next
          end
          meta = remark_meta_rows(remark)
          # "remove" has its own row under the time when it does not fit beside it
          # (Paul, REVIEW 1699 T-1 = B). The row is reserved whether or not the
          # remark is hovered, so the card's height does not depend on the pointer.
          meta << [] of StyledSpan unless remove_fits_beside?(meta.last?.try(&.last?).try(&.text) || "")
          meta.each { |row| rows << row }
          time_row = first + meta.size - 1
          remark.text.split('\n').each do |para|
            wrapped = wrap_rows([StyledSpan.new(para, Palette.text, @settings.font_size)], inner)
            wrapped.empty? ? (rows << [] of StyledSpan) : wrapped.each { |row| rows << row }
          end
          ranges << CardRemark.new(remark.stable_id, first, rows.size - first, false, time_row)
        end
        note_card_remarks!(line_id, ranges)
        rows << [StyledSpan.new("+ add remark", Palette.link, @settings.font_size)]
        rows.map_with_index { |spans, k| remark_card_row(spans, width, k.zero?, k == rows.size - 1) }
      end

      # The card's width, and the width of the text inside it -- which is
      # also the editor box's width, so a remark wraps in the card where it
      # wrapped while it was being typed.
      private def remark_card_width : Int32
        {body_text_width - STRUCT_INDENT_PX, EMBED_TEXT_X + EMBED_PAD + 1}.max
      end

      private def remark_editor_box_width : Int32
        {remark_card_width - EMBED_TEXT_X - EMBED_PAD, 1}.max
      end

      # Whether "remove" clears a time row's last span by `REMARK_REMOVE_PAD`: the test
      # `#draw_remark_remove` makes, as a width, so the layout can ask it before
      # anything is drawn.
      private def remove_fits_beside?(label : String) : Bool
        size = EMBED_HEADER_SIZE
        remark_card_width - REMARK_REMOVE_PAD - measure_text(REMARK_REMOVE, size) >=
          EMBED_TEXT_X + measure_text(label, size) + REMARK_REMOVE_PAD
      end

      # One card row: its band and rule, then `spans` from the text inset.
      private def remark_card_row(spans : Array(StyledSpan), width : Int32, top : Bool, bottom : Bool) : StyledLine
        line = remark_card_band(width, top, bottom)
        spans.each_with_index { |span, j| line << (j.zero? ? span.copy_with(x: EMBED_TEXT_X) : span) }
        StyledLine.new(line, STRUCT_INDENT_PX)
      end

      # The band and rule for one card row. Inset 3px at the card's top and
      # bottom, so a card does not touch the line above it or the line
      # below: the reading view's card gets that from a margin row, and a
      # margin row here would be a row of nothing between a line and its
      # remarks.
      private def remark_card_band(width : Int32, top : Bool, bottom : Bool) : Array(StyledSpan)
        dy = top ? 3 : 0
        h = ROW_HEIGHT - dy - (bottom ? 3 : 0)
        [StyledSpan.new("", Palette.embed_band, 0, x: 0, box: SpanBox.new(dy: dy, w: width, h: h)),
         StyledSpan.new("", Palette.link, 0, x: 0, box: SpanBox.new(dy: dy, w: EMBED_RULE_W, h: h))]
      end

      # A person: a device id (32 hex), or this device's own id. The second
      # only matters where `BURL_DEVICE_ID` overrides it with a name -- the
      # render harness's "burl-demo-fixture", a spec's "device-a" -- since
      # a real device id is always 32 hex. Without it every remark the
      # harness writes as this device would read as an agent's.
      private def person?(author : String) : Bool
        Burl::DeviceId.shaped?(author) || author == Burl::DeviceId.current
      end

      # A remark's meta rows: the time alone for a person, and for an agent
      # its name before the time (Paul, 2026-11-16, REVIEW 1328 item 1, frames
      # N1 and N2: "Name agents' remarks only; yours stay time-only"). That
      # amends the 2026-10-06 "no author shown" for agents; a person's author
      # is a 32-hex device id, which is not a name anybody reads, and
      # `DeviceId.shaped?` is what tells the two apart. When name and time
      # do not fit one row the name takes its own row above the time, and
      # wraps if it must: nothing is cut off.
      private def remark_meta_rows(remark : Burl::Annotations::Annotation) : Array(Array(StyledSpan))
        time = remark_time_label(remark.at)
        name = remark.author
        # An empty author (only a foreign drain writes one) has no name to show.
        if name.empty? || person?(name)
          return [[StyledSpan.new(time, Palette.muted, EMBED_HEADER_SIZE)]]
        end
        # The hovered remark's "remove" is drawn on its last meta row and
        # refuses to when that row's text crowds it (`#draw_remark_remove`).
        # So name and time share a row only where they leave "remove" room;
        # otherwise the time is a row of its own, which always has room.
        room = {remark_editor_box_width - measure_text(REMARK_REMOVE, EMBED_HEADER_SIZE) - 2 * REMARK_REMOVE_PAD, 1}.max
        one = wrap_rows([StyledSpan.new("#{name}  #{time}", Palette.muted, EMBED_HEADER_SIZE)], room)
        return one if one.size == 1
        name_rows(name, remark_editor_box_width) + [[StyledSpan.new(time, Palette.muted, EMBED_HEADER_SIZE)]]
      end

      # The name over as many rows as it needs. A word wider than the row
      # (a long hostname is one) is not broken by `#wrap_rows`, which breaks
      # only links, so such a name is cut by character, as a link is.
      private def name_rows(name : String, room : Int32) : Array(Array(StyledSpan))
        wide = name.split.any? { |word| measure_text(word, EMBED_HEADER_SIZE) > room }
        return wrap_rows([StyledSpan.new(name, Palette.muted, EMBED_HEADER_SIZE)], room) unless wide
        LinkBreak.rows(name, room) { |text| measure_text(text, EMBED_HEADER_SIZE) }.map do |from, count|
          [StyledSpan.new(name[from, count], Palette.muted, EMBED_HEADER_SIZE)]
        end
      end

      # The time as the bell and the Updates rows print it, "23Aug2026 14:32
      # UTC" (`BellFace.stamp`). An unparseable
      # stamp is shown as stored rather than hidden.
      def remark_time_label(at : String) : String
        BellFace.stamp(Time.parse_iso8601(at))
      rescue Time::Format::Error
        at
      end

      # Draws every open card on its slot rows, after the buffer's rows.
      # A card whose line is above the view still draws the rows of it that
      # are in view, which is why this is its own pass rather than part of
      # the buffer loop (that loop skips an off-screen line entirely).
      private def draw_remark_cards(rows : BodyRows, wrapped : Array(RaylibWidgets::TextEditor::WrappedLine)) : Nil
        return if @remark_card_lines.empty?
        last_of = {} of Int32 => Int32
        wrapped.each_with_index { |wl, i| last_of[wl.logical_row] = i }
        @remark_card_lines.each do |line_id, lines|
          row = (0...@body_editor.line_count).find { |r| @body_editor.line_id(r) == line_id } || next
          last = last_of[row]? || next
          first_v = rows.visual_of(last) + 1
          row_y = ->(k : Int32) { rows.y_of(first_v + k, @body_scroll.offset, body_text_top) }
          shown = ->(k : Int32) { first_v + k >= @body_scroll.offset && first_v + k < @body_scroll.offset + body_visible_rows }
          draw_open_card(line_id, lines, row, row_y, shown, @remark_card_editor[line_id]?, true)
        end
      end

      # One open card, in either view: its rows, the remark under the
      # pointer tinted with "remove" on its time row (R1, R2), each undo
      # row's "undo" (R4), the add row's target, and the editor in its box.
      # `row_y` is the y of the card's row `k` (the text row the body loops
      # use) and `shown` whether that row is on screen. The source editor
      # draws every row here (`all`); the reading view's producer already
      # laid the rows out and `#draw_structured` drew them, so only a
      # hovered remark's rows are drawn again, tinted.
      private def draw_open_card(line_id : String, lines : Array(StyledLine), row : Int32,
                                 row_y : Proc(Int32, Int32), shown : Proc(Int32, Bool),
                                 editor : {Int32, Int32}?, all : Bool) : Nil
        left = body_text_x + STRUCT_INDENT_PX
        width = remark_card_width
        add = nil.as({Int32, Int32, Int32, Int32}?)
        hovered = hovered_card_remark(line_id, left, width, row_y)
        ranges = @card_remarks[line_id]? || [] of CardRemark
        lines.each_with_index do |line, k|
          next unless shown.call(k)
          y = row_y.call(k)
          in_hover = hovered && k >= hovered.first && k < hovered.first + hovered.rows
          if in_hover
            draw_card_line(tinted_card_line(line), y)
          elsif all
            draw_card_line(line, y)
          end
          if (h = hovered) && k == h.time_row
            draw_remark_remove(h, line_id, line.spans.last?.try(&.text) || "", left, width, y)
          end
          if undo = ranges.find { |c| c.undo && c.first == k }
            draw_remark_undo(undo, line_id, left, y)
          end
          # The add row is the last row unless an editor took its place.
          if k == lines.size - 1 && editor.nil?
            add = {left, y - 2, width, ROW_HEIGHT}
            record_region("body.remark_add", left, y - 2, width, ROW_HEIGHT)
          end
        end
        top = row_y.call(0) - 2
        record_region("body.remark_card", left, top, width, lines.size * ROW_HEIGHT)
        remarks = (@body_remarks[line_id]? || 0)
        @drawn_remark_cards << DrawnRemarkCard.new(line_id, row, remarks, left, top, width,
          lines.size * ROW_HEIGHT, add)
        return unless editor
        start, n = editor
        box = {left + EMBED_TEXT_X, top + start * ROW_HEIGHT, remark_editor_box_width, n * ROW_HEIGHT}
        @remark_editor_rects[line_id] = box
        draw_remark_editor(*box)
      end

      # **The seam with lane-ann2d**: the remark editor's box (x, y, w, h,
      # window pixels) inside the card under `line_id`, text rows from the
      # top and the button row last, as last drawn -- or nil when that
      # line has no editor drawn. The editor's clicks, its caret and its
      # buttons all read this, so they agree with what is on screen.
      def remark_editor_rect(line_id : String) : {Int32, Int32, Int32, Int32}?
        @remark_editor_rects[line_id]?
      end

      # The line whose card's "+ add remark" row is under the pointer, or
      # nil: lane-ann2d's click target for starting a remark, by the add
      # rows drawn last frame. Here, in the S2d layer, beside its caller
      # (`#remark_press_line`): on S2c alone it had none, and
      # `burl-unreachable` rightly refused it there.
      def remark_add_line_at(px : Int32, py : Int32) : String?
        @drawn_remark_cards.find { |c|
          (a = c.add) && px >= a[0] && px < a[0] + a[2] && py >= a[1] && py < a[1] + a[3]
        }.try(&.line_id)
      end

      # The editor in its box, as frame C3 draws it: a field outlined in
      # the link colour while it has the keyboard (quiet otherwise, after a
      # click outside), its text from exactly lane-ann2d's
      # `#remark_row_positions` -- the wrap its caret and clicks use, so
      # glyphs and caret cannot disagree -- scrolled to `@remark_top`, and
      # under it [add], [cancel] and their shortcuts, muted, never the only
      # way (the 2026-10-04 ruling).
      private def draw_remark_editor(x : Int32, y : Int32, w : Int32, h : Int32) : Nil
        text_h = h - ROW_HEIGHT
        focused = remark_editing?
        Raylib.draw_rectangle(x, y + 2, w, text_h - 2, Palette.background)
        draw_thin_outline(x, y + 2, w, text_h - 2, focused ? Palette.link : Chrome.border_quiet)
        record_region("body.remark_editor", x, y + 2, w, text_h - 2)
        size = @settings.font_size
        positions = remark_row_positions(w)
        visible = text_h // ROW_HEIGHT
        cursor = @remark_editor.cursor
        selections = @remark_editor.selection_ranges
        positions.each_with_index do |(row, from, to), q|
          next if q < @remark_top || q >= @remark_top + visible
          text = @remark_editor.line(row)
          ty = y + (q - @remark_top) * ROW_HEIGHT + 4
          tx = x + REMARK_PAD
          selections.each do |(a, b)|
            lo = row == a.row ? {a.col, from}.max : (row > a.row ? from : nil)
            hi = row == b.row ? {b.col, to}.min : (row < b.row ? to : nil)
            next unless lo && hi && lo < hi && a.row <= row && row <= b.row
            sx = tx + measure_text(text[from, lo - from], size)
            Raylib.draw_rectangle(sx, ty - 2, measure_text(text[lo, hi - lo], size), ROW_HEIGHT, HIGHLIGHT)
          end
          draw_text(text[from, to - from], tx, ty, size, Palette.text)
          # The caret on the row that holds it: the last drawn row whose
          # span reaches the column, so a caret at a soft wrap sits at the
          # start of the next row, as the body's does.
          if focused && cursor.row == row && cursor.col >= from && cursor.col <= to &&
             positions[q + 1]?.try { |(r2, f2, _)| r2 == row && cursor.col >= f2 } != true
            cx = tx + measure_text(text[from, cursor.col - from], size)
            Raylib.draw_rectangle(cx, ty - 2, 2, ROW_HEIGHT, Chrome.ink)
            record_region("body.remark_caret", cx, ty - 2, 2, ROW_HEIGHT)
          end
        end
        line = remark_editing_line || return
        add, cancel = remark_button_rects(line) || return
        Raylib.draw_rectangle(add[0], add[1], add[2], add[3], Palette.link)
        draw_text("add", add[0] + 8, add[1] + 2, EMBED_HEADER_SIZE + 2, Palette.background)
        draw_thin_outline(cancel[0], cancel[1], cancel[2], cancel[3], Chrome.border)
        draw_text("cancel", cancel[0] + 8, cancel[1] + 2, EMBED_HEADER_SIZE + 2, Palette.text)
        record_region("body.remark_add_button", *add)
        record_region("body.remark_cancel_button", *cancel)
        draw_remark_hint(cancel)
      end

      REMARK_HINT = "Ctrl+Enter / Esc"

      # The shortcuts muted after [cancel], only where the whole of them
      # fits inside the body pane (plan 185 backlog, burl-ff): at 800x450
      # the pane ends before [cancel]'s right edge plus the gap, and the hint
      # ran under CONTEXT, where none of it showed. Dropped rather than cut,
      # as the hover count is (D1); the two buttons say what they do.
      private def draw_remark_hint(cancel : {Int32, Int32, Int32, Int32}) : Nil
        x = cancel[0] + cancel[2] + 16
        w = measure_text(REMARK_HINT, EMBED_HEADER_SIZE)
        return if x + w > @body_pane_x + @body_pane_width # rule:hintfits
        draw_text(REMARK_HINT, x, cancel[1] + 4, EMBED_HEADER_SIZE, Palette.muted)
        record_region("body.remark_hint", x, cancel[1] + 4, w, EMBED_HEADER_SIZE)
      end

      # One card row at `y` (the text baseline row the buffer loop uses):
      # boxes from the row's top, text at `y`, and each span placed as
      # `#place_structured` places it -- a pinned `x` moves the pen.
      private def draw_card_line(line : StyledLine, y : Int32) : Nil
        left = body_text_x + line.indent
        x = left
        line.spans.each do |span|
          if pinned = span.x
            x = left + pinned
          end
          if box = span.box
            Raylib.draw_rectangle(x, y - 2 + box.dy, box.w, box.h, span.color)
          else
            draw_text(span.text, x, y + span.dy, span.size, span.color, span.face)
          end
          x += span_width(span)
        end
      end

      # `remark-toggle:row` -- open or close the card of line `row`, as a
      # click on its mark does. A script cannot click the gutter in
      # EditBody (press_route.cr's comment: a scripted `click:` lands in
      # `#handle_click`, not the editor's router), so this is the only way
      # a scenario reaches a card.
      def script_remark_toggle!(row : Int32) : Nil
        return if row < 0 || row >= @body_editor.line_count
        flush_body!
        line_id = @body_editor.line_id(row) || return
        toggle_remark_card!(line_id)
      end

      # The `at` a scripted remark is stamped with: the harness's own pins
      # (`BURL_UI_TODAY`, `BURL_UI_CLOCK`) plus one minute per remark
      # seeded so far, so a card's time rows are the same on every run
      # and distinct, which also fixes their order. Without both pins it is
      # nil, and `Annotations#annotate` stamps the remark itself: now, but
      # never before a remark already on the line (plan 185 slice 5).
      private def pinned_remark_at : String?
        n = @scripted_remarks
        @scripted_remarks += 1
        today = TODAY_OVERRIDE
        clock = CLOCK_OVERRIDE
        return nil unless today && clock
        base = Time.parse_utc("#{today} #{clock}", "%Y-%m-%d %H:%M")
        (base + n.minutes).to_s("%Y-%m-%dT%H:%M:%S.%LZ")
      end

      def drawn_remark_cards : Array(DrawnRemarkCard)
        @drawn_remark_cards
      end
    end
  end
end
