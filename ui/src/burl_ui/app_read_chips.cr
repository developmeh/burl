module Burl
  module UI
    class App
      # --- a reading selection across an attachment chip (plan 285, CHIPSELECT)
      #
      # A chip is a boxed span: `#row_read_stops` gives it no caret stops, so a
      # selection's band, built from the text stops it covers, stopped at the
      # last text before a chip that ended a row, or started after a chip that
      # began one, and a row holding only a chip had no band at all. The chip
      # is selected, though: the copied text holds it. Measured on the first
      # draft of `read-selection-chip` ("See " selected and the chip beside it
      # grey, the selection text naming the chip's source).
      #
      # A chip has no source offsets of its own, so it takes its interval from
      # its neighbours: it starts where the text before it ended and ends where
      # the text after it begins. It is selected when the selection reaches into
      # that interval, and not when the selection only touches an edge of it.
      private def read_selection_chip_rects(lines : Array(StyledLine), from : Int32,
                                            to : Int32) : Array({Int32, Int32, Int32})
        rects = [] of {Int32, Int32, Int32}
        stops = read_stops(lines)
        prev_end = 0
        lines.each_with_index do |line, row|
          x = line.indent
          line.spans.each do |span|
            if pinned = span.x
              x = line.indent + pinned
            end
            width = span_width(span)
            if span.chip && span.box
              next_start = read_next_text_offset(stops, row, x + width)
              rects << {row, x, width} if from < next_start && to > prev_end
            elsif last = stops[row].select { |s| s.x >= x && s.x <= x + width }.max_of?(&.offset)
              prev_end = last
            end
            x += width
          end
        end
        rects
      end

      # The source offset of the first text stop after pixel `x` on `row`, in
      # reading order; the end of the source when there is none.
      private def read_next_text_offset(stops : Array(Array(ReadStop)), row : Int32, x : Int32) : Int32
        stops[row].each { |s| return s.offset if s.x >= x }
        ((row + 1)...stops.size).each do |r|
          if first = stops[r].first?
            return first.offset
          end
        end
        Int32::MAX
      end

      # `rects` (one per row, as `#read_selection_rows` builds them) with the
      # chips' rectangles folded in: a row's band runs over the chips in it, and
      # a row with only a chip gets a band of its own.
      private def with_selected_chips(rects : Array({Int32, Int32, Int32}),
                                      chips : Array({Int32, Int32, Int32})) : Array({Int32, Int32, Int32})
        return rects if chips.empty?
        spans = {} of Int32 => {Int32, Int32}
        (rects + chips).each do |(row, x, w)|
          left, right = spans[row]? || {x, x + w}
          spans[row] = {Math.min(left, x), Math.max(right, x + w)}
        end
        rows = spans.keys
        rows.sort!
        rows.map { |row| {row, spans[row][0], spans[row][1] - spans[row][0]} }
      end
    end
  end
end
