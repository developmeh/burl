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
    PLACE    = "class's name"
    MEMBERS  = "class's member"

    getter entity : Entity
    getter width : Float64
    getter height : Float64
    getter header_w : Float64
    @name : Array(Render::Creole::Piece)
    @fields : Array(Array(Render::Creole::Piece))
    @methods : Array(Array(Render::Creole::Piece))

    def initialize(@entity, @m : Render::TextMeasure)
      @name = text(entity.label, PLACE, entity.line_number)
      @fields = entity.fields.map { |f| text(f.text, MEMBERS, f.line_number) }
      @methods = entity.methods.map { |f| text(f.text, MEMBERS, f.line_number) }
      name_w = line_w(@name) + 2 * NAME_PAD
      @header_w = SPOT_W + name_w
      body_w = (@fields + @methods).max_of? { |ps| line_w(ps) + 2 * MEMBER_X } || 0.0
      @width = {@header_w, body_w}.max
      @height = header_h + compartment_h(@fields) + compartment_h(@methods)
    end

    # `\~` is a `~` written as itself; every other creole form is the reader's.
    private def text(s : String, place : String, at : Int32) : Array(Render::Creole::Piece)
      Render::Creole.pieces(s.gsub("\\~", "~"), SIZE, place, at, tilde: true, plain_chars: true)
    end

    private def line_w(ps : Array(Render::Creole::Piece)) : Float64
      ps.sum { |p| Render::Creole.width(@m, p) }
    end

    private def line_h(ps : Array(Render::Creole::Piece)) : Float64
      Render::Creole.ascent(@m, ps) + Render::Creole.descent(@m, ps)
    end

    def header_h : Float64
      {HEADER_H, line_h(@name) + 10}.max
    end

    private def compartment_h(lines : Array(Array(Render::Creole::Piece))) : Float64
      2 * MEMBER_Y + lines.sum { |ps| line_h(ps) }
    end

    # The box at `x`, `y`: its rect, the spot and its letter, the name, each
    # compartment's line and its members, in 1.2026.10's order.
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
      Render::Creole.runs(@name, x + SPOT_W + h1 + h2 + NAME_PAD, top + Render::Creole.ascent(@m, @name), Render::Creole.descent(@m, @name), @m).each do |t|
        Render::Draw.text(items, t, fill: INK)
      end
      at = y + hh
      {@fields, @methods}.each do |lines|
        items << Render::DL::Line.new(x + 1, at, x + @width - 1, at, Render::DL::Paint.new(stroke: line))
        ty = at + MEMBER_Y
        lines.each do |ps|
          Render::Creole.runs(ps, x + MEMBER_X, ty + Render::Creole.ascent(@m, ps), Render::Creole.descent(@m, ps), @m).each do |t|
            Render::Draw.text(items, t, fill: INK)
          end
          ty += line_h(ps)
        end
        at += compartment_h(lines)
      end
    end
  end
end
