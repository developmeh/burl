require "./app"

module Burl
  module UI
    @[Part("window")]
    class App
      # --- bands for many ranges at once (plan 285, BUG READSEL) -----------
      #
      # The reading view paints a band under every range it shows: the
      # selection, and one per Ctrl+F match. A range's band on a row runs
      # from its leftmost drawn character to its rightmost, widened over any
      # chip it selects.
      #
      # The bands are worked out for the rows on screen only, for every
      # range in one pass over those rows, and kept while the lines, the
      # ranges and the rows in view stay the same. Working each range out
      # over the whole note instead costs matches x rows on every frame:
      # Ctrl+F for "the" on note 284 (56 KB of markdown, 636 matches) drew
      # at 2.4 s a frame on master 115a30151 under Xvfb, and an 800-row note
      # with 1,600 matches allocated 4.9 GB a frame
      # (`read_bands_cost_spec.cr`).

      # One band: range `index` (into the ranges asked about) covers
      # {x, w} on laid-out `row`, in `ReadStop` coordinates.
      record ReadBand, index : Int32, row : Int32, x : Int32, w : Int32

      # An attachment chip, and the source interval it takes from the text
      # around it (`app_read_chips.cr` says why it needs one): from
      # where the text before it ends (`lo`) to where the text after it
      # begins (`hi`). A range selects the chip when `from < hi && to > lo`.
      # The interval belongs to the lines, not to any range, so it is
      # worked out once per lines.
      record ReadChip, row : Int32, x : Int32, w : Int32, lo : Int32, hi : Int32

      # Every band the `ranges` have on the rows in `rows`, grouped by range
      # in the order `ranges` gives them, and by row within a range.
      #
      # Pure: it reads only its arguments, so a spec can compare it against
      # the one-range walk it replaced on any stops it likes.
      def self.read_bands(stops : Array(Array(ReadStop)), chips : Array(ReadChip),
                          ranges : Array({Int32, Int32}), rows : Range(Int32, Int32)) : Array(ReadBand)
        order = (0...ranges.size).select { |i| ranges[i][1] > ranges[i][0] }
        order.sort_by! { |i| {ranges[i][0], i} }
        froms = order.map { |i| ranges[i][0] }
        # The furthest end of any range up to each position, so the ranges
        # that can still reach past an offset are found by bisection.
        reach = [] of Int32
        order.each { |i| reach << Math.max(reach.last? || Int32::MIN, ranges[i][1]) }

        text = {} of Int32 => Array(ReadBand)
        first = rows.begin.clamp(0, stops.size)
        last = (rows.excludes_end? ? rows.end : rows.end + 1).clamp(first, stops.size)
        (first...last).each do |row|
          drawn = stops[row].select { |s| s.w > 0 }
          next if drawn.empty?
          low = drawn.min_of(&.offset)
          high = drawn.max_of(&.offset)
          each_overlapping(order, froms, reach, low, high + 1) do |i|
            from, to = ranges[i]
            left = Int32::MAX
            right = Int32::MIN
            drawn.each do |s|
              next unless s.offset >= from && s.offset < to
              left = Math.min(left, s.x)
              right = Math.max(right, s.x + s.w)
            end
            next if left == Int32::MAX
            (text[i] ||= [] of ReadBand) << ReadBand.new(i, row, left, right - left)
          end
        end

        chipped = {} of Int32 => Array(ReadBand)
        chips.each do |chip|
          next unless chip.row >= first && chip.row < last
          each_overlapping(order, froms, reach, chip.lo, chip.hi) do |i|
            from, to = ranges[i]
            next unless from < chip.hi && to > chip.lo
            (chipped[i] ||= [] of ReadBand) << ReadBand.new(i, chip.row, chip.x, chip.w)
          end
        end

        bands = [] of ReadBand
        (0...ranges.size).each do |i|
          own = text[i]?
          if chip_bands = chipped[i]?
            bands.concat(merge_chip_bands(i, own || [] of ReadBand, chip_bands))
          elsif own
            bands.concat(own)
          end
        end
        bands
      end

      # Yields each range (by index) that can overlap the offsets
      # `low...high`: it starts before `high` and ends after `low`.
      # `order` is the ranges sorted by start, `froms` their starts and
      # `reach` the running maximum of their ends. A caller still checks
      # the range itself; this only skips the ones that cannot.
      private def self.each_overlapping(order : Array(Int32), froms : Array(Int32), reach : Array(Int32),
                                        low : Int32, high : Int32, & : Int32 ->) : Nil
        stop = froms.bsearch_index { |f| f >= high } || froms.size
        start = reach.bsearch_index { |r| r > low } || reach.size
        (start...stop).each { |k| yield order[k] }
      end

      # A range's text bands with its chips folded in, one band per row:
      # the row's band runs over the chips on it, and a row with only a chip
      # gets a band of its own, as the one-range walk this replaced did.
      private def self.merge_chip_bands(index : Int32, own : Array(ReadBand),
                                        chips : Array(ReadBand)) : Array(ReadBand)
        spans = {} of Int32 => {Int32, Int32}
        (own + chips).each do |b|
          left, right = spans[b.row]? || {b.x, b.x + b.w}
          spans[b.row] = {Math.min(left, b.x), Math.max(right, b.x + b.w)}
        end
        rows = spans.keys
        rows.sort!
        rows.map { |row| ReadBand.new(index, row, spans[row][0], spans[row][1] - spans[row][0]) }
      end

      # The chips of the lines they were computed from, kept while the pane
      # draws that same array, as `#read_stops` is.
      @read_chips_lines : Array(StyledLine)? = nil
      @read_chips = [] of ReadChip

      private def read_chips(lines : Array(StyledLine)) : Array(ReadChip)
        unless @read_chips_lines.same?(lines)
          @read_chips = compute_read_chips(lines)
          @read_chips_lines = lines
        end
        @read_chips
      end

      # The bands of `ranges` on rows `rows` of `lines`, for drawing.
      private def read_bands(lines : Array(StyledLine), ranges : Array({Int32, Int32}),
                             rows : Range(Int32, Int32)) : Array(ReadBand)
        App.read_bands(read_stops(lines), read_chips(lines), ranges, rows)
      end

      # The laid-out rows in the pane now: what `#read_row_y` draws.
      private def read_rows_in_view(lines : Array(StyledLine)) : Range(Int32, Int32)
        offset = @body_scroll.offset
        offset...Math.min(offset + body_visible_rows, lines.size)
      end

      # One kept answer of `#read_bands`, for one caller: the selection and
      # find each have their own, so neither evicts the other in a frame.
      class ReadBandsMemo
        @lines : Array(StyledLine)? = nil
        @ranges = [] of {Int32, Int32}
        @rows : Range(Int32, Int32) = 0...0
        @bands = [] of ReadBand

        # The bands for this key, from `compute` only when the key moved.
        # The lines are compared by identity, the ranges and rows by value.
        def fetch(lines : Array(StyledLine), ranges : Array({Int32, Int32}), rows : Range(Int32, Int32),
                  & : -> Array(ReadBand)) : Array(ReadBand)
          unless @lines.same?(lines) && @rows == rows && @ranges == ranges
            @bands = yield
            @lines = lines
            @ranges = ranges.dup
            @rows = rows
          end
          @bands
        end
      end

      @read_selection_bands = ReadBandsMemo.new
      @note_find_bands = ReadBandsMemo.new

      # The bands of `ranges` on the rows in view, kept in `memo`.
      private def read_bands_in_view(memo : ReadBandsMemo, lines : Array(StyledLine),
                                     ranges : Array({Int32, Int32})) : Array(ReadBand)
        rows = read_rows_in_view(lines)
        memo.fetch(lines, ranges, rows) { read_bands(lines, ranges, rows) }
      end
    end
  end
end
