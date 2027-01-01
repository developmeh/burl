require "./app"
require "./app_author_card"

module Burl
  module UI
    # The changes view (plan 409 slice 4, frames F4a and F4b): reading a
    # note with the footer's `changes` chip lit shows what changed since you
    # looked, in place. Added lines are tinted green, removed lines are red
    # and struck where they were, and a changed line is its old version,
    # struck, over its new one. Each marked row also carries a 3 px bar in
    # its colour left of the gutter.
    #
    # **Read-only.** It is the markdown producer run over a text that is
    # not the note -- the note's lines with the removed and the old ones
    # put back -- so nothing on it may act on the body: every span loses
    # its action (a checkbox would tick a task at the wrong offset), and
    # its source offsets are moved onto the note's own text, or dropped on
    # a line the note no longer has (the reading caret would otherwise
    # select text the note does not have, and Ctrl+F found nothing here).
    # Editing, or src, turns it off (`App#changes_view?`).
    @[Part("window")]
    class App
      # The row's tint runs from 12 px left of the text to the pane's right
      # edge, and its bar is the pane's first three pixels: x 404 and
      # x 400-402 on the frame (Paul, 2026-10-14: F4b drew the bar at
      # 390-392, left of the pane, where the body's scissor clips it away).
      SEEN_ROW_LEAD = 12
      SEEN_BAR_W    =  3

      # One row of the changes view: added (or a changed line's new
      # version), removed (or its old one), or as it was.
      enum SeenRow
        Same
        Added
        Removed
      end

      # Each row's kind for the lines `#seen_view_lines` last laid out, in
      # step with them: built in the same pass, inside
      # `#structured_body_lines`' memo, so the two cannot describe different
      # layouts.
      @seen_view_rows = [] of SeenRow

      # Each row's line, in step with `@seen_view_rows`: the stable id of
      # the note line an added row draws, and nil on every other row. A
      # removed line, or a changed one's old version, has no id here, so it
      # has no author card (Paul, 2026-11-05: *"1 but we may redesign this
      # later"*; `app_author_card.cr`).
      @seen_view_row_ids = [] of String?

      # The note's lines by stable id, as `#seen_view_lines` last laid them
      # out, so the author card reads the text that was drawn.
      @seen_view_blocks = {} of String => Burl::Blocks::Block

      # The changes view's lines: the note's own producer -- `#markdown_lines`,
      # or `#todotxt_lines` for a todo.txt list (Q9, T4b) -- over the note
      # with what changed put back, each row tagged, and every span made
      # inert. Rows are matched by the spans' source offsets, which both
      # producers carry (#476).
      # Called from inside `#structured_body_lines`' memo, whose key names
      # `#changes_view?` and `@seen_generation`, so this runs once per change
      # rather than per frame, and inside that memo's texture pass.
      private def seen_view_lines(&produce : String -> Array(StyledLine)) : Array(StyledLine)
        changes = @seen_changes || [] of Burl::Seen::Change
        blocks = @body_note_id.try { |id| @notes.blocks.of(id) } || [] of Burl::Blocks::Block
        @seen_view_blocks = blocks.to_h { |b| {b.stable_id, b} }
        text, kinds, at, ids, present = seen_view_text(blocks, changes)
        # Only while the stored lines are the buffer: an offset into one is
        # then an offset into the other.
        at.fill(nil) unless blocks.join('\n', &.text) == body_text
        starts = [0]
        text.each_char_with_index { |c, i| starts << i + 1 if c == '\n' }
        lines = [] of StyledLine
        rows = [] of SeenRow
        row_ids = [] of String?
        # SLICE NAVREMARKS: the remarked lines' triangles and cards, by the
        # ids of this text's lines (app_reading_remarks.cr).
        arm_reading_remarks!(text, present)
        produced = produce.call(text)
        disarm_reading_remarks!(produced)
        produced.each do |line|
          offset = nil
          line.spans.each do |span|
            if found = span.src.try(&.find { |o| o >= 0 })
              offset = found
              break
            end
          end
          source = offset.try { |o| (starts.bsearch_index { |s| s > o } || starts.size) - 1 }
          kind = source ? kinds[source] : SeenRow::Same
          spans = line.spans.map do |span|
            if kind.removed? && span.box.nil? && !span.text.empty?
              span.copy_with(action: nil, src: nil, color: Palette.seen_removed, strike: true)
            else
              span.copy_with(action: nil, src: span.src.try { |src| seen_body_src(src, starts, at) })
            end
          end
          lines << StyledLine.new(spans, line.indent)
          rows << kind
          row_ids << source.try { |s| ids[s] }
        end
        @seen_view_rows = rows
        @seen_view_row_ids = row_ids
        lines
      end

      # The note's current lines with what changed put back in its place:
      # each removed line after the line it now follows, and each changed
      # line's old text over its new. Returned with each line's kind, where
      # in the note's own text it starts -- nil for a line the note no
      # longer has -- and, for an added line, its stable id. Last, every
      # line's stable id where the note still has that line, for the
      # reading view's remarks (app_reading_remarks.cr).
      private def seen_view_text(blocks : Array(Burl::Blocks::Block), changes : Array(Burl::Seen::Change)) : {String, Array(SeenRow), Array(Int32?), Array(String?), Array(String?)}
        changed = changes.reject(&.kind.removed?).to_h { |c| {c.stable_id, c} }
        removed_after = changes.select(&.kind.removed?).group_by(&.after)
        out = [] of String
        kinds = [] of SeenRow
        at = [] of Int32?
        ids = [] of String?
        present = [] of String?
        emit = ->(text : String, kind : SeenRow, start : Int32?, id : String?, line : String?) { out << text; kinds << kind; at << start; ids << id; present << line; nil }
        removed_after[nil]?.try &.each { |c| emit.call(c.text, SeenRow::Removed, nil, nil, nil) }
        start = 0
        blocks.each do |block|
          if change = changed[block.stable_id]?
            change.before.try { |was| emit.call(was, SeenRow::Removed, nil, nil, nil) }
            emit.call(block.text, SeenRow::Added, start, block.stable_id, block.stable_id)
          else
            emit.call(block.text, SeenRow::Same, start, nil, block.stable_id)
          end
          start += block.text.size + 1
          removed_after[block.stable_id]?.try &.each { |c| emit.call(c.text, SeenRow::Removed, nil, nil, nil) }
        end
        {out.join('\n'), kinds, at, ids, present}
      end

      # A span's source offsets, which index the view's text, moved onto the
      # note's own: Ctrl+F's bands and the reading caret land on the line
      # drawn. -1, the producers' "not from the text", where the line is
      # one the note no longer has.
      private def seen_body_src(src : Array(Int32), starts : Array(Int32), at : Array(Int32?)) : Array(Int32)
        src.map do |o|
          next o if o < 0
          row = (starts.bsearch_index { |s| s > o } || starts.size) - 1
          (start = at[row]?) ? start + o - starts[row] : -1
        end
      end

      # The tints and bars, under the text: called before
      # `#draw_structured`, on the same grid `#place_structured` uses (row
      # `i` is `i * ROW_HEIGHT` below `body_text_top`, less the scroll).
      #
      # Only while the view is on, and only when the rows were built for as
      # many lines as are drawn -- a guard rather than a promise, since a
      # stale tag on a row is a tint on the wrong line.
      private def draw_seen_view_rows(lines : Array(StyledLine)) : Nil
        return unless changes_view? && @seen_view_rows.size == lines.size
        offset = @body_scroll.offset
        x0 = body_text_x - SEEN_ROW_LEAD
        x1 = @body_pane_x + @body_pane_width
        bar_x = @body_pane_x
        @seen_view_rows.each_with_index do |kind, i|
          next if kind.same? || i < offset || i >= offset + body_visible_rows
          y = (i - offset) * ROW_HEIGHT + body_text_top - 2
          band, ink = kind.added? ? {Palette.seen_added_band, Palette.seen_added} : {Palette.seen_removed_band, Palette.seen_removed}
          Raylib.draw_rectangle(x0, y, x1 - x0, ROW_HEIGHT, band)
          Raylib.draw_rectangle(bar_x, y, SEEN_BAR_W, ROW_HEIGHT, ink)
          record_region("body.seen_change", bar_x, y, x1 - bar_x, ROW_HEIGHT)
          # The row, bar and tint, for the author card's hit-test
          # (`app_author_card.cr`): the bar is part of the change, so a
          # pointer on it shows the card (burl-coordinator's ruling).
          @seen_view_row_ids[i]?.try { |id| note_seen_row_drawn(id, bar_x, y, x1 - bar_x, ROW_HEIGHT) }
        end
      end
    end
  end
end
