require "raylib-widgets/text_editor"

module Burl
  module UI
    # Which part of one *drawn* row a selection covers (ticket #82).
    #
    # The body pane's selection band is one filled rectangle per visual
    # row, and this is the arithmetic that decides where each of them
    # starts and stops. `App#draw_body_pane` turns the answer into
    # pixels with the same `#measure_text` prefix measurement the caret
    # is placed by; everything about *which columns* is here.
    #
    # Raylib-free and `App`-free on the pattern `body_display.cr` and
    # `body_tokens.cr` set, for the same concrete reason: the risk in a
    # selection band is entirely off-by-one, `checks.burl-ui-spec` runs
    # with no GPU and no display, and `ui/spec/body_selection_spec.cr`
    # can therefore pin the boundaries directly rather than only through
    # three photographs of a window.
    #
    # ## The coordinate system
    #
    # **Display columns, not buffer columns.** A bound `[[Text::id]]`
    # link's id is in the buffer and never on screen (ticket #42), so a
    # band measured in buffer columns is up to 34 characters too wide on
    # any row carrying one. The caller maps both endpoints through
    # `App#display_pos` first, exactly as it already does for the caret,
    # and `wl.text` is the drawn text those columns index.
    module BodySelection
      # `{from, to, eol}` in columns local to `wl.text`, or nil when this
      # row holds no part of the selection `from`..`to` (normalised, so
      # `from <= to` -- `TextEditor#selection_ranges` hands them over
      # that way).
      #
      # `eol` says the row's own **newline** is selected too. It has no
      # glyphs, so a band measured from the text alone is zero pixels
      # wide, and an empty line in the middle of a selection then reads
      # as a hole in it. The caller adds one space's width for it.
      #
      # `last_segment` is whether `wl` is the final wrapped segment of
      # its logical line. It is the caller's to answer, because only the
      # caller has the wrapped list -- and it has to be asked, rather
      # than inferred from "the selection continues past this row":
      # every segment but the last is followed by more of its own line
      # rather than by a newline, so inferring it would put a phantom
      # space at the end of every wrapped row of a multi-line selection.
      #
      # The two comparisons that look like off-by-ones and are not:
      #
      #   - `hi < lo` is the empty intersection; `hi == lo` is a band of
      #     no width. Both are nil unless `eol`.
      #   - the zero-width case matters at a soft wrap specifically. A
      #     selection edge exactly at a segment's end column names the
      #     same character as the *next* segment's start column, so
      #     drawing it on both would put a stray mark on the row above
      #     the one the caret is on. `TextEditor#visual_index_of`
      #     resolves that tie the same way (the last segment whose
      #     `start_col <= col`), so the band and the caret agree by
      #     construction rather than by coincidence.
      def self.band(wl : RaylibWidgets::TextEditor::WrappedLine,
                    from : RaylibWidgets::TextEditor::Pos,
                    to : RaylibWidgets::TextEditor::Pos,
                    last_segment : Bool) : {Int32, Int32, Bool}?
        return nil if wl.logical_row < from.row || wl.logical_row > to.row
        seg_start = wl.start_col
        seg_end = seg_start + wl.text.size
        lo = wl.logical_row == from.row ? {from.col, seg_start}.max : seg_start
        hi = wl.logical_row == to.row ? {to.col, seg_end}.min : seg_end
        eol = last_segment && wl.logical_row < to.row
        return nil if hi < lo || (hi == lo && !eol)
        {lo - seg_start, hi - seg_start, eol}
      end
    end
  end
end
