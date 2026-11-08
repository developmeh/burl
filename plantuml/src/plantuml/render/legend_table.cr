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
  # Before the first row, `<#a,#b>|...` (C4's `SHOW_LEGEND` writes
  # `<#transparent,#transparent>`) fills that row with `a` and draws the
  # whole grid in `b`, and `<#a>|...` fills that row alone (11 S19; `w1`-
  # `w4`). A `none` grid is written `stroke:none;` with no width.
  #
  # What C4 does not write is refused by name, unmeasured: more than one
  # cell to a row, a `|=` header cell, an empty cell, text beside the
  # table, a `<size>` larger than the cell's 14 points or 7 and less (one
  # between is drawn as a label's is, on the line's descent; 11 S21), a
  # table-wide colour before any row but the first (where the jar's grid
  # ignores it, `w5`) or beside a row's own `<#c>`, and around the table
  # `padding`, a border thickness and `monochrome`. A C4 sprite in a cell
  # is drawn as 11 S20 says (`Creole.pieces`' `scaled:`), and one taller
  # than its row is refused.
  class LegendTable
    SIZE   = LegendBox::SIZE
    MARGIN = 2.0
    ROW    = /\A\|(.*)\|\z/
    # `<#08427B>`, `<#red>`, `<#transparent>`: a row's fill.
    FILL = /\A<#(\w+)>/
    # A table-wide colour before a row, any spelling: `<#a,#b>|...`.
    WIDE = /\A<#[^>]*>\|/
    # The spellings measured: a row fill, then a grid colour, or the fill
    # alone.
    FIRST = /\A<#(\w+)(?:,#(\w+))?>(\|.*)\z/

    record Row, fill : String?, pieces : Array(Creole::Piece)

    getter rows : Array(Row)
    getter width : Float64
    getter height : Float64
    # The grid's colour from the first row's `<#a,#b>`, else nil: the
    # legend's font colour.
    getter grid : String?

    def initialize(@rows, @width, @height, @grid = nil)
    end

    # The table `lines` write, at source line `at`, or nil when none of
    # them is a table's row.
    def self.of(ctx : Context, lines : Array(String), at : Int32) : LegendTable?
      raise Refused.new("a table-wide colour after a legend table's first row", at) if lines.skip(1).any?(&.matches?(WIDE))
      wide, grid = nil, nil
      if lines.first?.try(&.matches?(WIDE))
        f = FIRST.match(lines.first) || raise Refused.new("a table-wide colour in a legend table", at)
        wide = Colour.parse(f[1], "a legend table's row colour", at)
        grid = f[2]?.try { |g| Colour.parse(g, "a legend table's grid colour", at) }
        lines = [f[3]] + lines.skip(1)
      end
      return nil unless lines.any?(&.starts_with?('|'))
      raise Refused.new("text beside a table in a legend", at) unless lines.all?(&.matches?(ROW))
      refuse_around(ctx, at)
      m = ctx.measure
      sprites = Sprite.declared(ctx.diagram)
      rows = lines.map_with_index { |l, i| row(l.match!(ROW)[1], at, sprites, m, i == 0 ? wide : nil) }
      width = rows.max_of { |r| r.pieces.sum { |p| Creole.width(m, p) } }
      new(rows, width, rows.size * m.line_height(SIZE) + 2 * MARGIN, grid)
    end

    # One row from its cell's text, and `wide`, the table-wide colour's fill
    # when this is its row.
    private def self.row(cell : String, at : Int32, sprites : Hash(String, String), m : TextMeasure, wide : String? = nil) : Row
      raise Refused.new("a legend table with more than one column", at) if cell.includes?('|')
      raise Refused.new("a header cell in a legend table", at) if cell.starts_with?('=')
      fill = wide
      if f = FILL.match(cell)
        raise Refused.new("a row colour beside a table-wide colour in a legend table", at) if wide
        fill = Colour.parse(f[1], "a legend table's row colour", at)
        cell = cell[f[0].size..]
      end
      raise Refused.new("an empty cell in a legend table", at) if cell.empty?
      pieces = Creole.pieces(cell, SIZE, "legend", at, colours: true, unicode: true, sprites: sprites, scaled: true)
      check_sizes(pieces, m, at)
      Row.new(fill, pieces)
    end

    # How far below the row's top a run's "top-aligned" baseline sits, less
    # its own ascent: `lh - TOP_GAP`. Fitted, not traced: burl-support-2's
    # sweep of `<size:1>` to `<size:14>` puts 1.2026.8's baseline at the
    # higher of that and the descent's to 0.001 (11 S21), and why the gap is
    # 10 is unread (plan 318 Backlog).
    TOP_GAP = 10.0

    # A run no larger than its cell sits on the line's descent and moves
    # nothing else (11 S21), unless the jar would draw it higher,
    # top-aligned: that is refused. A larger run grows its row, and so does a
    # taller sprite (`.5` at 14 points adds 7); both are unmeasured beyond
    # the canvas, and C4 writes neither (its `.25` is 12.923 high in a
    # 19.068 row).
    private def self.check_sizes(pieces : Array(Creole::Piece), m : TextMeasure, at : Int32) : Nil
      raise Refused.new("a <size> larger than its legend table cell", at) if pieces.any?(&.size.>(SIZE))
      lh = m.line_height(SIZE)
      if pieces.any? { |p| !p.sprite && !p.icon && lh - TOP_GAP + m.ascent(p.size) < lh - m.descent(p.size) }
        raise Refused.new("a <size> too small for its legend table cell", at)
      end
      if pieces.any? { |p| p.sprite.try { |s| Sprite.room(s, p.size, p.scale)[1] > lh } }
        raise Refused.new("a C4 sprite taller than its legend table row", at)
      end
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
      LegendTableDraw.new(rows, (0..@rows.size).map { |i| top + i * lh }, x, x + @width, @grid)
    end
  end

  # A row's fill as drawn.
  record LegendCell, x : Float64, y : Float64, w : Float64, h : Float64, fill : String

  # A legend's table as drawn: each row's fill (or nil) and texts, the
  # y of every row's edge, top to bottom, the table's left and right, and
  # its grid colour when the table sets one.
  record LegendTableDraw, rows : Array({LegendCell?, Array(TextRun)}), edges : Array(Float64), left : Float64, right : Float64,
    grid : String? = nil
end
