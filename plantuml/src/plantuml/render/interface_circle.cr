module PlantUML::Render
  # The jar's interface circle (`EntityImageDescription` with `USymbolInterface`),
  # shared by the class path's `() a` (formal-spec 14 S28) and the description
  # path's interfaces (12 S39): an 18 x 18 node, a circle of radius 8 about its
  # middle, filled #F1F1F1 and stroked #181818 at 0.5, and its name centred on the
  # node, its top 8 below it (`EntityImageDescription.drawU`'s `space`).
  module InterfaceCircle
    SIZE     = 18.0
    RADIUS   =  8.0
    NAME_GAP =  8.0
    FILL     = "#F1F1F1"
    LINE     = "#181818"

    # The circle, then its name's runs in `ink`, for the node whose top-left is `x`, `y`.
    def self.draw(items : Array(DL::Prim), name : Array(Creole::Piece), x : Float64, y : Float64,
                  m : TextMeasure, ink : String, fill : String = FILL, line : String = LINE) : Nil
      items << DL::Ellipse.new(x + SIZE / 2, y + SIZE / 2, RADIUS, RADIUS, DL::Paint.new(fill: fill, stroke: DL::Stroke.new(line, 0.5)))
      runs(name, x, y, m).each { |t| Draw.text(items, t, fill: ink) }
    end

    # The name's runs, centred on the node, its top `NAME_GAP` below it.
    def self.runs(name : Array(Creole::Piece), x : Float64, y : Float64, m : TextMeasure) : Array(TextRun)
      return [] of TextRun if name.empty?
      w = name.sum { |p| Creole.width(m, p) }
      top = y + SIZE + NAME_GAP
      Creole.runs(name, x + (SIZE - w) / 2, top + Creole.ascent(m, name), Creole.descent(m, name), m)
    end

    # Where it reaches (`LimitFinder`): the circle to its centre +- 8, less 1 at
    # the far side, and its name's text, which, drawn through `UGraphicStencil`,
    # reaches its own width and no further (14 S28, c8b-w01).
    def self.extent(name : Array(Creole::Piece), x : Float64, y : Float64, m : TextMeasure) : Array({Float64, Float64, Float64, Float64})
      c = SIZE / 2
      out = [{x + c - RADIUS, y + c - RADIUS, x + c + RADIUS - 1, y + c + RADIUS - 1}]
      runs(name, x, y, m).each { |t| out << {t.x, t.y - m.line_height(t.size) + 1.5, t.x + t.width, t.y + 1.5} }
      out
    end

    # The shield's margins, left, right, top and bottom, for a name `w` wide and `h`
    # tall (`EntityImageDescription.getShield`, a00eddaf): the name's overhang past
    # the node, at least 1 in all, split either side, and its height above and below.
    def self.shield(w : Float64, h : Float64) : {Float64, Float64, Float64, Float64}
      supp = {w - SIZE, 1.0}.max
      y = {h, 1.0}.max
      {supp / 2, supp / 2, y, y}
    end
  end
end
