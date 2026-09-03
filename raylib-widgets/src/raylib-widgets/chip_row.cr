module RaylibWidgets
  # A row of variable-width chips wrapped into an available width, with a
  # cap on how many rows it may take.
  #
  # **One layout, walked by both the drawing and the hit test.** That is
  # the rule `TreeView`, `Splitter` and burl's own `#place_structured` are
  # each built on, and it is the reason a click can never land somewhere
  # nothing was drawn: there is no second arithmetic to drift from the
  # first. A caller draws inside the block and hit-tests inside the block,
  # and the two see the same `(x, row, width)` because they are the same
  # call.
  #
  # ## Widths in, positions out
  #
  # This shard has no dependencies -- not even raylib-cr -- so it cannot
  # measure a string, and it does not need to. The caller measures each
  # label and hands the widths in, exactly the division
  # `TextEditor#wrapped_lines(wrap_width)` already draws when it wraps in
  # *characters* and makes the caller convert pixels to columns. What
  # comes back is horizontal pixels (an `x` and the `width` that went in)
  # and a **row index**.
  #
  # **A row index rather than a `y`, which was the open question and is
  # the answer.** A `y` would require this to be told a row height and a
  # vertical gap, two numbers it has no other use for -- it would carry
  # them from the parameter list to a single multiplication and hand them
  # straight back. The information this widget actually has is
  # horizontal: widths, an available width, a horizontal gap. So it
  # returns horizontal pixels and the one vertical fact it *derives*,
  # which is which row a chip landed on. The caller owns
  # `top + row * (height + gap)` -- one expression, written once in the
  # wrapper it already walks both ways.
  #
  # ## What it reports rather than swallows
  #
  # A vocabulary can be longer than `max_rows` will hold, and what to do
  # about that is the caller's policy, not this widget's: burl's filter
  # chips truncate because a tag past the cap is still reachable from the
  # keyboard, and its tag editor says `+3` out loud because a tag past
  # the cap there would otherwise be a tag the user cannot see. Neither
  # policy is implementable against a widget that silently stops, so
  # `Placement` carries `placed` and `dropped` and the caller decides.
  #
  # `Placement#rows` is the other half of that: burl used to re-walk the
  # whole layout just to count the rows it had already walked, which is a
  # second traversal a return value removes.
  module ChipRow
    # What one `layout` did: how many rows it used, how many chips it
    # placed, and how many it could not.
    #
    # `rows` is **at least 1, always**, even for an empty list. A list
    # drawn beneath a chip row must not ride up over it in a file with no
    # chips at all -- an empty row is still a row, and a caller that has
    # to remember to `max(1, ...)` is a caller that will forget.
    record Placement, rows : Int32, placed : Int32, dropped : Int32 do
      # True when the cap cut the vocabulary short.
      def dropped? : Bool
        dropped > 0
      end
    end

    # Places `widths` left to right, wrapping to a new row when the next
    # chip would cross `available`, and stopping once `max_rows` rows are
    # full. Yields `(index, x, row, width)` for every chip that got a
    # position; returns the `Placement`.
    #
    # `index` indexes `widths`, so the caller looks its own item up
    # rather than this widget being generic over an item type it would
    # only ever pass back untouched.
    #
    # Three edges, each of which has a spec because each is a case
    # nobody thinks to try:
    #
    #   - **A chip wider than `available` is placed anyway**, at the
    #     start of a row, and overhangs. The alternative is dropping it,
    #     which loses a chip for being long; the caller that cares can
    #     see the overhang from the `x + width` it was handed. The wrap
    #     test is `x > 0 && x + w > available`, and the `x > 0` half is
    #     what makes this true: a chip at the left edge never wraps,
    #     because wrapping it would put it at the left edge again.
    #   - **`max_rows <= 0` places nothing** and drops everything. Not a
    #     clamp to one row: a caller asking for no rows has computed that
    #     it has no vertical room, and quietly drawing a row into no room
    #     is the bug the number was there to prevent.
    #   - **A zero-width chip** is placed like any other and advances `x`
    #     by `gap`. There is nothing to special-case: a chip with no
    #     label still occupies a position, and a caller drawing one is
    #     drawing what it asked for.
    def self.layout(widths : Array(Int32), available : Int32, gap : Int32,
                    max_rows : Int32, & : Int32, Int32, Int32, Int32 -> Nil) : Placement
      x = 0
      row = 0
      rows_used = 0
      placed = 0
      if max_rows > 0
        widths.each_with_index do |w, index|
          if x > 0 && x + w > available
            row += 1
            break if row >= max_rows
            x = 0
          end
          yield index, x, row, w
          # Counted from the row a chip was actually *placed* on, not
          # from the loop's cursor: the cursor is one past the last
          # usable row on the iteration that breaks, and a count taken
          # from it would claim a row nothing was drawn into.
          rows_used = row + 1
          placed += 1
          x += w + gap
        end
      end
      Placement.new(rows: {rows_used, 1}.max, placed: placed,
        dropped: widths.size - placed)
    end

    # The same layout, for a caller that wants the shape without the
    # positions -- how tall the row will be, or whether everything fits.
    #
    # A wrapper over `layout` rather than a second arithmetic, for this
    # module's whole reason: two ways to compute where the chips go is
    # exactly one more than there may be.
    def self.measure(widths : Array(Int32), available : Int32, gap : Int32,
                     max_rows : Int32) : Placement
      layout(widths, available, gap, max_rows) { }
    end
  end
end
