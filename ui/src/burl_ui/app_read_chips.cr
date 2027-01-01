module Burl
  module UI
    @[Part("window")]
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
      #
      # The interval depends on the lines and not on the selection, so it is
      # worked out once per lines here, and `App.read_bands` tests each range
      # against it (plan 285, BUG READSEL).
      private def compute_read_chips(lines : Array(StyledLine)) : Array(ReadChip)
        chips = [] of ReadChip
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
              chips << ReadChip.new(row, x, width, prev_end, read_next_text_offset(stops, row, x + width))
            elsif last = stops[row].select { |s| s.x >= x && s.x <= x + width }.max_of?(&.offset)
              prev_end = last
            end
            x += width
          end
        end
        chips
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
    end
  end
end
