require "./app"
require "./app_stamps"
require "./app_stamp_drag"
require "./app_stamp_panel"
require "./app_stamp_hover"

module Burl
  module UI
    # A markdown note's remarks in the reading view (plan 185, SLICE
    # NAVREMARKS, frames NR1-NR9 approved in REVIEW 1340 on 2026-11-16).
    #
    # ## What Paul ruled
    #
    # - Each line with remarks gets a **blue right-facing triangle** in the
    #   gutter's right half: the removed-lines wedge's 6x11 shape
    #   (`#draw_seen_wedges`) in `Palette.link`, on the row where the line
    #   starts. Every line starts collapsed.
    # - A click on the triangle opens the line's card under it, and the
    #   triangle **points down** while the card is open (NR3, NR9).
    # - The card is the source editor's card, built by the same code
    #   (`#remark_card_rows`), with the same controls: reply through
    #   "+ add remark", remove, undo (NR4, NR5).
    # - **A line inside a paragraph** keeps the paragraph whole: only the
    #   line's own words take the band, and its card opens after the
    #   paragraph (NR6a). One triangle per row: a row where two remarked
    #   lines start opens both cards, in line order.
    # - The gutter's only other tenant here is the changes view's bar, in
    #   the left half (NR7). Conflict bars and the red wedge stay
    #   editor-only.
    # - Pointer only. Open cards are the source editor's set
    #   (`@remark_cards`): kept for the session and shared by both views.
    #
    # ## Why the cards are rows of the reading view
    #
    # The reading view is an array of `StyledLine`, one per row, and
    # several features keep tables indexed by row while the producer runs
    # (a table's cells, a board's header, an embed card's header). A card
    # spliced in afterwards would shift every row below it out of step with
    # those tables. So the producer emits each card itself, at the end of
    # the block that holds its line (`#reading_remarks_after_block`), and
    # every table built after it counts its rows. The rows carry no `src`,
    # so the reading caret, Ctrl+F and a selection pass over them.
    #
    # What changes per frame -- the triangles' direction, a hover, the
    # remove and undo controls, the editor's text -- is drawn over those
    # rows by `#draw_reading_remarks_under` and `#draw_reading_remarks_over`.
    @[Part("window")]
    class App
      # The triangle's left edge in the gutter: the right half, where the
      # source editor's amber bar sits (frame A3's split), 1px clear of the
      # text at `BODY_GUTTER_W`.
      READING_MARK_DX = 9
      # The wedge's size, `SEEN_WEDGE_W` x `SEEN_WEDGE_H`: Paul asked for
      # "a blue right facing triangle like the red deleted one".
      READING_MARK_W = SEEN_WEDGE_W
      READING_MARK_H = SEEN_WEDGE_H

      # A row's triangle: the lines that start on it, in line order.
      record ReadingMark, row : Int32, line_ids : Array(String)
      # A card the producer emitted: its line, its first row in the view,
      # how many rows, and its editor's rows when the editor is open on it.
      record ReadingCard, line_id : String, first : Int32, rows : Int32, editor : {Int32, Int32}?
      # Where a line's text sits: its rows, and whether it is alone on all
      # of them (a list item, a heading), so its band can run the row's
      # whole width as the source editor's does.
      record ReadingLine, rows : Array(Int32), whole : Bool

      # Armed for one body production and cleared after it: the stable id
      # of each line of the text the producer is reading, and where each
      # line starts. Empty for every other production -- an embed's line,
      # another note -- which therefore places no triangles and no cards.
      @reading_line_ids = [] of String?
      @reading_line_starts = [] of Int32
      @reading_remarks_by_line = {} of String => Array(Burl::Annotations::Annotation)
      @reading_emitted = Set(String).new
      # The first row the next block's call has not yet looked at.
      @reading_scan_from = 0
      # The first source line no block has owned yet, the last row a block
      # drew characters on, and the source the producer is reading.
      @reading_next_line = 0
      @reading_last_row : Int32? = nil
      @reading_source_lines = [] of String
      # What the last body production placed. Kept with the memo it came
      # from: a frame that reuses the memo reuses these.
      @reading_marks = [] of ReadingMark
      @reading_cards = [] of ReadingCard
      @reading_lines = {} of String => ReadingLine
      @reading_card_remarks = {} of String => Array(CardRemark)

      # Whether this frame's body is a markdown note's reading view, the
      # only view these marks are drawn in.
      def reading_remarks_shown? : Bool
        remark_gutter? && @shown.nil? && !editing_body? && !updates_shown? && !to_accept_page_shown?
      end

      # The memo key's entry for everything a card's rows are built from
      # that the body's other key entries do not name: which cards are
      # open, the remarks themselves, an open editor's size and notice,
      # and the undo rows.
      def reading_remarks_key : String
        id = @body_note_id || return ""
        open = (@remark_cards[id]? || Set(String).new).to_a.sort!.join(',')
        editor = remark_editing_line.try { |line| "#{line}:#{remark_editor_rows(remark_editor_box_width)}:#{remark_notice}" }
        "#{open}|#{@remark_signature}|#{editor}|#{@remark_undo.keys.sort!.join(',')}"
      end

      # --- production -----------------------------------------------------

      # Called before the body's producer runs on `source`, with each of
      # its lines' stable ids (nil for a line the note does not have, such
      # as a removed line the changes view puts back).
      def arm_reading_remarks!(source : String, ids : Array(String?)) : Nil
        @reading_marks = [] of ReadingMark
        @reading_cards = [] of ReadingCard
        @reading_lines = {} of String => ReadingLine
        @reading_card_remarks = {} of String => Array(CardRemark)
        @reading_emitted = Set(String).new
        @reading_scan_from = 0
        @reading_next_line = 0
        @reading_last_row = nil
        @reading_line_ids = [] of String?
        return unless remark_gutter? && @body_note_id
        @reading_line_ids = ids
        @reading_source_lines = source.split('\n')
        starts = [0]
        source.each_char_with_index { |c, i| starts << i + 1 if c == '\n' }
        @reading_line_starts = starts
        @reading_remarks_by_line = card_remarks_of(@body_remark_list.reject(&.retired?))
          .group_by(&.line_stable_id)
      end

      # Called after the producer, with what it produced: the lines after
      # the last block (blank lines at the note's end) go to the last drawn
      # row, and their cards after everything.
      def disarm_reading_remarks!(lines : Array(StyledLine)) : Nil
        if !@reading_line_ids.empty? && (row = @reading_last_row)
          place_reading_lines!(lines, (@reading_next_line...@reading_source_lines.size).to_h { |i| {i, [row]} },
            Set(Int32).new, ->(_r : Int32) { true })
        end
        @reading_line_ids = [] of String?
      end

      # The stable ids of the body's own lines, for `#arm_reading_remarks!`.
      def body_line_ids : Array(String?)
        Array(String?).new(@body_editor.line_count) { |row| @body_editor.line_id(row) }
      end

      # The end of one block: the rows laid out since the last call are its.
      # Each line with remarks, or with an open card, gets a triangle on the
      # first of those rows its text is on; each open line's card is
      # appended after them. A list item's paragraph ends a block of its
      # own, so a card opens under its item, and the list's own call after
      # it finds no new rows. Rows between blocks (a separating blank row, a
      # board, an embed card) carry no `src` here, so they place nothing.
      #
      # **A line the view draws no character of** -- a code fence, a table's
      # delimiter row, `---`, a blank line, a link reference definition --
      # takes the nearest drawn row of the block it belongs to, and shares
      # that row's triangle (the coordinator's ruling on burl-support's F1,
      # 2026-11-16; REVIEW 1340's as-built item). Blocks arrive in source
      # order, so a block owns the undrawn lines since the last block, the
      # undrawn lines among its own, and a closing fence after its last.
      def reading_remarks_after_block(lines : Array(StyledLine)) : Nil
        return if @reading_line_ids.empty? || @md_embedding
        start = @reading_scan_from
        stop = lines.size
        @reading_scan_from = stop
        return if stop <= start
        rows_of = {} of Int32 => Array(Int32)
        lines_on = {} of Int32 => Set(Int32)
        (start...stop).each do |r|
          lines[r].spans.each do |span|
            span.src.try &.each do |o|
              next if o < 0
              index = reading_line_index(o)
              (lines_on[r] ||= Set(Int32).new) << index
              rows = (rows_of[index] ||= [] of Int32)
              rows << r unless rows.last? == r
            end
          end
        end
        drawn = rows_of.keys.to_set
        claim_undrawn_lines!(rows_of, (start...stop).find { |r| !lines[r].spans.empty? } || stop - 1)
        place_reading_lines!(lines, rows_of, drawn, ->(r : Int32) { (lines_on[r]?.try(&.size) || 0) <= 1 })
      end

      # Adds each undrawn line this block owns to `rows_of`, on the drawn
      # row nearest it: the first row of the drawn line before it, or the
      # block's first drawn row when none is before it.
      #
      # A block that draws rows but no characters (`---`, an empty heading,
      # and a table, whose cells carry no `src`) owns the pending lines
      # through the end of its run of non-blank lines, and puts them all on
      # its first row that has anything on it, `first_row`. So every line
      # of a table shares its header row's triangle.
      private def claim_undrawn_lines!(rows_of : Hash(Int32, Array(Int32)), first_row : Int32) : Nil
        first = @reading_next_line
        if rows_of.empty?
          i = first
          seen = false
          while i < @reading_source_lines.size
            blank = @reading_source_lines[i].blank?
            break if blank && seen
            seen ||= !blank
            rows_of[i] = [first_row]
            i += 1
          end
          @reading_next_line = i
          @reading_last_row = first_row
          return
        end
        drawn = rows_of.keys.sort!
        min, max = drawn.first, drawn.last
        (first...max).each do |line|
          next if rows_of.has_key?(line)
          before = drawn.reverse.find { |d| d < line } || min
          rows_of[line] = [rows_of[before].first]
        end
        fence = @reading_source_lines[max + 1]?.try { |t| t.lstrip.starts_with?("```") || t.lstrip.starts_with?("~~~") }
        rows_of[max + 1] = [rows_of[max].last] if fence
        @reading_next_line = {@reading_next_line, max + (fence ? 2 : 1)}.max
        @reading_last_row = rows_of[max].last
      end

      # Each line in `rows_of`, in line order: its rows recorded for the
      # band, a triangle on its first row if it has remarks or an open
      # card, and the open cards appended after the block. `drawn` are the
      # lines whose own characters are on those rows; a claimed line is
      # banded as its row is (`whole_row`).
      private def place_reading_lines!(lines : Array(StyledLine), rows_of : Hash(Int32, Array(Int32)),
                                       drawn : Set(Int32), whole_row : Proc(Int32, Bool)) : Nil
        open = (id = @body_note_id) ? (@remark_cards[id]? || Set(String).new) : Set(String).new
        editing = remark_editing_line
        cards = [] of String
        conflict_card = false
        rows_of.keys.sort!.each do |index|
          line_id = @reading_line_ids[index]? || next
          next if @reading_emitted.includes?(line_id)
          rows = rows_of[index]
          whole = drawn.includes?(index) ? rows.all? { |r| whole_row.call(r) } : whole_row.call(rows.first)
          @reading_lines[line_id] = ReadingLine.new(rows, whole)
          # Plan 2052 S2b: a conflicted line's mark, and its card after the
          # block when it is the unfolded one (app_conflict_card.cr).
          conflict_card = true if note_reading_conflict!(line_id, rows.first)
          carded = open.includes?(line_id) || line_id == editing
          next unless carded || (@body_remarks[line_id]? || 0) > 0
          note_reading_mark!(rows.first, line_id)
          cards << line_id if carded
        end
        cards.each { |line_id| emit_reading_card!(lines, line_id) }
        emit_reading_conflict_card!(lines) if conflict_card
        @reading_scan_from = lines.size
      end

      # Which line of the armed source `offset` is on.
      private def reading_line_index(offset : Int32) : Int32
        (@reading_line_starts.bsearch_index { |s| s > offset } || @reading_line_starts.size) - 1
      end

      # A row's triangle holds every line on it, in line order. A claimed
      # line can join a row whose triangle an earlier line already made.
      private def note_reading_mark!(row : Int32, line_id : String) : Nil
        if mark = @reading_marks.find(&.row.==(row))
          mark.line_ids << line_id
        else
          @reading_marks << ReadingMark.new(row, [line_id])
          @reading_marks.sort_by!(&.row)
        end
      end

      private def emit_reading_card!(lines : Array(StyledLine), line_id : String) : Nil
        @reading_emitted << line_id
        card, editor = remark_card_rows(line_id, @reading_remarks_by_line[line_id]? || [] of Burl::Annotations::Annotation)
        # `#remark_card_rows` recorded the card's remark ranges for the hover
        # and the controls, and the source editor's next frame clears them;
        # these are this view's copy, put back before each draw.
        @reading_card_remarks[line_id] = @card_remarks[line_id]? || [] of CardRemark
        @reading_cards << ReadingCard.new(line_id, lines.size, card.size, editor)
        lines.concat(card)
      end

      # --- geometry -------------------------------------------------------

      # The y of view row `row`'s text, on `#place_structured`'s grid.
      private def reading_row_y(row : Int32) : Int32
        (row - @body_scroll.offset) * ROW_HEIGHT + body_text_top
      end

      private def reading_row_shown?(row : Int32) : Bool
        row >= @body_scroll.offset && row < @body_scroll.offset + body_visible_rows
      end

      # The triangle under (`px`, `py`): the gutter's right half on its row.
      # Pure geometry over the memo, so a scripted `click:` resolves before
      # the first frame is drawn.
      def reading_mark_at(px : Int32, py : Int32) : ReadingMark?
        return nil unless reading_remarks_shown? && structured_body_lines
        half = BODY_GUTTER_W // 2
        return nil unless px >= @body_pane_x + half && px < @body_pane_x + BODY_GUTTER_W
        @reading_marks.find do |mark|
          next false unless reading_row_shown?(mark.row)
          top = reading_row_y(mark.row) - 2
          py >= top && py < top + ROW_HEIGHT
        end
      end

      # A triangle's lines are open together: a click closes them all when
      # any is open, and opens them all otherwise.
      private def reading_mark_open?(mark : ReadingMark) : Bool
        mark.line_ids.any? { |line_id| remark_card_open?(line_id) }
      end

      def toggle_reading_mark!(mark : ReadingMark) : Nil
        if reading_mark_open?(mark)
          mark.line_ids.each { |line_id| close_remark_card!(line_id) }
        else
          open_remark_cards!(mark.line_ids)
        end
      end

      # --- drawing --------------------------------------------------------

      # Under the text: the band behind each open line (the marked tint,
      # NR3) and behind the hovered triangle's lines (the hover tint, NR2),
      # then the triangles.
      def draw_reading_remarks_under(lines : Array(StyledLine)) : Nil
        return unless reading_remarks_shown? && body_gutter_w > 0
        hovered = reading_mark_at(*remark_pointer)
        @reading_lines.each do |line_id, line|
          if remark_card_open?(line_id)
            draw_reading_band(lines, line_id, line, Palette.embed_band_mark, "body.remark_line")
          elsif hovered.try(&.line_ids.includes?(line_id))
            draw_reading_band(lines, line_id, line, Palette.embed_band, "body.line_hover")
          end
        end
        @reading_marks.each do |mark|
          next unless reading_row_shown?(mark.row)
          draw_reading_mark(mark, reading_row_y(mark.row) - 2 + ROW_HEIGHT // 2)
        end
        draw_reading_count(lines, hovered) if hovered
      end

      # A line alone on its rows is banded across the row, as the source
      # editor bands it; a line sharing a row with another is banded under
      # its own characters only (NR6a).
      private def draw_reading_band(lines : Array(StyledLine), line_id : String, line : ReadingLine,
                                    color : Raylib::Color, region : String) : Nil
        if line.whole
          x0 = body_text_x - REMARK_TINT_LEAD
          x1 = @body_pane_x + @body_pane_width
          line.rows.each do |row|
            next unless reading_row_shown?(row)
            top = reading_row_y(row) - 2
            Raylib.draw_rectangle(x0, top, x1 - x0, ROW_HEIGHT, color)
            record_region(region, x0, top, x1 - x0, ROW_HEIGHT)
          end
          return
        end
        place_structured(lines).each do |placed|
          span = placed.span
          src = span.src || next
          next unless line.rows.any? { |row| reading_row_shown?(row) && placed.y == reading_row_y(row) }
          band_runs(src, line_id).each do |(from, to)|
            x = placed.x + measure_text(span.text[0, from], span.size, span.face)
            w = measure_text(span.text[from, to - from], span.size, span.face)
            Raylib.draw_rectangle(x, placed.y - 2, w, ROW_HEIGHT, color)
            record_region(region, x, placed.y - 2, w, ROW_HEIGHT)
          end
        end
      end

      # The character runs of a span whose source is `line_id`'s line, as
      # `{from, to}` indices into the span's text. The line's extent is read
      # off the body: the producer's offsets are the body's here, the only
      # view this draws in being the plain reading view and the changes
      # view, whose offsets `#seen_body_src` moves onto the body.
      private def band_runs(src : Array(Int32), line_id : String) : Array({Int32, Int32})
        row = (0...@body_editor.line_count).find { |r| @body_editor.line_id(r) == line_id } || return [] of {Int32, Int32}
        from = body_line_start(row)
        to = from + @body_editor.line(row).size
        runs = [] of {Int32, Int32}
        run = nil.as(Int32?)
        src.each_with_index do |o, k|
          inside = o >= from && o < to
          if inside && run.nil?
            run = k
          elsif !inside && (r = run)
            runs << {r, k}
            run = nil
          end
        end
        run.try { |r| runs << {r, src.size} }
        runs
      end

      private def body_line_start(row : Int32) : Int32
        start = 0
        row.times { |r| start += @body_editor.line(r).size + 1 }
        start
      end

      # One triangle, right-facing while its lines are closed and turned
      # down while one is open (NR9), centred on `yc`. Columns (or rows) of
      # 1px rectangles, for `#draw_seen_wedges`' reason: a filled triangle
      # rasterises differently between hardware GL and llvmpipe.
      private def draw_reading_mark(mark : ReadingMark, yc : Int32) : Nil
        x0 = @body_pane_x + READING_MARK_DX
        ink = Palette.link
        if reading_mark_open?(mark)
          xc = x0 + 1
          READING_MARK_W.times do |r|
            half = (READING_MARK_H // 2) * (READING_MARK_W - r) // READING_MARK_W
            Raylib.draw_rectangle(xc - half, yc - 3 + r, 2 * half + 1, 1, ink)
          end
          record_region("body.remark_triangle", xc - READING_MARK_H // 2, yc - 3, READING_MARK_H, READING_MARK_W)
        else
          READING_MARK_W.times do |col|
            half = (READING_MARK_H // 2) * (READING_MARK_W - col) // READING_MARK_W
            Raylib.draw_rectangle(x0 + col, yc - half, 1, 2 * half + 1, ink)
          end
          record_region("body.remark_triangle", x0, yc - READING_MARK_H // 2, READING_MARK_W, READING_MARK_H)
        end
        note_drawn_remark_mark!
      end

      # The hovered triangle's count, muted at the row's right end, and
      # dropped where it would not clear the row's own text (Paul,
      # 2026-10-06: the hover count's D1 rule).
      private def draw_reading_count(lines : Array(StyledLine), mark : ReadingMark) : Nil
        count = mark.line_ids.sum { |line_id| @body_remarks[line_id]? || 0 }
        return if count.zero? || !reading_row_shown?(mark.row)
        label = count == 1 ? "1 remark" : "#{count} remarks"
        w = measure_text(label, REMARK_COUNT_SIZE)
        x = @body_pane_x + @body_pane_width - w - REMARK_TINT_LEAD * 2
        y = reading_row_y(mark.row)
        text_end = place_structured(lines).select { |p| p.y == y }.max_of? { |p| p.x + span_width(p.span) } || body_text_x
        return unless x >= text_end + REMARK_COUNT_GAP
        draw_text(label, x, y + 2, REMARK_COUNT_SIZE, Palette.muted)
        record_region("body.remark_count", x, y + 2, w, REMARK_COUNT_SIZE)
        note_drawn_remark_count!(count)
      end

      # Over the text: each open card's hovered remark, its "remove", its
      # undo rows, its add row's target and its editor, through the source
      # editor's own `#draw_open_card`.
      def draw_reading_remarks_over(lines : Array(StyledLine)) : Nil
        return unless reading_remarks_shown?
        @reading_card_remarks.each { |line_id, ranges| note_card_remarks!(line_id, ranges) }
        @reading_cards.each do |card|
          rows = lines[card.first, card.rows]
          next unless rows.size == card.rows
          row_y = ->(k : Int32) { reading_row_y(card.first + k) }
          shown = ->(k : Int32) { reading_row_shown?(card.first + k) }
          line_row = (0...@body_editor.line_count).find { |r| @body_editor.line_id(r) == card.line_id } || -1
          draw_open_card(card.line_id, rows, line_row, row_y, shown, card.editor, false)
        end
      end

      # --- presses --------------------------------------------------------

      # A press in the reading view: a triangle opens or closes its lines'
      # cards; "remove" and "undo" act; "+ add remark", or the editor a
      # click outside left open, takes the keyboard; any other press on a
      # card is the card's and does nothing. False everywhere else, where
      # the reading view's own click goes on as before. Only in `Tree`: an
      # overlay mode (a menu, Settings) leaves the reading view drawn behind
      # it, and a press there is the overlay's.
      def reading_remark_press!(px : Int32, py : Int32) : Bool
        return false unless @mode == Mode::Tree && reading_remarks_shown?
        if mark = reading_mark_at(px, py)
          toggle_reading_mark!(mark)
          return true
        end
        if (act = remark_act_at(px, py)) && (act.kind.remove? || act.kind.undo?)
          press_remark_act!(act)
          return true
        end
        if line = remark_press_line(px, py)
          begin_remark!(line)
          return true
        end
        remark_card_at?(px, py)
      end
    end
  end
end
