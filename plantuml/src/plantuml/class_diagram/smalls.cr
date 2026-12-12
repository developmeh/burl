module PlantUML::ClassDiagram
  # A class page's small elements (formal-spec 14 S28-S30; plan 2216 C9): a circle
  # (`() a`, drawn as the description subset's interface, `EntityImageDescription` with
  # `USymbolInterface`), a diamond (`<> d`, `EntityImageAssociation`), a lollipop
  # (`EntityImageLollipopInterface`) and an association class's point
  # (`EntityImageAssociationPoint`).
  module Smalls
    KINDS = {"circle", "diamond", "lollipop", "point"}
    FILL  = "#F1F1F1"
    # Each kind's node: its size and dot's shape. A circle's node is a rect.
    SIZES  = {"circle" => 18.0, "diamond" => 24.0, "lollipop" => 10.0, "point" => 4.0}
    SHAPES = {"circle" => Description::Dot::Shape::Rect, "diamond" => Description::Dot::Shape::Diamond,
              "lollipop" => Description::Dot::Shape::Circle, "point" => Description::Dot::Shape::Circle}
    # A circle's name is 8 below its node (`EntityImageDescription.drawU`'s `space`), a
    # lollipop's right under it.
    NAME_GAP = {"circle" => 8.0, "lollipop" => 0.0}

    def self.small?(e : Entity) : Bool
      KINDS.includes?(e.kind)
    end

    # The name under a circle or lollipop, centred on its node; none for the others.
    def self.name(e : Entity, at : Int32) : Array(Render::Creole::Piece)
      return [] of Render::Creole::Piece unless NAME_GAP.has_key?(e.kind)
      Render::Creole.pieces(e.label, Box::SIZE, "class diagram's #{e.kind}", at, plain_chars: true)
    end

    def self.draw(items : Array(Render::DL::Prim), e : Entity, name : Array(Render::Creole::Piece), x : Float64, y : Float64,
                  m : Render::TextMeasure) : Nil
      # A circle is the description path's interface too: one shared drawing (12 S39).
      return Render::InterfaceCircle.draw(items, name, x, y, m, INK) if e.kind == "circle"
      s = SIZES[e.kind]
      case e.kind
      when "lollipop"
        items << Render::DL::Ellipse.new(x + s / 2, y + s / 2, s / 2, s / 2, Render::DL::Paint.new(fill: FILL, stroke: Render::DL::Stroke.new(LINE, 1.5)))
      when "point"
        items << Render::DL::Ellipse.new(x + s / 2, y + s / 2, s / 2, s / 2, Render::DL::Paint.new(fill: LINE, stroke: Render::DL::Stroke.new(LINE, 1.0)))
      else
        h = s / 2
        pts = [{x + h, y}, {x + s, y + h}, {x + h, y + s}, {x, y + h}, {x + h, y}]
        items << Render::DL::Poly.new(pts, Render::DL::Paint.new(fill: FILL, stroke: Render::DL::Stroke.new(LINE, 0.5)))
      end
      runs(name, e, x, y, m).each { |t| Render::Draw.text(items, t, fill: INK) }
    end

    private def self.runs(name : Array(Render::Creole::Piece), e : Entity, x : Float64, y : Float64, m : Render::TextMeasure) : Array(Render::TextRun)
      return [] of Render::TextRun if name.empty?
      s = SIZES[e.kind]
      w = name.sum { |p| Render::Creole.width(m, p) }
      top = y + s + NAME_GAP[e.kind]
      Render::Creole.runs(name, x + (s - w) / 2, top + Render::Creole.ascent(m, name), Render::Creole.descent(m, name), m)
    end

    # The page a circle's name asks for when the circle is drawn alone at `x`, `y`
    # (formal-spec 14 S4): `SvgGraphics.ensureVisible` at the end of each run's
    # baseline, `(int)(x + textLength + 1)` by `(int)(y + 1)`. Nil for the others: a
    # diamond has no name, and a lollipop or a point is never alone.
    def self.reach(e : Entity, name : Array(Render::Creole::Piece), x : Float64, y : Float64, m : Render::TextMeasure) : {Int32, Int32}?
      return nil unless e.kind == "circle"
      runs = Render::InterfaceCircle.runs(name, x, y, m)
      {runs.max_of { |t| (t.x + t.width + 1).to_i }, runs.max_of { |t| (t.y + 1).to_i }} unless runs.empty?
    end

    # Where it reaches (`LimitFinder`): its shape, and its name's text.
    def self.extent(e : Entity, name : Array(Render::Creole::Piece), x : Float64, y : Float64, m : Render::TextMeasure) : Array({Float64, Float64, Float64, Float64})
      return Render::InterfaceCircle.extent(name, x, y, m) if e.kind == "circle"
      s = SIZES[e.kind]
      out = if e.kind == "diamond"
              [{x - 10, y, x + s + 10, y + s}]
            else
              [{x, y, x + s - 1, y + s - 1}]
            end
      # Drawn through `UGraphicStencil`, it reaches its own width (c8b-w01).
      runs(name, e, x, y, m).each { |t| out << {t.x, t.y - m.line_height(t.size) + 1.5, t.x + t.width, t.y + 1.5} }
      out
    end
  end
