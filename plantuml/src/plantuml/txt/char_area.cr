module PlantUML
  module Txt
    # A grid of characters that grows as it is drawn on, as the reference
    # implementation's `BasicCharAreaImpl` does (`asciiart/BasicCharAreaImpl.java
    # @ 208af3a`). Every line prints at the width of the widest one,
    # trailing spaces kept; a cell holding `'\0'` -- the second cell of a
    # double-width character -- prints as nothing.
    class CharArea
      getter width = 0
      getter height = 0

      def initialize
        @cells = {} of {Int32, Int32} => Char
      end

      # `drawChar`: a negative coordinate is a programming error in the
      # reference implementation (an array index); here it raises too.
      def draw(c : Char, x : Int32, y : Int32) : Nil
        raise ArgumentError.new("char area: negative cell #{x},#{y}") if x < 0 || y < 0
        @cells[{x, y}] = c
        @width = x + 1 if x >= @width
        @height = y + 1 if y >= @height
      end

      def [](x : Int32, y : Int32) : Char
        @cells[{x, y}]? || ' '
      end

      # `drawHLine`: columns `col1` to `col2 - 1`.
      def h_line(c : Char, y : Int32, col1 : Int32, col2 : Int32) : Nil
        (col1...col2).each { |x| draw(c, x, y) }
      end

      # `drawHLine` with a replacement: a cell already holding `if_found`
      # gets `then_use` instead of `c` -- how a note's border shows the
      # lifeline it crosses (`BasicCharAreaImpl.java:172-181`).
      def h_line(c : Char, y : Int32, col1 : Int32, col2 : Int32, if_found : Char, then_use : Char) : Nil
        (col1...col2).each { |x| draw(self[x, y] == if_found ? then_use : c, x, y) }
      end

      # `drawVLine`: lines `line1` to `line2 - 1`.
      def v_line(c : Char, x : Int32, line1 : Int32, line2 : Int32) : Nil
        (line1...line2).each { |y| draw(c, x, y) }
      end

      def fill_rect(c : Char, x : Int32, y : Int32, w : Int32, h : Int32) : Nil
        (y...y + h).each { |yy| (x...x + w).each { |xx| draw(c, xx, yy) } }
      end

      # `drawBoxSimpleUnicode` (`UmlCharAreaImpl.java:57-68`).
      def box_unicode(x : Int32, y : Int32, w : Int32, h : Int32) : Nil
        h_line('─', y, x + 1, x + w - 1)
        h_line('─', y + h - 1, x + 1, x + w - 1)
        v_line('│', x, y + 1, y + h - 1)
        v_line('│', x + w - 1, y + 1, y + h - 1)
        draw('┌', x, y)
        draw('┐', x + w - 1, y)
        draw('└', x, y + h - 1)
        draw('┘', x + w - 1, y + h - 1)
      end

      # `drawNoteSimpleUnicode` (`UmlCharAreaImpl.java:118-131`): a
      # double-ruled box with a `░` dog-ear, its top and bottom rules
      # turning a lifeline they cross into `╧` and `╤`.
      def note_unicode(x : Int32, y : Int32, w : Int32, h : Int32) : Nil
        draw('░', x + w - 2, y + 1)
        h_line('═', y, x + 1, x + w - 1, '│', '╧')
        h_line('═', y + h - 1, x + 1, x + w - 1, '│', '╤')
        v_line('║', x, y + 1, y + h - 1)
        v_line('║', x + w - 1, y + 1, y + h - 1)
        draw('╔', x, y)
        draw('╗', x + w - 1, y)
        draw('╚', x, y + h - 1)
        draw('╝', x + w - 1, y + h - 1)
      end

      # `drawStringLR`: one cell per UTF-16 unit of the reference
      # implementation's `char`s, plus a `'\0'` cell after a double-width
      # character. A character outside the BMP is two `char`s there, and
      # so takes two cells here.
      def string(s : String, x : Int32, y : Int32) : Nil
        pos = x
        s.each_char do |c|
          if c.ord > 0xFFFF
            draw(c, pos, y)
            draw('\0', pos + 1, y)
            pos += 2
            next
          end
          draw(c, pos, y)
          pos += 1
          if Width.wide?(c)
            draw('\0', pos, y)
            pos += 1
          end
        end
      end

      # `drawStringsLRUnicode`: one line of `lines` per row from `y`.
      def strings(lines : Array(String), x : Int32, y : Int32) : Nil
        lines.each_with_index { |l, i| string(l, x, y + i) }
      end

      # `toInternalBoldNumber`'s private-use digits, U+E100 to U+E109.
      BOLD_DIGITS = '\u{E100}'..'\u{E109}'

      def lines : Array(String)
        (0...@height).map do |y|
          String.build do |io|
            (0...@width).each do |x|
              c = self[x, y]
              next if c == '\0'
              # `appendInternalToRealBoldNumber`: a bold digit is one cell
              # until it is printed (number.cr).
              io << (BOLD_DIGITS.includes?(c) ? (c.ord - 0xE100 + 0x1D7CE).chr : c)
            end
          end
        end
      end
    end

    # A view of a `CharArea` moved by a whole number of cells, as
    # `TranslatedCharArea` is: the reference implementation truncates its
    # double translation to `int` when a component draws.
    struct Translated
      def initialize(@area : CharArea, @dx : Int32, @dy : Int32)
      end

      def draw(c : Char, x : Int32, y : Int32) : Nil
        @area.draw(c, x + @dx, y + @dy)
      end

      def h_line(c : Char, y : Int32, col1 : Int32, col2 : Int32) : Nil
        (col1...col2).each { |x| draw(c, x, y) }
      end

      def v_line(c : Char, x : Int32, line1 : Int32, line2 : Int32) : Nil
        (line1...line2).each { |y| draw(c, x, y) }
      end

      def fill_rect(c : Char, x : Int32, y : Int32, w : Int32, h : Int32) : Nil
        @area.fill_rect(c, x + @dx, y + @dy, w, h)
      end

      def box_unicode(x : Int32, y : Int32, w : Int32, h : Int32) : Nil
        @area.box_unicode(x + @dx, y + @dy, w, h)
      end

      def note_unicode(x : Int32, y : Int32, w : Int32, h : Int32) : Nil
        @area.note_unicode(x + @dx, y + @dy, w, h)
      end

      def h_line(c : Char, y : Int32, col1 : Int32, col2 : Int32, if_found : Char, then_use : Char) : Nil
        @area.h_line(c, y + @dy, col1 + @dx, col2 + @dx, if_found, then_use)
      end

      def string(s : String, x : Int32, y : Int32) : Nil
        @area.string(s, x + @dx, y + @dy)
      end

      def strings(lines : Array(String), x : Int32, y : Int32) : Nil
        @area.strings(lines, x + @dx, y + @dy)
      end
    end
  end
end
