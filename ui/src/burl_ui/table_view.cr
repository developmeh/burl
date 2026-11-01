require "./markdown"
require "burl-md/table_source"

module Burl
  module UI
    # Plan 1009, slice TABLE-VIEW: what a table's sort and filter decide,
    # with no raylib in it. `app_table_view.cr` is the surface.
    #
    # Sort and filter change only the drawing (frames T1 and T2, approved
    # by Paul 2026-10-31). A sort written into the note would be a reorder,
    # and two copies that each sorted a table would collide on import, so
    # everything here answers "which rows, in what order" and nothing here
    # can write.
    module TableView
      enum Direction
        Rising
        Falling
      end

      record Sort, column : Int32, direction : Direction

      # One table's reading state: an empty filter keeps every row.
      record State, sort : Sort? = nil, filter : String = ""

      # A click on column *column*'s `^` (rising) or `v` (falling) control:
      # the table sorts that way, and a click on the control already lit
      # puts the rows back in the note's order (frames T1c and T2c). One
      # column sorts at a time, so a click on another column's control
      # replaces the sort.
      def self.toggle(current : Sort?, column : Int32, direction : Direction) : Sort?
        wanted = Sort.new(column, direction)
        current == wanted ? nil : wanted
      end

      # Whether a row with these source cells is kept by *filter*: its text
      # in any cell, ignoring case.
      def self.matches?(cells : Array(String), filter : String) : Bool
        needle = filter.strip.downcase
        return true if needle.empty?
        cells.any? &.downcase.includes?(needle)
      end

      # The body rows to draw, as indexes into *rows*, filtered and then
      # sorted. Rows that compare equal keep the note's order.
      def self.order(rows : Array(Array(String)), state : State) : Array(Int32)
        shown = rows.each_index.select { |i| matches?(rows[i], state.filter) }.to_a
        sort = state.sort
        return shown unless sort
        shown.sort do |a, b|
          c = compare(rows[a][sort.column]? || "", rows[b][sort.column]? || "", sort.direction)
          c.zero? ? a <=> b : c
        end
      end

      # `.order`, with body row *pinned* drawn last whatever the sort and
      # filter say: the row `[ + row ]` just added, until the caret leaves
      # it (Paul, 2026-10-31: "Last, until you leave it").
      def self.draw_order(rows : Array(Array(String)), state : State, pinned : Int32?) : Array(Int32)
        return order(rows, state) unless pinned && 0 <= pinned < rows.size
        order(rows, state).reject(pinned) << pinned
      end

      # Each body row's source cells, stripped, read off the lines *table*
      # was parsed from. The header row is left out.
      def self.body_cells(lines : Array(String), table : Markdown::Node) : Array(Array(String))
        rows = table.children.select { |row| Markdown.table_row?(row) && !Markdown.table_header_row?(row) }
        rows.map do |row|
          line = Markdown.table_row_line(row)
          text = line ? lines[line - 1]? : nil
          text.try { |t| BurlMd::TableSource.cells(t).map { |(a, b)| t[a...b].strip } } || [] of String
        end
      end

      # The cell Tab (*delta* 1) or Shift-Tab (-1) moves to from row *row*,
      # column *column*, walking the rows as drawn (burl-coordinator,
      # 2026-10-31). *drawn* is the drawn rows as source row indexes, the
      # header first. A cell the block refuses is stepped over: the caller
      # refuses a padded cell, which the source row does not have, and one
      # past `App::MAX_TABLE_CELLS`. The walk stops at either end of the
      # table rather than wrapping. Nil when there is no such cell.
      def self.step(drawn : Array(Int32), columns : Int32, row : Int32, column : Int32,
                    delta : Int32, & : Int32, Int32 -> Bool) : {Int32, Int32}?
        at = drawn.index(row)
        return nil unless at && columns > 0
        p = at * columns + column + delta
        while 0 <= p < drawn.size * columns
          r = drawn[p // columns]
          k = p % columns
          return {r, k} if yield(r, k)
          p += delta
        end
        nil
      end

      # Where a row dropped at *slot* lands: the buffer index its line ends
      # at, or nil when the drop changes nothing (plan 1009, TABLE-DRAG).
      # *drawn* is the drawn body rows' source lines in drawing order (a
      # filter hides rows and never reorders them, and no row drags while
      # sorted); *moving* is the dragged row's line, one of them. *slot*
      # is a boundary among the drawn rows: 0 above the first,
      # `drawn.size` below the last. A drop lands right after the drawn
      # row above it in the note, or right before the first drawn row at
      # slot 0, so in a filtered table it passes over no hidden row it
      # need not (Paul, 2026-10-31: "rows drag while filtered").
      def self.drop_line(drawn : Array(Int32), moving : Int32, slot : Int32) : Int32?
        at = drawn.index(moving)
        return nil unless at && 0 <= slot <= drawn.size
        return nil if slot == at || slot == at + 1
        to = slot.zero? ? drawn[0] : drawn[slot - 1] + 1
        to -= 1 if moving < to
        to == moving ? nil : to
      end

      NUMBER = /\A[-+]?(\d+(\.\d*)?|\.\d+)\z/

      # Two cells in *direction*. Numbers come before text, numbers compare
      # as numbers (9 before 10), and text compares ignoring case, which
      # already puts ISO dates in date order. An empty cell goes last
      # whichever way the column is sorted.
      #
      # Numbers and text are two classes compared class first. Comparing
      # numerically only when both cells are numbers is not an order at
      # all in a column that mixes them: 9 < 10 as numbers, 10 < 1a and
      # 1a < 9 as text, so the drawn order depended on the note's
      # (burl-support's V1).
      def self.compare(a : String, b : String, direction : Direction) : Int32
        a = a.strip
        b = b.strip
        return 0 if a.empty? && b.empty?
        return 1 if a.empty?
        return -1 if b.empty?
        a_number = NUMBER.matches?(a)
        b_number = NUMBER.matches?(b)
        c = if a_number && b_number
              (a.to_f <=> b.to_f) || 0
            elsif a_number || b_number
              a_number ? -1 : 1
            else
              a.downcase <=> b.downcase
            end
        direction.falling? ? -c : c
      end

      # The muted line over a table: "4 rows", or "2 of 4 rows" while a
      # filter hides some, then what the sort controls do or what the
      # table is sorted by.
      def self.strip_text(shown : Int32, total : Int32, header : Array(String), sort : Sort?) : String
        count = count_text(shown, total)
        tail = if sort
                 "sorted by #{header[sort.column]? || ""} #{mark(sort.direction)}"
               else
                 "^ or v beside a name sorts by it"
               end
        "#{count}   -   #{tail}"
      end

      # The count alone: "4 rows", or "2 of 4 rows" while a filter hides
      # some.
      def self.count_text(shown : Int32, total : Int32) : String
        shown == total ? rows_word(total) : "#{shown} of #{rows_word(total)}"
      end

      # The first row of the line in a pane too narrow for it all, given
      # whether a text *fits* that row: `.strip_text` when it fits, and
      # otherwise the count alone. That drops the hint first and "sorted
      # by ..." after it, since a line carries one or the other and the lit
      # control in the header still shows the sort (burl-coordinator,
      # applying Paul's "Wrap to two rows", 2026-10-31). The count is kept
      # even when it does not fit, as the last thing to say.
      def self.first_row(shown : Int32, total : Int32, header : Array(String), sort : Sort?,
                         & : String -> Bool) : String
        full = strip_text(shown, total, header, sort)
        yield(full) ? full : count_text(shown, total)
      end

      # The line under a filtered table (T2).
      def self.hidden_text(hidden : Int32) : String
        "#{rows_word(hidden)} hidden by the filter. The note's text is unchanged."
      end

      # What follows a sorted column's name: `^` rising, `v` falling. ASCII,
      # as every label burl draws is.
      def self.mark(direction : Direction) : Char
        direction.rising? ? '^' : 'v'
      end

      private def self.rows_word(n : Int32) : String
        n == 1 ? "1 row" : "#{n} rows"
      end
    end
  end
end