end

module PlantUML::ClassDiagram
  module Draw
    # The members links end on, by class (14 S27).
    def self.ports(links : Array(Link)) : Hash(String, Array(String))
      out = {} of String => Array(String)
      links.each do |l|
        l.port1.try { |p| (out[l.from] ||= [] of String) << p }
        l.port2.try { |p| (out[l.to] ||= [] of String) << p }
      end
      out
    end

    # A member's port id on dot's edge (`Ports.encodePortNameToId`).
    def self.port(member : String?) : String?
      member.try { |p| "p#{Digest::MD5.hexdigest(p)}" }
    end
  end
end

module PlantUML::ClassDiagram
  module Draw
    # A circle's shield (`EntityImageDescription.getShield`, 14 S28): none when another
    # element is joined to it by two links or a visible link of length 1 reaches it;
    # otherwise its name's width less the circle's 18 (at least 1), halved, each side, and
    # its name's height (at least 1) above and below, as Java float sums (c8b-w01).
    def self.circle_shields(g : Graph, boxes : Array(Box), m : Render::TextMeasure) : Hash(String, Sides)
      out = {} of String => Sides
      g.entities.each_with_index do |e, i|
        next unless e.kind == "circle"
        mine = g.links.select { |l| {l.from, l.to}.includes?(e.name) }
        others = mine.map { |l| l.from == e.name ? l.to : l.from }
        next if others.uniq.size < others.size
        next if mine.any? { |l| arrow(l)[1] == 1 && !l.invisible }
        name = boxes[i].name_pieces
        w = name.sum { |p| Render::Creole.width(m, p) }
        h = (Render::Creole.ascent(m, name) + Render::Creole.descent(m, name)).to_f32.to_f64
        x = {w - Smalls::SIZES["circle"], 1.0}.max / 2
        y = {h, 1.0}.max
        out[e.name] = {x, x, y, y}
      end
      out
    end
  end
end

module PlantUML::ClassDiagram
  module Draw
    # Each class as dot's node: its box's size, its together block, shield and package,
    # its kind's shape (14 S28-S30) and its members' ports (S27).
    def self.dot_nodes(g : Graph, boxes : Array(Box), links : Array(Link), ids : Hash(String, Int32),
                       group_ids : Hash(String, Int32), shields : Hash(String, Sides), grown : Set(String) = Set(String).new) : Array(Description::Dot::Node)
      ported = ports(links)
      g.entities.map_with_index do |e, i|
        # A class with grouped extensions is laid out with a margin round its box (14 S36).
        pad = grown.includes?(e.name) ? 2 * Inherit::BORDER : 0.0
        if pad > 0 && (shields[e.name]? || ported[e.name]?)
          raise Render::Refused.new("a class with grouped extensions and a shield or ports", e.line_number)
        end
        Description::Dot::Node.new(ids[e.name], boxes[i].width + pad, boxes[i].height + pad, together: e.together, shield: shields[e.name]?,
          cluster: e.group.try { |k| group_ids[k] }, shape: Smalls::SHAPES[e.kind]? || Description::Dot::Shape::Rect,
          ports: ported[e.name]?.try { |ms| boxes[i].port_rows(ms) })
      end
    end
  end
end
