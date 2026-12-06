module PlantUML::ClassDiagram
  # The spot's letter, as 1.2026.10 writes it in SVG: the outline of the glyph, Hack Bold
  # at 17, as `M`, `L` and `Q` commands about the spot's centre (formal-spec 14 S3;
  # `DriverCenteredCharacterSvg.java:78-86`, a00eddaf). Captured off the jar's page for
  # `class Foo` (c1-one), less the circle's centre (22, 23). Each offset is a whole number of
  # 64ths, Java2D's fixed point for an outline, so it is written exactly here, and the
  # writer rounds the sum once as the jar does (14 S3). Only `C` is drawn in this slice.
  SPOT_C = [
    {'M', [-13 / 64, 431 / 64]},
    {'Q', [-172 / 64, 431 / 64, -257 / 64, 326 / 64]},
    {'Q', [-341 / 64, 219 / 64, -341 / 64, 20 / 64]},
    {'Q', [-341 / 64, -180 / 64, -257 / 64, -286 / 64]},
    {'Q', [-172 / 64, -392 / 64, -13 / 64, -392 / 64]},
    {'Q', [33 / 64, -392 / 64, 75 / 64, -382 / 64]},
    {'Q', [116 / 64, -372 / 64, 152 / 64, -353 / 64]},
    {'L', [152 / 64, -179 / 64]},
    {'Q', [129 / 64, -201 / 64, 110 / 64, -213 / 64]},
    {'Q', [91 / 64, -226 / 64, 74 / 64, -234 / 64]},
    {'Q', [54 / 64, -243 / 64, 34 / 64, -247 / 64]},
    {'Q', [15 / 64, -251 / 64, -5 / 64, -251 / 64]},
    {'Q', [-90 / 64, -251 / 64, -134 / 64, -183 / 64]},
    {'Q', [-178 / 64, -113 / 64, -178 / 64, 20 / 64]},
    {'Q', [-178 / 64, 154 / 64, -134 / 64, 222 / 64]},
    {'Q', [-90 / 64, 291 / 64, -5 / 64, 291 / 64]},
    {'Q', [36 / 64, 291 / 64, 74 / 64, 273 / 64]},
    {'Q', [93 / 64, 265 / 64, 111 / 64, 253 / 64]},
    {'Q', [130 / 64, 240 / 64, 152 / 64, 219 / 64]},
    {'L', [152 / 64, 393 / 64]},
    {'Q', [115 / 64, 412 / 64, 74 / 64, 422 / 64]},
    {'Q', [33 / 64, 431 / 64, -13 / 64, 431 / 64]},
    {'Z', [] of Float64},
  ]

  # A class's box, measured and drawn as `EntityImageClass` draws it (formal-spec 14 S1).
  class Box
    SIZE   = 14.0
    FILL   = "#F1F1F1"
    SPOT   = "#ADD1B2"
    BORDER = 0.5
    CORNER = 2.5
    # The spot's block (`EntityImageClassHeader`: a circle of radius 11 with margins 4,
    # 0, 5, 5) and the header's least height (`HeaderLayout`).
    SPOT_W   = 26.0
    SPOT_R   = 11.0
    HEADER_H = 32.0
    NAME_PAD =  3.0
    # A compartment's margins (`MethodsOrFieldsArea`: 6 left and right, 4 above and below).
    MEMBER_X = 6.0
    MEMBER_Y = 4.0
    # A visibility icon's block and the column its compartment's text moves right by
    # (formal-spec 14 S8: `classAttributeIconSize` 10, plus 1; `circledCharacterRadius` + 3).
    ICON     = 11.0
    ICON_COL = 14.0
    # A class's own icon: its block with the 4 above it (14 S9).
    CLASS_ICON_H = 15.0
    # A titled separator's width beyond its title's (14 S11).
    TITLE_PAD = 8.0
    # Generic parameters: their font, and the margin inside and outside their box (14 S12).
    GENERIC_SIZE = 12.0
    PLACE        = "class's name"
    MEMBERS      = "class's member"

    # The stroke and fill of each visibility's icon (formal-spec 14 S8).
    ICONS = {'-' => {"#C82930", "#F24D5C"}, '#' => {"#B38D22", "#FFFF44"},
             '~' => {"#1963A0", "#4177AF"}, '+' => {"#038048", "#84BE84"}}

    # One member as drawn: its text, its visibility and whether it is a method.
    record Row, pieces : Array(Render::Creole::Piece), visibility : Char?, method : Bool

    # A compartment, or one block of a body cut by separators (formal-spec 14 S11): the
    # mark of the line above it (`_` for the plain line), its title, and its rows.
    record Block, mark : Char, title : Array(Render::Creole::Piece)?, rows : Array(Row) do
      def icons? : Bool
        rows.any?(&.visibility)
      end
    end

    getter entity : Entity
    getter width : Float64
    getter height : Float64
    getter header_w : Float64
    @name : Array(Render::Creole::Piece)
    @generic : Array(Render::Creole::Piece)?
    @blocks : Array(Block)

    def initialize(@entity, @m : Render::TextMeasure)
      @name = text(entity.label, PLACE, entity.line_number)
      @generic = entity.generic.try { |g| text(g, PLACE, entity.line_number, GENERIC_SIZE).map(&.copy_with(italic: true)) }
      @blocks = blocks(entity)
      @header_w = SPOT_W + name_w + generic_w
      body_w = @blocks.max_of { |b| block_w(b) }
      @width = {@header_w, body_w}.max
      @height = header_h + @blocks.sum { |b| block_h(b) }
    end

    # Two compartments, fields then methods; or, with a separator in the body, one block
    # per separator in source order, the first under the header's plain line (14 S11).
    private def blocks(e : Entity) : Array(Block)
      unless e.separated?
        return [Block.new('_', nil, e.fields.map { |f| row(f) }), Block.new('_', nil, e.methods.map { |f| row(f) })]
      end
      out = [Block.new('_', nil, [] of Row)]
      e.body.each do |item|
        case item
        when Separator
          out << Block.new(item.mark, item.title.try { |t| text(t, MEMBERS, item.line_number) }, [] of Row)
        when Member
          out.last.rows << row(item)
        end
      end
      out
    end

    private def row(f : Member) : Row
      ps = text(f.text, MEMBERS, f.line_number).map(&.copy_with(underline: f.underline, italic: f.italic))
      Row.new(ps, f.visibility, f.method?)
    end

    # `\~` is a `~` written as itself; every other creole form is the reader's.
    private def text(s : String, place : String, at : Int32, size : Float64 = SIZE) : Array(Render::Creole::Piece)
      Render::Creole.pieces(s.gsub("\\~", "~"), size, place, at, tilde: true, plain_chars: true)
    end

    private def line_w(ps : Array(Render::Creole::Piece)) : Float64
      ps.sum { |p| Render::Creole.width(@m, p) }
    end

    private def line_h(ps : Array(Render::Creole::Piece)) : Float64
      Render::Creole.ascent(@m, ps) + Render::Creole.descent(@m, ps)
    end

    private def name_w : Float64
      line_w(@name) + 2 * NAME_PAD + (@entity.visibility ? ICON : 0.0)
    end

    # The generic parameters' width with both margins, 0 when there are none.
    private def generic_w : Float64
      @generic.try { |g| line_w(g) + 4 } || 0.0
    end

    def header_h : Float64
      {HEADER_H, line_h(@name) + 10, @generic.try { |g| line_h(g) + 4 } || 0.0}.max
    end

    private def block_w(b : Block) : Float64
      rows = b.rows.max_of? { |r| line_w(r.pieces) + 2 * MEMBER_X + (b.icons? ? ICON_COL : 0.0) } || 0.0
      {rows, b.title.try { |t| line_w(t) + TITLE_PAD } || 0.0}.max
    end

    private def block_h(b : Block) : Float64
      rows = b.rows.sum { |r| line_h(r.pieces) }
      b.title.try { |t| line_h(t) + rows + MEMBER_Y } || 2 * MEMBER_Y + rows
    end

    # Where the drawing reaches, for a page laid out by dot (formal-spec 14 S1, S12): the
    # box from 1 above and left of its corner to its far corner, and the generic box's
    # rect and text.
    def extent(x : Float64, y : Float64) : Array({Float64, Float64, Float64, Float64})
      out = [{x - 1, y - 1, x + @width, y + @height}]
      if g = @generic
        gx, gy, gw, gh = generic_rect(x, y, g)
        out << {gx - 1, gy - 1, gx + gw + 1, gy + gh + 1}
        Render::Creole.runs(g, gx + 1, gy + 1 + Render::Creole.ascent(@m, g), Render::Creole.descent(@m, g), @m).each do |t|
          out << {t.x, t.y - @m.line_height(t.size) + 1.5, t.x + t.width + 1, t.y + 1.5}
        end
      end
      out
    end

    # The generic box's rect: 1 inside its outer margin, standing out of the class's top
    # right corner by 4 (`HeaderLayout`, formal-spec 14 S12).
    private def generic_rect(x, y, g) : {Float64, Float64, Float64, Float64}
      {x + @width - generic_w + 4 + 1, y - 4 + 1, line_w(g) + 2, line_h(g) + 2}
    end

    # The box at `x`, `y`: its rect, the spot and its letter, the class's icon, the name,
    # the generic box, then each compartment or block, in 1.2026.10's order.
    def draw(items : Array(Render::DL::Prim), x : Float64, y : Float64) : Nil
      line = Render::DL::Stroke.new(LINE, BORDER)
      items << Render::DL::Rect.new(x, y, @width, @height, Render::DL::Paint.new(fill: FILL, stroke: line), CORNER, CORNER)
      # `HeaderLayout`: the header's spare width is shared out round the spot and the name.
      surplus = @width - @header_w
      h2 = {SPOT_W / 4, surplus * 0.1}.min
      h1 = (surplus - h2) / 2
      hh = header_h
      cx = x + h1 + 4 + SPOT_R
      cy = y + (hh - HEADER_H) / 2 + 5 + SPOT_R
      items << Render::DL::Ellipse.new(cx, cy, SPOT_R, SPOT_R, Render::DL::Paint.new(fill: SPOT, stroke: Render::DL::Stroke.new(LINE, 1.0)))
      segs = SPOT_C.map do |(op, args)|
        Render::DL::Segment.new(op, args.map_with_index { |v, i| v + (i.even? ? cx : cy) })
      end
      items << Render::DL::Path.new(segs, Render::DL::Paint.new(fill: INK))
      nh = line_h(@name)
      top = y + (hh - nh) / 2
      nx = x + SPOT_W + h1 + h2 + NAME_PAD
      if v = @entity.visibility
        icon(items, v, true, nx, top + ({CLASS_ICON_H, nh}.max - CLASS_ICON_H) / 2 + 4)
        nx += ICON
      end
      Render::Creole.runs(@name, nx, top + Render::Creole.ascent(@m, @name), Render::Creole.descent(@m, @name), @m).each do |t|
        Render::Draw.text(items, t, fill: INK)
      end
      if g = @generic
        gx, gy, gw, gh = generic_rect(x, y, g)
        items << Render::DL::Rect.new(gx, gy, gw, gh, Render::DL::Paint.new(fill: "#FFFFFF", stroke: Render::DL::Stroke.new(LINE, 1.0, [2.0, 2.0])))
        Render::Creole.runs(g, gx + 1, gy + 1 + Render::Creole.ascent(@m, g), Render::Creole.descent(@m, g), @m).each do |t|
          Render::Draw.text(items, t, fill: INK)
        end
      end
      at = y + hh
      @blocks.each do |b|
        if title = b.title
          th = line_h(title)
          ly = at + th / 2
          rows(items, b, x, ly + th / 2)
          tw = line_w(title)
          tx = x + (@width - tw) / 2
          separator(items, b.mark, x + 1, tx, ly)
          Render::Creole.runs(title, tx, ly - th / 2 - 0.5 + Render::Creole.ascent(@m, title), Render::Creole.descent(@m, title), @m).each do |t|
            Render::Draw.text(items, t, fill: INK)
          end
          separator(items, b.mark, tx + tw, x + @width - 1, ly)
        else
          separator(items, b.mark, x + 1, x + @width - 1, at)
          rows(items, b, x, at + MEMBER_Y)
        end
        at += block_h(b)
      end
    end

    # A block's rows from `ty` down, each with its icon when it has a visibility (14 S8).
    private def rows(items, b : Block, x : Float64, ty : Float64) : Nil
      tx = x + MEMBER_X + (b.icons? ? ICON_COL : 0.0)
      b.rows.each do |r|
        rh = line_h(r.pieces)
        r.visibility.try { |v| icon(items, v, r.method, x + MEMBER_X, ty + (rh - ICON) / 2 + 2) }
        Render::Creole.runs(r.pieces, tx, ty + Render::Creole.ascent(@m, r.pieces), Render::Creole.descent(@m, r.pieces), @m).each do |t|
          Render::Draw.text(items, t, fill: INK)
        end
        ty += rh
      end
    end

    # A separator's line from `x1` to `x2` at `y` (formal-spec 14 S11): `_` the plain 0.5
    # line, `-` 1 wide, `.` 1 wide dashed 1,2, `=` two lines 1 wide and 2 apart.
    private def separator(items, mark : Char, x1 : Float64, x2 : Float64, y : Float64) : Nil
      stroke = case mark
               when '_' then Render::DL::Stroke.new(LINE, BORDER)
               when '.' then Render::DL::Stroke.new(LINE, 1.0, [1.0, 2.0])
               else          Render::DL::Stroke.new(LINE, 1.0)
               end
      items << Render::DL::Line.new(x1, y, x2, y, Render::DL::Paint.new(stroke: stroke))
      items << Render::DL::Line.new(x1, y + 2, x2, y + 2, Render::DL::Paint.new(stroke: stroke)) if mark == '='
    end

    # A visibility icon in its 11-square block at `bx`, `by` (formal-spec 14 S8): a field's
    # unfilled, a method's filled.
    private def icon(items, v : Char, filled : Bool, bx : Float64, by : Float64) : Nil
      stroke, fill = ICONS[v]
      paint = Render::DL::Paint.new(fill: filled ? fill : "none", stroke: Render::DL::Stroke.new(stroke, 1.0))
      case v
      when '-' then items << Render::DL::Rect.new(bx + 2, by + 2, 6.0, 6.0, paint)
      when '+' then items << Render::DL::Ellipse.new(bx + 5, by + 5, 3.0, 3.0, paint)
      when '#' then items << Render::DL::Poly.new([{bx + 5, by}, {bx + 9, by + 4}, {bx + 5, by + 8}, {bx + 1, by + 4}], paint)
      else          items << Render::DL::Poly.new([{bx + 5, by + 1}, {bx + 1, by + 7}, {bx + 9, by + 7}], paint)
      end
    end
  end
end
