module PlantUML::Render
  # A table written in a message's label, a row to a line, as C4's
  # `SetPropertyHeader` and `AddProperty` write it under a `Rel`'s label:
  # `|= Key |= Value |`, then `| a | b |` (11 S23, T23). Measured
  # 2026-11-08 on 1.2026.8:
  #
  # - each row is a line of the label's size, `line_height` high, its
  #   text on the row's baseline; the grid starts `GAP` below the bottom
  #   of the line above, and the next line, or the arrow, `GAP` below the
  #   grid (c4-h-props: `Uses` ends on 126.828, the grid runs from 128.828
  #   to 161.517, two rows of 16.345, and the arrow is on 165.517);
  # - a column is as wide as its widest cell, and a cell is as wide as all
  #   of its runs, the blanks at either end included, with no padding; a
  #   row with fewer cells than another leaves the rest empty, and the
  #   grid is drawn whole (`p15`; C4's `$fix` pads a header, `pc04`);
  # - a cell that opens with `=` is a header cell, every run bold, in any
  #   row (`pc02`, `p19`); a cell of blanks alone is drawn as U+00A0s;
  # - the texts, row by row, then a rule at every row's edge, then one at
  #   every column's, in the label's colour, 1 wide;
  # - the table is aligned as a line of the label is (`p07`, `p26`, `p29`),
  #   and is never wrapped (`p21`).
  #
  # Refused by name, unmeasured: a `<size>` in a cell, which moves the
  # blanks beside it (`p17`); two tables (`p18`); a table in a numbered or
  # padded label; a row not closed by `|`; an empty cell (`||`).
  class LabelTable
    ROW   = /\A\|(.*)\|\z/
    PLACE = "table in a label"
    GAP   = 2.0

    getter rows : Array(Array(Array(Creole::Piece)))
    getter widths : Array(Float64)
    getter size : Float64

    def initialize(@rows, @widths, @size)
    end

    # Whether a line of a label is a table's row.
    def self.row?(line : String) : Bool
      line.starts_with?('|')
    end

    # One row's cells, each as the pieces it draws at `size`, read as a
    # label's runs are, a header cell bold throughout. A row is one line to
    # 1.2026.8's `<<…>>` pairing, across its cells (t04), so the row is
    # checked whole before it is cut.
    def self.cells(line : String, size : Float64, at : Int32) : Array(Array(Creole::Piece))
      m = ROW.match(line) || raise Refused.new("a table row not closed by | in a label", at)
      Creole.link_line(line, PLACE, at)
      m[1].split('|').map do |cell|
        head = cell.starts_with?('=')
        text = head ? cell[1..] : cell
        raise Refused.new("an empty cell in a #{PLACE}", at) if text.empty?
        pieces = Creole.pieces(text, size, PLACE, at, bold: head, underline: true, tilde: true, stars: true, unicode: true, links: true)
        raise Refused.new("creole <size> in a #{PLACE}", at) if pieces.any?(&.size.!=(size))
        pieces
      end
    end

    def self.of(lines : Array(String), size : Float64, m : TextMeasure, at : Int32) : LabelTable
      rows = lines.map { |l| cells(l, size, at) }
      widths = (0...rows.max_of(&.size)).map do |i|
        rows.max_of { |r| r[i]?.try { |c| c.sum { |p| Creole.width(m, p) } } || 0.0 }
      end
      new(rows, widths, size)
    end

    def width : Float64
      @widths.sum
    end

    def height(m : TextMeasure) : Float64
      @rows.size * m.line_height(@size) + 2 * GAP
    end

    # The texts, then the rules, of the table whose left is `x` and whose
    # block starts at `y`, the bottom of the line above it.
    def drawn(x : Float64, y : Float64, m : TextMeasure) : Array(TextRun | LabelRule)
      lh = m.line_height(@size)
      below = m.depth(@size)
      top = y + GAP
      drawn = [] of TextRun | LabelRule
      @rows.each_with_index do |row, i|
        cx = x
        row.each_with_index do |cell, j|
          drawn.concat(Creole.runs(cell, cx, top + (i + 1) * lh - below, below, m))
          cx += @widths[j]
        end
      end
      bottom = top + @rows.size * lh
      (0..@rows.size).each { |i| drawn << LabelRule.new(x, top + i * lh, x + width, top + i * lh) }
      @widths.accumulate(x).each { |cx| drawn << LabelRule.new(cx, top, cx, bottom) }
      drawn
    end
  end

  # One rule of a label's table, from {x1, y1} to {x2, y2}.
  record LabelRule, x1 : Float64, y1 : Float64, x2 : Float64, y2 : Float64
end
