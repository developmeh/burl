require "./app"
require "./app_structured_view"

module Burl
  module UI
    class App
      # #476: a caret and a selection in the *reading* view.
      #
      # The reading view draws a markdown body that is not its source, so
      # a pixel there says nothing about the buffer by itself -- which is
      # the whole of the bug: a click used to be resolved against the
      # *source* layout (`#position_body_cursor`) while the rendered one
      # was on screen, and the caret landed on whatever text happened to
      # sit at that pixel in the other wrap.
      #
      # What connects the two is `StyledSpan#src`, one source offset per
      # drawn character. This file is the geometry over it and nothing
      # else: pixel -> offset for a click, offset -> pixel for drawing a
      # caret, offsets -> rectangles for a selection. Everything here asks
      # the laid-out lines `#structured_body_lines` returns, the same
      # object the pane is drawn from, so what is hit-tested is what was
      # drawn by identity (see that method).

      # One place a caret can stand in the reading view: before the drawn
      # character at `x` (`w` wide), on laid-out row `row`, which came from
      # source offset `offset`. A stop with `w` 0 is the end of a run --
      # after its last character -- and is where a caret sits at the end
      # of a line.
      #
      # `x` is relative to the pane's text origin, not the screen, and
      # `row` indexes the laid-out lines rather than the rows on screen,
      # so the stops do not move when the pane scrolls and can be kept for
      # as long as the lines are.
      record ReadStop, row : Int32, x : Int32, w : Int32, offset : Int32

      # The stops of the lines they were computed from, reused while the
      # pane keeps drawing that same array (`#structured_body_lines` hands
      # the identical object back until its memo misses).
      @read_stops_lines : Array(StyledLine)? = nil
      @read_stops = [] of Array(ReadStop)

      private def read_stops(lines : Array(StyledLine)) : Array(Array(ReadStop))
        unless @read_stops_lines.same?(lines)
          @read_stops = lines.map_with_index { |line, i| row_read_stops(line, i) }
          @read_stops_lines = lines
        end
        @read_stops
      end

      # Every stop on one laid-out row, left to right.
      #
      # Measured as prefix widths, never as a sum of character widths, for
      # the reason `#table_caret_span` gives: `#measure_text` adds spacing
      # between characters, so the two disagree, and the caret would sit
      # between the wrong glyphs.
      private def row_read_stops(line : StyledLine, row : Int32) : Array(ReadStop)
        stops = [] of ReadStop
        x = line.indent
        line.spans.each do |span|
          if pinned = span.x
            x = line.indent + pinned
          end
          width = span_width(span)
          src = span.src
          if src && span.box.nil? && !span.text.empty?
            text = span.text
            left = 0
            text.size.times do |k|
              right = measure_text(text[0, k + 1], span.size, span.face)
              offset = src[k]? || -1
              stops << ReadStop.new(row, x + left, right - left, offset) if offset >= 0
              left = right
            end
            if last = src.reverse_each.find { |o| o >= 0 }
              stops << ReadStop.new(row, x + width, 0, last + 1)
            end
          end
          x += width
        end
        stops
      end

      # The source offset a click at (`px`, `py`) puts the caret at, or nil
      # when the view has no text drawn from the body at all.
      #
      # Nearest boundary on the row under the pointer. A row with nothing
      # to stand on -- a blank line between blocks, a thumbnail's reserved
      # rows, a rule -- defers to the nearest row above it that has
      # something, and takes its end: a click in the gap under a paragraph
      # means "after this". Only when nothing is above does it look below
      # and take the start.
      private def read_offset_at(lines : Array(StyledLine), px : Int32, py : Int32) : Int32?
        stops = read_stops(lines)
        return nil if stops.empty?
        row = @body_scroll.offset + (py - body_text_top) // ROW_HEIGHT
        row = row.clamp(0, stops.size - 1)
        x = px - body_text_x
        if found = nearest_stop(stops[row], x)
          return found.offset
        end
        (row - 1).downto(0) do |r|
          return stops[r].max_by(&.x).offset unless stops[r].empty?
        end
        (row + 1...stops.size).each do |r|
          return stops[r].min_by(&.x).offset unless stops[r].empty?
        end
        nil
      end

      # The stop on `row_stops` closest to `x`: a character's left edge,
      # or a run's right edge. Equal distances go to the earlier stop,
      # which puts a click exactly between two runs before the second.
      private def nearest_stop(row_stops : Array(ReadStop), x : Int32) : ReadStop?
        row_stops.min_by? { |stop| (stop.x - x).abs }
      end

      # Where a caret at source `offset` is drawn: the stop for exactly
      # that offset if one exists, and otherwise the first stop after it.
      # The otherwise is not rare -- a caret between `**` and `bold` is at
      # an offset nothing is drawn from -- and "before the next thing you
      # can see" is the only place it can honestly be shown.
      private def read_caret_stop(lines : Array(StyledLine), offset : Int32) : ReadStop?
        best = nil.as(ReadStop?)
        read_stops(lines).each do |row_stops|
          row_stops.each do |stop|
            return stop if stop.offset == offset
            if stop.offset > offset && (best.nil? || stop.offset < best.offset)
              best = stop
            end
          end
        end
        best || read_stops(lines).reverse_each.compact_map(&.max_by?(&.offset)).first?
      end

      # The drawn rectangles a selection of source offsets `from...to`
      # covers, one per laid-out row that has any of it, as
      # {row, x, w} in the same coordinates as `ReadStop`.
      private def read_selection_rows(lines : Array(StyledLine), from : Int32,
                                      to : Int32) : Array({Int32, Int32, Int32})
        rects = [] of {Int32, Int32, Int32}
        return rects if to <= from
        read_stops(lines).each_with_index do |row_stops, row|
          inside = row_stops.select { |s| s.w > 0 && s.offset >= from && s.offset < to }
          next if inside.empty?
          left = inside.min_of(&.x)
          right = inside.max_of { |s| s.x + s.w }
          rects << {row, left, right - left}
        end
        rects
      end

      # --- the caret itself ---------------------------------------------

      # Where the reading caret is, as a source offset, and where the
      # selection started; equal (or the anchor nil) when nothing is
      # selected. Offsets into the body text rather than drawn positions,
      # which is what lets the caret survive a relayout -- a window made
      # wider, a font made larger -- and hand itself to the editor as-is.
      @read_caret : Int32? = nil
      @read_anchor : Int32? = nil
      # The note the two above belong to. A caret is per note and does not
      # follow the selection to the next one; comparing rather than
      # clearing at every site that changes `@body_note_id` is what keeps
      # that true of sites nobody has written yet.
      @read_caret_note : Int64? = nil
      # Set by the press that placed the caret and held until the button
      # comes up: the frames in between extend the selection to the
      # pointer, which is all a drag is.
      @read_dragging = false

      # The laid-out lines a reading caret can live in, or nil when there
      # is none: a format with no source map, or not the reading view at
      # all. Markdown, rich text and a todo.txt list or matrix carry
      # `StyledSpan#src`; the calendar keeps its own gestures (Paul, #476).
      # `#structured_body_lines` is already nil in the editing view, and a
      # shown reference (ADR-0041 §2) is somebody else's text.
      private def read_caret_lines : Array(StyledLine)?
        return nil unless @shown.nil?
        case @body_format
        when "markdown", "richtext"
        when "todotxt"
          return nil if calendar_view?
        else
          return nil
        end
        structured_body_lines
      end

      # The caret and anchor, or nil for both when they belong to a note
      # other than the one shown.
      private def read_caret : Int32?
        @read_caret_note == @body_note_id ? @read_caret : nil
      end

      private def read_selection : {Int32, Int32}?
        caret = read_caret
        anchor = @read_anchor
        return nil unless caret && anchor && anchor != caret
        {anchor, caret}.minmax.as({Int32, Int32})
      end

      # Moves the reading caret to `offset`, keeping the anchor when
      # `extending` -- the one primitive a click, a drag and (later) a
      # Shift+arrow all go through, as `TextEditor#move_to` is for the
      # editor.
      private def read_move_to(offset : Int32, extending : Bool) : Nil
        anchor = extending ? (read_selection_anchor || read_caret || offset) : offset
        @read_caret = offset
        @read_anchor = anchor
        @read_caret_note = @body_note_id
        # One caret at a time (plan 285 D1): a live caret takes the dimmed
        # one's place, and a later blur must not bring the old one back.
        # A click is one of these (Paul, REVIEW 1539: "a live reading caret
        # goes where you clicked, and the dimmed caret is cleared").
        read_forget_kept!
      end

      private def read_selection_anchor : Int32?
        read_caret ? @read_anchor : nil
      end

      # --- surviving a reload (CARETBOUNCE, C1) ---------------------------
      #
      # The caret and anchor are byte offsets into the body, and a reload
      # rebuilds the body. An outside write above the caret -- lines added
      # or removed, or one line made longer -- left the same offset pointing
      # into different text, so the caret moved to another line (measured
      # in note 1523: one longer line above moved it from line 30 to 23, in
      # markdown, rich text and a table alike). So `#reload_body_from_tree!`
      # takes the caret's (line stable id, column) before it rebuilds and
      # turns it back into an offset after, the way C2 keeps the editor's.
      record ReadLineAnchor, note : Int64?, caret : {String, Int32}, anchor : {String, Int32}

      # The reading caret by line, or nil when there is none, or its line
      # has no id to find again.
      private def read_line_anchor : ReadLineAnchor?
        caret = read_caret || return nil
        at = read_line_of(caret) || return nil
        ReadLineAnchor.new(@body_note_id, at, read_line_of(read_selection_anchor || caret) || at)
      end

      private def read_line_of(offset : Int32) : {String, Int32}?
        pos = body_pos_of(offset)
        id = @body_editor.line_id(pos.row) || return nil
        {id, pos.col}
      end

      # Puts the reading caret back on its line in the rebuilt body. A line
      # that is gone leaves the offset as it was, the old behaviour.
      private def restore_read_line_anchor!(saved : ReadLineAnchor?) : Nil
        return unless saved && saved.note == @body_note_id && @read_caret_note == @body_note_id
        caret = read_offset_of(saved.caret) || return
        @read_caret = caret
        @read_anchor = read_offset_of(saved.anchor) || caret
      end

      # After a reload (plan 285 D1, Paul's Q4 on REVIEW 1539). Another
      # note's body clears the kept position, so coming back shows none
      # (Q3). A line that is gone clears it too (Q4), unlike the live
      # caret, which keeps its offset: a dimmed caret on a line nobody
      # wrote is a place the note no longer has. A position kept by line
      # needs nothing else here; `#read_kept` finds the line afresh.
      #
      # The first line is the Q3 rule as such. The second would also clear a
      # position kept by line on a note switch, since a stable id is unique
      # across the file and the other note has no such line; so removing
      # only the first changes nothing a spec can see (measured: that mutant
      # survives, and removing both turns Q3's example red). It stays for a
      # position kept as an offset, for a line with no id: `#read_kept`'s
      # note compare hides that one while another note is shown, and would
      # show it again on the way back.
      private def restore_read_kept!(prior_note : Int64?) : Nil
        return read_forget_kept! unless prior_note == @body_note_id
        if (at = @read_kept_line) && read_offset_of(at).nil?
          read_forget_kept!
        end
      end

      private def read_offset_of(at : {String, Int32}) : Int32?
        row = annotation_buffer_row(at[0]) || return nil
        col = at[1].clamp(0, @body_editor.line(row).size)
        body_offset_of(RaylibWidgets::TextEditor::Pos.new(row, col))
      end

      # A press at (`px`, `py`) in the reading view: the caret goes under
      # it, and the drag starts. Says whether it placed one, which is
      # false only when the view has no body text to stand in.
      private def read_press!(px : Int32, py : Int32, extending : Bool = false) : Bool
        lines = read_caret_lines
        return false unless lines
        return read_select_matrix_line!(px, py) if matrix_view?
        offset = read_offset_at(lines, px, py)
        return false unless offset
        read_move_to(offset, extending)
        @read_dragging = true
        @read_focus = true
        true
      end

      # The matrix's click (Paul, #476): a single click on a task's text
      # selects that task's whole source line, ready for Ctrl+C, and a
      # double-click edits it with the line selected. There is no caret to
      # drag -- a drag in the matrix moves the task, and
      # `#handle_matrix_mouse` only hands a click here when it did not.
      private def read_select_matrix_line!(px : Int32, py : Int32) : Bool
        lines = read_caret_lines
        return false unless lines
        # By the source the clicked row was drawn from, not by
        # `#matrix_task_at`: that names a task only on its first row, and
        # a task's text is mostly on the rows after it. Only the stops on
        # the clicked side of the grid count, or a click beside a short
        # task would select its neighbour across the divider.
        split = matrix_layout(structured_source).split_x
        left_side = px - @body_pane_x < split
        row = @body_scroll.offset + (py - body_text_top) // ROW_HEIGHT
        row_stops = read_stops(lines)[row]?
        return false unless row_stops
        mine = row_stops.select { |s| (body_text_x + s.x - @body_pane_x < split) == left_side }
        stop = nearest_stop(mine, px - body_text_x)
        return false unless stop
        range = todo_source_ranges(body_text).find { |(a, b)| stop.offset >= a && stop.offset <= b }
        return false unless range
        read_move_to(range[0], extending: false)
        read_move_to(range[1], extending: true)
        @read_focus = true
        true
      end

      # One frame of the mouse after a press: extend to the pointer while
      # the button is held, and end the drag when it comes up.
      private def read_drag!(px : Int32, py : Int32, held : Bool) : Nil
        return unless @read_dragging
        unless held
          @read_dragging = false
          return
        end
        lines = read_caret_lines
        return unless lines
        if offset = read_offset_at(lines, px, py)
          read_move_to(offset, extending: true)
        end
      end

      # The token `App#double_click?` pairs two presses on: the start of
      # the word under the caret. A word and not an offset, for the
      # reason the editor's own token is a word -- two presses a pixel
      # apart can resolve a character apart, and that is still one
      # double-click.
      private def read_double_click_token(offset : Int32) : String
        text = body_text
        start = offset.clamp(0, text.size)
        while start > 0 && !text[start - 1].whitespace?
          start -= 1
        end
        "read:#{@body_note_id}:#{start}"
      end

      # The editor's caret and selection, from the reading view's -- the
      # half of entering edit that is not the mode change (`App#update`'s
      # callers own that, where every other `@mode` write is).
      #
      # `#atomic_pos` for the same reason `#position_body_cursor` snaps:
      # the editor's caret never stands inside a bound link's token.
      private def read_hand_to_editor! : Nil
        caret = read_caret
        return unless caret
        anchor = read_selection_anchor || caret
        @body_editor.move_to(atomic_pos(body_pos_of(anchor), nil), extending: false)
        @body_editor.move_to(atomic_pos(body_pos_of(caret), nil), extending: true) if anchor != caret
      end

      # `#body_offset_of`'s inverse, over the same buffer.
      private def body_pos_of(offset : Int32) : RaylibWidgets::TextEditor::Pos
        row = 0
        left = offset
        while row < @body_editor.line_count - 1 && left > @body_editor.line(row).size
          left -= @body_editor.line(row).size + 1
          row += 1
        end
        RaylibWidgets::TextEditor::Pos.new(row, left.clamp(0, @body_editor.line(row).size))
      end

      # The source a reading selection covers, or nil with nothing
      # selected -- `nil` and not `""`, so Ctrl+C with no selection leaves
      # the clipboard alone (`TextEditor#copy` gives the reason).
      private def read_selection_source : String?
        range = read_selection
        return nil unless range
        from, to = read_widen(range[0], range[1])
        text = body_text
        text[from.clamp(0, text.size)...to.clamp(0, text.size)].presence
      end

      # The source line the reading caret stands on, as `{stable id,
      # drawn text}`, or nil with no caret, no id, or nothing drawn from
      # that line (plan 188 slice 4's "the line under the reading caret").
      #
      # The drawn text is read back off the laid-out lines through
      # `StyledSpan#src`, the same map the caret itself stands on, so it
      # is what the person sees: `**bold**` is `bold`, a hidden link id is
      # absent. Characters arrive in drawn order; where two neighbours
      # came from source with whitespace between them -- a wrap, which
      # draws no space -- one space is put back, and where only markup
      # lay between them nothing is.
      private def read_caret_line : {String, String}?
        return nil unless lines = read_caret_lines
        return nil unless caret = read_caret
        row = body_pos_of(caret).row
        return nil unless id = @body_editor.line_id(row)
        from = body_offset_of(RaylibWidgets::TextEditor::Pos.new(row, 0))
        to = from + @body_editor.line(row).size
        source = body_text
        drawn = String::Builder.new
        last = nil.as(Int32?)
        lines.each &.spans.each do |span|
          next unless (src = span.src) && span.box.nil?
          span.text.each_char_with_index do |char, k|
            offset = src[k]? || -1
            next unless offset >= from && offset < to
            if last && offset > last + 1 && source[last + 1...offset].matches?(/\s/)
              drawn << ' '
            end
            drawn << char
            last = offset
          end
        end
        text = drawn.to_s.strip
        text.empty? ? nil : {id, text}
      end

      # A selection's source range, grown outward over the characters
      # nothing on screen was drawn from -- markup (`*`, `**`, a
      # backtick, `[`), a hidden link id -- up to the next whitespace or
      # drawn character.
      #
      # Without it a selection made on screen cannot select the markup
      # around what it covers, because no drawn glyph stands for that
      # markup: dragging exactly across *italic* aside starts on the `i`,
      # and the copy would be `italic* aside`, its opening marker gone.
      # Stopping at whitespace keeps it from reaching a neighbouring
      # word's markup.
      private def read_widen(from : Int32, to : Int32) : {Int32, Int32}
        lines = read_caret_lines
        return {from, to} unless lines
        drawn = Set(Int32).new
        read_stops(lines).each &.each { |stop| drawn << stop.offset if stop.w > 0 }
        text = body_text
        while from > 0 && !drawn.includes?(from - 1) && !text[from - 1].whitespace?
          from -= 1
        end
        while to < text.size && !drawn.includes?(to) && !text[to].whitespace?
          to += 1
        end
        # Paul's answer to how far (#476): whole tokens. A selection that
        # starts or ends *inside* a markup token -- `old claim` out of
        # `**bold** claim` -- takes the whole token, `**bold** claim`, so
        # what is pasted is valid markdown. Repeated until nothing moves,
        # because taking one token can put an end inside an outer one.
        if @body_format == "markdown"
          loop do
            moved = false
            @md_markup.each do |(a, b)|
              next unless (from > a && from < b) || (to > a && to < b)
              next if from <= a && to >= b
              if a < from
                from = a
                moved = true
              end
              if b > to
                to = b
                moved = true
              end
            end
            break unless moved
          end
        end
        {from, to}
      end

      # Up to 24 characters of body source from `offset`, with newlines
      # shown as `\n` -- the manifest's way of saying where a caret is
      # (see `read_caret_after` there).
      private def source_after(offset : Int32) : String
        text = body_text
        text[offset.clamp(0, text.size), 24].gsub('\n', "\\n")
      end

      # --- drawing ------------------------------------------------------

      # What the reading caret looks like; the selection is the editor's
      # own `HIGHLIGHT`, the same blue in both views (#476).
      # Paul chose a thin grey bar that does not blink: it must not look
      # like the editor's caret, because typing here does not type.
      private def read_caret_color : Raylib::Color
        Chrome.hint
      end

      READ_CARET_WIDTH = 1

      # The tree's selected row while the body has the keys (#476, F5).
      private def tree_dimmed_highlight_color : Raylib::Color
        Chrome.selection_dim
      end

      # The selection under the text and the caret over it, for the lines
      # `#draw_structured` is about to draw. Split in two because the
      # band has to be painted first and the caret last.
      private def draw_read_selection(lines : Array(StyledLine)) : Nil
        return unless range = read_selection
        return unless read_caret_lines.same?(lines)
        read_selection_rows(lines, range[0], range[1]).each do |(row, x, w)|
          next unless y = read_row_y(row)
          Raylib.draw_rectangle(body_text_x + x, y, w, ROW_HEIGHT, HIGHLIGHT)
          @drawn_body_selection << DrawnBand.new(x: body_text_x + x, y: y, w: w, h: ROW_HEIGHT)
        end
      end

      private def draw_read_caret(lines : Array(StyledLine)) : Nil
        caret = read_caret
        return unless caret && read_caret_lines.same?(lines)
        # The matrix selects lines and has no caret (#476).
        return if matrix_view?
        return unless stop = read_caret_stop(lines, caret)
        return unless y = read_row_y(stop.row)
        Raylib.draw_rectangle(body_text_x + stop.x, y, READ_CARET_WIDTH, ROW_HEIGHT, read_caret_color)
        @drawn_read_caret = {body_text_x + stop.x, y}
      end

      # The position the last Escape out of the editor kept, drawn as the
      # same caret in a lighter grey (plan 285 D1; Paul, REVIEW 1539 Q1:
      # "The same 1 px caret in a lighter grey"). Never beside a live caret
      # (`#read_kept_stop`), so exactly one caret is ever drawn.
      #
      # The frames used (196,196,196); this is `Chrome.selection_dim`,
      # (200,200,200) under `Theme::BURL`, so the colour follows a scheme
      # switch like every other chrome grey. It is also what the tree's
      # dimmed row uses, which is the same idea: a place that is not live.
      private def read_kept_color : Raylib::Color
        Chrome.selection_dim
      end

      # Where the dimmed caret stands in `lines`, or nil when none is to be
      # drawn: nothing kept for this note, not the reading view (the editor
      # draws its own caret, and a shown reference or the calendar has no
      # `#read_caret_lines`), or the matrix, which has no caret (#476).
      #
      # No live caret can be standing beside it: `#read_move_to` is the one
      # way a live caret is placed, and it forgets the kept position.
      private def read_kept_stop(lines : Array(StyledLine)) : ReadStop?
        kept = read_kept
        return nil unless kept && read_caret_lines.same?(lines)
        return nil if matrix_view?
        read_caret_stop(lines, kept)
      end

      private def draw_read_kept(lines : Array(StyledLine)) : Nil
        return unless stop = read_kept_stop(lines)
        return unless y = read_row_y(stop.row)
        Raylib.draw_rectangle(body_text_x + stop.x, y, READ_CARET_WIDTH, ROW_HEIGHT, read_kept_color)
        @drawn_read_kept = {body_text_x + stop.x, y}
      end

      # Where the caret was drawn this frame, for the manifest; nil when it
      # was not (none placed, or scrolled out of view).
      @drawn_read_caret : {Int32, Int32}? = nil
      # ...and the dimmed one, the same way.
      @drawn_read_kept : {Int32, Int32}? = nil

      # The screen y of laid-out row `row`, or nil when it is scrolled out
      # of the pane -- `#place_structured`'s arithmetic, for one row.
      private def read_row_y(row : Int32) : Int32?
        offset = @body_scroll.offset
        return nil if row < offset || row >= offset + body_visible_rows
        (row - offset) * ROW_HEIGHT + body_text_top
      end

      # --- moving it from the keyboard ----------------------------------
      #
      # Every motion runs over the *drawn* layout, never the source lines:
      # what Up means in a view is the row above as it is shown, and a
      # source line is not a row here. So the stops, flattened into
      # reading order with duplicate positions dropped (the end of one run
      # and the start of the next are often the same pixel), are the whole
      # of the model.

      # The column a run of Up/Down presses is trying to keep, as the
      # editor's `desired_col` does; any other motion forgets it.
      @read_desired_x : Int32? = nil

      private def read_order(lines : Array(StyledLine)) : Array(ReadStop)
        order = [] of ReadStop
        read_stops(lines).each do |row_stops|
          row_stops.each do |stop|
            last = order.last?
            if last && last.row == stop.row && last.x == stop.x
              # Keep the later run's stop: a caret there types into the
              # text that follows, which is the side the eye reads on.
              order[-1] = stop
            else
              order << stop
            end
          end
        end
        order
      end

      # Where the caret is in `order`: the stop for its exact offset, or
      # the first one after it (`#read_caret_stop`'s rule).
      private def read_order_index(order : Array(ReadStop), caret : Int32) : Int32
        order.index { |s| s.offset == caret } || order.index { |s| s.offset > caret } || order.size - 1
      end

      # One step of a motion from the current caret, extending the
      # selection when `extending`. `motion` is one of :left, :right,
      # :word_left, :word_right, :up, :down, :home, :end.
      private def read_motion!(motion : Symbol, extending : Bool) : Nil
        lines = read_caret_lines
        caret = read_caret
        return unless lines && caret
        order = read_order(lines)
        return if order.empty?
        i = read_order_index(order, caret)
        stop = order[i]
        # A plain Left or Right with a selection collapses it to that
        # side, as every editor does, rather than moving from the caret.
        if !extending && (range = read_selection) && (motion == :left || motion == :right)
          @read_desired_x = nil
          read_move_to(motion == :left ? range[0] : range[1], extending: false)
          return
        end
        target = case motion
                 when :left       then order[{i - 1, 0}.max]
                 when :right      then order[{i + 1, order.size - 1}.min]
                 when :word_left  then read_word_stop(order, i, -1)
                 when :word_right then read_word_stop(order, i, 1)
                 when :home       then order.find! { |s| s.row == stop.row }
                 when :end        then order.reverse_each.find! { |s| s.row == stop.row }
                 when :up, :down  then read_vertical_stop(order, stop, motion == :up ? -1 : 1)
                 else                  stop
                 end
        @read_desired_x = nil unless motion == :up || motion == :down
        read_move_to(target.offset, extending)
      end

      # The next word start in direction `dir` from `order[i]`, or the
      # row's end when the row has no further word: a stop is a word
      # start when the drawn character before it is whitespace, or it
      # begins its row.
      private def read_word_stop(order : Array(ReadStop), i : Int32, dir : Int32) : ReadStop
        j = i + dir
        while 0 <= j < order.size
          return order[j] if read_word_start?(order, j)
          j += dir
        end
        order[dir < 0 ? 0 : order.size - 1]
      end

      private def read_word_start?(order : Array(ReadStop), j : Int32) : Bool
        stop = order[j]
        return false if stop.w.zero? && j + 1 < order.size && order[j + 1].row == stop.row
        prev = j > 0 ? order[j - 1] : nil
        return true if prev.nil? || prev.row != stop.row
        text = body_text
        prev_char = text[prev.offset]?
        this_char = text[stop.offset]?
        !!(prev_char && prev_char.whitespace? && this_char && !this_char.whitespace?)
      end

      # The stop on the nearest row above or below `stop` that has any,
      # closest to the column being kept.
      private def read_vertical_stop(order : Array(ReadStop), stop : ReadStop, dir : Int32) : ReadStop
        x = @read_desired_x ||= stop.x
        rows = order.map(&.row).uniq!
        k = rows.index(stop.row) || 0
        target_row = rows[(k + dir).clamp(0, rows.size - 1)]
        order.select { |s| s.row == target_row }.min_by { |s| (s.x - x).abs }
      end

      # --- who has the keyboard -----------------------------------------
      #
      # Paul's answer (#476): the text takes the keys. A click in the
      # reading view gives the body the keyboard until Escape or a click
      # on the tree -- arrows move the caret, Shift extends, Ctrl steps by
      # word, Enter edits, Delete does nothing -- and the tree's highlight
      # dims while it lasts so it is visible which pane that is.
      @read_focus = false

      # The body has the keys: it was given them, and there is still a
      # caret to have them for. Asked rather than stored, so a note switch
      # or a view change that takes the caret away takes the keys with it.
      private def read_focus? : Bool
        @read_focus && !read_caret.nil? && !read_caret_lines.nil?
      end

      # The caret to `offset` with the keys given to the body, as a click
      # there would: Ctrl+G's `:n` (plan 410, F11).
      private def read_focus_at!(offset : Int32) : Nil
        read_move_to(offset, extending: false)
        @read_focus = true
      end

      # The tree takes the keys back, and the caret and selection go with
      # them: exactly one pane ever shows a caret.
      private def read_blur! : Nil
        @read_focus = false
        @read_dragging = false
        @read_caret = nil
        @read_anchor = nil
        @read_desired_x = nil
      end

      # Coming back from the editor with Escape: the tree takes the keys,
      # in one press as it always has (Paul, #476), and the position the
      # editor was at is kept for the next time the editor is entered from
      # here. It is drawn, dimmed (`#draw_read_kept`), which revises #476's
      # "kept -- not drawn" (Paul, plan 285 D1, REVIEW 1539).
      #
      # Kept by its line's stable id and a column, not as an offset: the
      # reading view rewrites the buffer in place without a reload (a table
      # cell's commit, "+ row", a question's field, a board or table drag,
      # a todo.txt tick), and an offset kept across one of those lands
      # wherever the text slid to (burl-support2's F1, measured: a longer
      # cell above moved it to another line). An offset is kept only for a
      # line with no id to find again.
      @read_kept_line : {String, Int32}? = nil
      @read_kept : Int32? = nil
      @read_kept_note : Int64? = nil

      private def read_take_from_editor! : Nil
        read_blur!
        read_keep_at!(body_offset_of(@body_editor.cursor))
      end

      # The kept position as an offset into the body as it is now, or nil
      # when it belongs to another note or its line is gone.
      private def read_kept : Int32?
        return nil unless @read_kept_note == @body_note_id
        if at = @read_kept_line
          read_offset_of(at)
        else
          @read_kept
        end
      end

      # Keeps `offset` in the shown note, as an Escape would have; also N3's
      # Apply putting the dimmed caret back after `#reset_to!`.
      private def read_keep_at!(offset : Int32) : Nil
        @read_kept_line = read_line_of(offset)
        @read_kept = @read_kept_line ? nil : offset
        @read_kept_note = @body_note_id
      end

      private def read_forget_kept! : Nil
        @read_kept_line = nil
        @read_kept = nil
        @read_kept_note = nil
      end

      # This frame's keys, when the body has them. Says whether it did,
      # which is what keeps the tree's arrows and its Enter / Delete off
      # the same presses (`#update_tree`). Ctrl chords are not taken:
      # Ctrl+C, Ctrl+F and the rest mean what they meant.
      private def update_read_keys : Bool
        return false unless read_focus?
        # Escape blurs and Enter edits (`Keys::DefaultRows.read_commit`).
        committed = dispatch_keys(Keys::Chain::ReadCommit) do |row|
          fire!(row)
          true
        end
        return true if committed
        # The matrix selects whole lines and has no caret to move; its
        # arrows stay unbound here rather than walking a grid laid out in
        # two columns.
        return true if matrix_view?
        dispatch_keys(Keys::Chain::ReadMotion) do |row|
          fire!(row)
          true
        end
        true
      end

      # The reading caret's verbs, merged into `@actions` by
      # `App#initialize` beside `build_actions` so a scenario can drive
      # every motion without a keypress, and so the keys above name
      # nothing a script cannot.
      private def read_actions : Hash(String, Proc(Nil))
        verb_table({
          "read-left"              => -> { read_motion!(:left, false); nil },
          "read-right"             => -> { read_motion!(:right, false); nil },
          "read-word-left"         => -> { read_motion!(:word_left, false); nil },
          "read-word-right"        => -> { read_motion!(:word_right, false); nil },
          "read-up"                => -> { read_motion!(:up, false); nil },
          "read-down"              => -> { read_motion!(:down, false); nil },
          "read-home"              => -> { read_motion!(:home, false); nil },
          "read-end"               => -> { read_motion!(:end, false); nil },
          "read-extend-left"       => -> { read_motion!(:left, true); nil },
          "read-extend-right"      => -> { read_motion!(:right, true); nil },
          "read-extend-word-left"  => -> { read_motion!(:word_left, true); nil },
          "read-extend-word-right" => -> { read_motion!(:word_right, true); nil },
          "read-extend-up"         => -> { read_motion!(:up, true); nil },
          "read-extend-down"       => -> { read_motion!(:down, true); nil },
          "read-extend-home"       => -> { read_motion!(:home, true); nil },
          "read-extend-end"        => -> { read_motion!(:end, true); nil },
          "read-edit"              => -> { enter_edit_from_read!; nil },
          "read-blur"              => -> { read_blur!; nil },
        } of String => Proc(Nil))
      end

      # --- entering the editor from elsewhere ---------------------------

      # Ctrl+E's half (#476, Paul's Q-L): the editor opens at the reading
      # caret -- with its selection -- when there is one, and otherwise
      # at the position the last Escape out of the editor kept for this
      # note. Enter in the tree stays create-sibling; this is the only
      # thing the kept position is for.
      private def read_resume_in_editor! : Nil
        if read_caret
          read_hand_to_editor!
          read_blur!
        elsif kept = read_kept
          @body_editor.move_to(atomic_pos(body_pos_of(kept), nil), extending: false)
        end
        read_forget_kept!
      end

      # The calendar's click (Paul, #476 Q-K): it enters the editor as it
      # always has, and the caret now lands on the character that was
      # clicked -- through the same source map, which the calendar's
      # tasks carry like the list's -- instead of wherever that pixel
      # falls in the source's own wrap. The source offset, or nil when
      # the click is not over a calendar at all.
      private def calendar_offset_at(px : Int32, py : Int32) : Int32?
        return nil unless @body_format == "todotxt" && calendar_view? && @shown.nil?
        lines = structured_body_lines
        return nil unless lines
        read_offset_at(lines, px, py)
      end

      # Where the press that entered the editor from the calendar landed,
      # while its hold is still latched (#476). nil otherwise.
      @calendar_hold_from : {Int32, Int32}? = nil

      private def hold_calendar_press(at : {Int32, Int32}?) : Nil
        @calendar_hold_from = at
      end

      # Whether a calendar press's hold becomes a drag this frame: true
      # once the pointer has moved past `DRAG_THRESHOLD_PX`, so a real drag
      # still selects, as it always did, against the source layout now on
      # screen -- while a hold that does not move selects nothing. Ends
      # with the gesture. The caller owns the latch it releases.
      private def calendar_hold_released?(mx : Int32, my : Int32, clicking : Bool, held : Bool) : Bool
        from = @calendar_hold_from
        return false unless from
        if clicking || !held
          @calendar_hold_from = nil
          return false
        end
        return false unless (mx - from[0]).abs > DRAG_THRESHOLD_PX || (my - from[1]).abs > DRAG_THRESHOLD_PX
        @calendar_hold_from = nil
        true
      end

      # The editor side of entering edit from the reading view: the caret
      # and selection handed over, and the reading view's drag and keys
      # ended. `App#enter_edit_from_read!` owns the mode change.
      private def read_leave_for_editor! : Nil
        @read_dragging = false
        read_hand_to_editor!
        @read_focus = false
      end

      # A frame's record of where the caret was drawn, cleared with the
      # pane's other per-frame records before it draws.
      private def forget_read_caret_frame! : Nil
        @drawn_read_caret = nil
        @drawn_read_kept = nil
      end
    end
  end
end
