require "./text_editor"

module RaylibWidgets
  # Which part of one *drawn* row of a `TextEditor` a selection covers
  # (burl's ticket #82, which is where this was written).
  #
  # A selection band is one filled rectangle per visual row, and this is
  # the arithmetic that decides where each of them starts and stops. The
  # caller turns the answer into pixels with the same prefix measurement
  # it places the caret by; everything about *which columns* is here.
  #
  # Raylib-free like everything else in this shard, and for the concrete
  # reason that the risk in a selection band is entirely off-by-one:
  # `spec/body_selection_spec.cr` runs with no GPU and no display and
  # can pin the boundaries directly, rather than only through
  # photographs of a window.
  #
  # ## The coordinate system
  #
  # **Display columns, not buffer columns**, when the caller draws
  # something other than the raw buffer. Burl's bound `[[Text::id]]`
  # links are the worked example: the id is in the buffer and never on
  # screen (its ticket #42), so a band measured in buffer columns is up
  # to 34 characters too wide on any row carrying one. Such a caller
  # maps both endpoints through its own display mapping first, exactly
  # as it already does for the caret, and `wl.text` is the drawn text
  # those columns index. A caller that draws the buffer verbatim has
  # nothing to do here.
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
    def self.band(wl : TextEditor::WrappedLine,
                  from : TextEditor::Pos,
                  to : TextEditor::Pos,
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
