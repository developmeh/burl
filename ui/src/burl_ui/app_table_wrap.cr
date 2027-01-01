require "./app"

module Burl
  module UI
    # The two helpers a focused table cell's source rows need: where the
    # text wraps (`#wrap_source_rows`) and where the caret stands on a row
    # (`#table_caret_span`). Moved out of `app_markdown.cr` unchanged so
    # that file stays under the 500-line gate; the other callers of
    # `#wrap_source_rows` (remark editor, guidance, question field) reach
    # it through the same `App`.
    @[Part("window")]
    class App
      # Greedy word wrap over a *plain string*, reported as character
      # ranges rather than as spans (#213).
      #
      # `#wrap_rows` is the wrapper everything else in this file uses
      # and it cannot answer this question: it takes styled runs,
      # coalesces them, and gives a separating space to the following
      # run, so the string it hands back is not sliceable back into the
      # string it was given. A caret is a character offset, so the
      # focused cell needs the offsets kept.
      #
      # Same rules otherwise, deliberately: break on whitespace and
      # measure every candidate with `#measure_text` at the size it will
      # be drawn at.
      #
      # **An over-wide word breaks by `LinkBreak`** (Open line 331; Paul
      # ruled "Yes, wrap (P1)", note 258, 2026-09-26): after
      # `/ ? # = - .`, and by character only inside a segment wider than
      # the column, starting on a row of its own. That is note 200's
      # option B, the rule `#wrap_rows` applies to an over-wide *link*,
      # so a focused cell holding an address wraps where the same cell
      # wraps unfocused, instead of running its source past the column's
      # divider and under the next column (frame T1). Before this, the
      # word overflowed here while its cell was edited and wrapped once
      # focus left it.
      #
      # **Any** over-wide word, not only a link, and that is the one
      # place this still differs from `#wrap_rows`: the focused cell is
      # source text with no link spans to tell a URL from a word, and a
      # cell being edited is the one place the whole of what you type
      # has to stay on screen. The column stays frozen for the edit
      # (`@table_cell_widths`), so the row grows downward and nothing
      # slides out from under the caret.
      #
      # A break with no space in it is ONE character index, both the end
      # of one row and the start of the next, and `#table_caret_span`
      # takes the first row that holds it: the caret at the break draws
      # at the end of the upper row (note 258's frame C1).
      #
      # Always at least one range, so an empty cell still has a row to
      # put a caret on.
      private def wrap_source_rows(text : String, width : Int32, size : Int32) : Array({Int32, Int32})
        rows = [] of {Int32, Int32}
        width = {width, 1}.max
        n = text.size
        start = 0   # the first character of the row being built
        row_end = 0 # one past the last word already placed on it
        i = 0
        while i < n
          ws = i
          while ws < n && text[ws].whitespace?
            ws += 1
          end
          break if ws >= n
          we = ws + 1
          while we < n && !text[we].whitespace?
            we += 1
          end
          # Break *before* a word when the row already has one on it...
          if row_end > start && measure_text(text[start...we], size) > width
            rows << {start, row_end}
            start = ws
          end
          # ...and a word that is alone on its row and still does not
          # fit is laid out by `LinkBreak`: every piece but the last is a
          # row of its own, and the last carries on as this row, so what
          # follows it can still join it.
          if row_end <= start && measure_text(text[start...we], size) > width
            pieces = LinkBreak.rows(text[ws...we], width) { |piece| measure_text(piece, size) }
            pieces[0...-1].each_with_index do |(from, count), p|
              rows << {p == 0 ? start : ws + from, ws + from + count}
            end
            start = ws + pieces.last[0] if pieces.size > 1
          end
          row_end = we
          i = we
        end
        # To `n` rather than to `row_end`, so trailing whitespace stays
        # on the last row and the caret can stand after it.
        rows << {start, n}
        rows
      end

      # The caret rectangle for the focused cell on grid row `j`, or nil
      # when the caret is on some other row of it (#213).
      #
      # Two pixels wide and the full `ROW_HEIGHT` band, in
      # `Chrome.ink` -- the same caret the body editor draws
      # (`#draw_body_pane`), because a second caret that looked
      # different would be saying there are two kinds of caret.
      #
      # Measured as the width of the *prefix*, never as a sum of slice
      # widths: `#measure_text` adds inter-character spacing, so
      # `measure(a) + measure(b)` is a different and slightly wrong
      # number from `measure(a + b)`. That is the rule the plain path's
      # selection bands already state, and the two paths disagreeing
      # about a column would put the caret between the wrong glyphs.
      private def table_caret_span(text : String, rows : Array({Int32, Int32}),
                                   j : Int32, x : Int32, size : Int32) : StyledSpan?
        editor = @table_cell_editor
        return nil unless editor
        caret = editor.cursor.col.clamp(0, text.size)
        # The last row that could hold it, so a caret at the very end of
        # the text lands on the final row rather than nowhere.
        row = rows.index { |(a, b)| caret >= a && caret <= b } || rows.size - 1
        return nil unless row == j
        a, _ = rows[row]
        dx = caret > a ? measure_text(text[a...caret], size) : 0
        StyledSpan.new("", Chrome.ink, size,
          x: x + dx, box: SpanBox.new(dy: 0, w: 2, h: ROW_HEIGHT))
      end
    end
  end
end
