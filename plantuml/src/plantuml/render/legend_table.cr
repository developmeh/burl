module PlantUML::Render
  # A legend written as a table of one column, a row to a line, as C4's
  # `LAYOUT_WITH_LEGEND` writes it: `|<#08427B> person |` (11 S18, T18).
  # Measured 2026-11-08 on 1.2026.8:
  #
  # - each row is a line of 14-point text, 19.068 high, with no padding
  #   in its cell; the rows start 2 below the legend's padding and end 2
  #   above it (7 inside the rect, where a line of text is 5);
  # - the column is as wide as its widest cell, and a cell is as wide as
  #   all of its runs, the blanks at either end included;
  # - a row that opens with `<#colour>` is filled with it, a rect as wide
  #   as the column with no stroke; a row without one has no rect;
  # - the runs are drawn as a label's are (11 S4): a run's blanks at either
  #   end take room and are not drawn, and a run of blanks alone is drawn
  #   as U+00A0s. A `<color:…>` run is drawn in its colour, every other
  #   run in the legend's font colour;
  # - the grid is in the legend's font colour, never its border's;
  # - `defaultTextAlignment` moves no cell: under `center` and `right` a
  #   table is drawn as without it (`k1`-`k4`), where a legend's lines of
  #   text are centred.
  #
  # What C4 does not write is refused by name, unmeasured: more than one
  # cell to a row, a `|=` header cell, an empty cell, text beside the
  # table, a table-wide `<#a,#b>` before the first row (C4's
  # `SHOW_LEGEND`), and a `<size>` in a cell; and around the table,
  # `padding`, a border thickness and `monochrome`.
  class LegendTable
    SIZE   = LegendBox::SIZE
    MARGIN = 2.0
    ROW    = /\A\|(.*)\|\z/
    # `<#08427B>`, `<#red>`, `<#transparent>`: a row's fill.
    FILL = /\A<#(\w+)>/
    # A table-wide line and fill colour before a row: `<#a,#b>|...`.
    WIDE = /\A<#[^>]*>\|/

    record Row, fill : String?, pieces : Array(Creole::Piece)

    getter rows : Array(Row)
    getter width : Float64
    getter height : Float64

    def initialize(@rows, @width, @height)
    end

    # The table `lines` write, at source line `at`, or nil when none of
    # them is a table's row.
    def self.of(ctx : Context, lines : Array(String), at : Int32) : LegendTable?
      raise Refused.new("a table-wide colour in a legend table", at) if lines.any?(&.matches?(WIDE))
      return nil unless lines.any?(&.starts_with?('|'))
      raise Refused.new("text beside a table in a legend", at) unless lines.all?(&.matches?(ROW))
      refuse_around(ctx, at)
      m = ctx.measure
      rows = lines.map { |l| row(l.match!(ROW)[1], at) }
      width = rows.max_of { |r| r.pieces.sum { |p| Creole.width(m, p) } }
      new(rows, width, rows.size * m.line_height(SIZE) + 2 * MARGIN)
    end

    private def self.row(cell : String, at : Int32) : Row
      raise Refused.new("a legend table with more than one column", at) if cell.includes?('|')
      raise Refused.new("a header cell in a legend table", at) if cell.starts_with?('=')
      fill = nil
      if f = FILL.match(cell)
        fill = Colour.parse(f[1], "a legend table's row colour", at)
        cell = cell[f[0].size..]
      end
      raise Refused.new("an empty cell in a legend table", at) if cell.empty?
      pieces = Creole.pieces(cell, SIZE, "legend", at, colours: true)
      raise Refused.new("creole <size> in a legend table", at) if pieces.any?(&.size.!=(SIZE))
      Row.new(fill, pieces)
    end

    private def self.refuse_around(ctx : Context, at : Int32) : Nil
      raise Refused.new("skinparam padding with a legend table", at) unless TextPadding.of(ctx.diagram) == 0.0
      ctx.skinparam("legendborderthickness").try do |v|
        raise Refused.new("skinparam legendBorderThickness with a legend table", at) unless v.strip.to_f? == 1.0
      end
      ctx.skinparam("monochrome").try do |v|
        raise Refused.new("skinparam monochrome with a legend table", at) unless v.strip.downcase == "false"
      end
    end

    # The table drawn with its top-left at `x`, `y`, inside the legend's
    # padding.
    def drawn(x : Float64, y : Float64, m : TextMeasure) : LegendTableDraw
      lh = m.line_height(SIZE)
      top = y + MARGIN
      rows = @rows.map_with_index do |r, i|
        row_top = top + i * lh
        cell = r.fill.try { |f| LegendCell.new(x, row_top, @width, lh, f) }
        {cell, Creole.runs(r.pieces, x, row_top + m.ascent(SIZE), m.descent(SIZE), m)}
      end
      LegendTableDraw.new(rows, (0..@rows.size).map { |i| top + i * lh }, x, x + @width)
    end
  end

  # A row's fill as drawn.
  record LegendCell, x : Float64, y : Float64, w : Float64, h : Float64, fill : String

  # A legend's table as drawn: each row's fill (or nil) and texts, the
  # y of every row's edge, top to bottom, and the table's left and right.
  record LegendTableDraw, rows : Array({LegendCell?, Array(TextRun)}), edges : Array(Float64), left : Float64, right : Float64
end
