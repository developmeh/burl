module PlantUML::Description
  # A plain component diagram's paints (plan 2290; 12 S32, S33), apart from
  # C4's, which draw.cr reads from the skinparams C4 writes.
  class Style
    # A plain component diagram's paints (12 S32, S33): 1.2026.10's
    # defaults, as no C4 library sets them. Two skinparams are measured
    # (12 S36): `componentStyle` uml2 or rectangle, and `BackgroundColor
    # transparent`. Any other is refused by name.
    def self.plain(d : Diagram) : Style
      rect, transparent = false, false
      d.elements.each do |el|
        next unless el.is_a?(Skinparam)
        case {el.normalized_key, el.value.strip.downcase}
        when {"componentstyle", "uml2"}         then rect = false
        when {"componentstyle", "rectangle"}    then rect = true
        when {"backgroundcolor", "transparent"} then transparent = true
        else
          raise Render::Refused.new("skinparam #{el.key} #{el.value.strip} in a component diagram", el.line_number)
        end
      end
      s = new(d, Float64::INFINITY, 14.0, Render::Colour.parse("#181818", "an arrow colour"), Render::Colour.parse("#000000", "an arrow colour"), 13.0)
      s.component_rect = rect
      s.transparent = transparent
      s
    end

    def initialize(@d : Diagram, @wrap_width : Float64, @stereotype_size : Float64, @arrow : String, @arrow_font : String, @arrow_size : Float64)
    end

    # `componentStyle rectangle`: no icon, margins of 10 (12 S36).
    property? component_rect : Bool = false
    # `BackgroundColor transparent`: no page background (12 S36).
    property? transparent : Bool = false
  end

  # A plain component's drawing, and the arrowheads every link draws
  # (12 S8, S33).
  module Draw
    # A plain component (12 S32; `USymbolComponent2.drawComponent2`): its
    # box with corners of 2.5, then the 15 x 10 icon and its two 4 x 2
    # tabs, all filled #F1F1F1 and stroked #181818 at 0.5, then its name.
    COMPONENT_PAINT = Style::Paint.new("#F1F1F1", "#181818", "#000000", "#000000", 2.5, nil, nil, Style::BORDER)

    private def self.component(items : Array(Render::DL::Prim), image : EntityImage, x : Float64, y : Float64) : Nil
      paint = Render::DL::Paint.new(fill: "#F1F1F1", stroke: Render::DL::Stroke.new("#181818", Style::BORDER))
      items << Render::DL::Rect.new(x, y, image.width, image.height, paint, 2.5, 2.5)
      # `componentStyle rectangle` draws the box alone (12 S36).
      icon(items, x + image.width, y, paint) unless image.rect?
      image.draw_text(items, x, y, COMPONENT_PAINT)
    end

    # The component icon at the top right of a box whose right edge is
    # `right`: a 15 x 10 rect and two 4 x 2 tabs (12 S32).
    private def self.icon(items : Array(Render::DL::Prim), right : Float64, y : Float64, paint : Render::DL::Paint) : Nil
      items << Render::DL::Rect.new(right - 20, y + 5, 15.0, 10.0, paint)
      items << Render::DL::Rect.new(right - 22, y + 7, 4.0, 2.0, paint)
      items << Render::DL::Rect.new(right - 22, y + 11, 4.0, 2.0, paint)
    end

    # A node (12 S37; `USymbolNode.drawNode`): its polygon, cut 10 at the
    # top left and the bottom right, then the top's back edge, the top's
    # front edge and the side's, all stroked #181818 at 0.5; then its name.
    private def self.node(items : Array(Render::DL::Prim), image : EntityImage, x : Float64, y : Float64) : Nil
      w, h = image.width, image.height
      paint = Render::DL::Paint.new(fill: "#F1F1F1", stroke: Render::DL::Stroke.new("#181818", Style::BORDER))
      items << Render::DL::Poly.new([{x, y + 10}, {x + 10, y}, {x + w, y}, {x + w, y + h - 10}, {x + w - 10, y + h}, {x, y + h}, {x, y + 10}], paint)
      line = Render::DL::Paint.new(stroke: Render::DL::Stroke.new("#181818", Style::BORDER))
      items << Render::DL::Line.new(x + w - 10, y + 10, x + w, y, line)
      items << Render::DL::Line.new(x, y + 10, x + w - 10, y + 10, line)
      items << Render::DL::Line.new(x + w - 10, y + 10, x + w - 10, y + h, line)
      image.draw_text(items, x, y, COMPONENT_PAINT)
    end

    # How much lower a uml2 composite's title sits than the rectangle
    # style's, under its icon (12 S35: 27.966 against 16.966).
    COMPOSITE_ICON_DROP = 11.0

    # A composite component's frame on dot's cluster box (12 S35): stroked
    # #181818 at 1, unfilled, corners of 2.5; the icon under uml2; then its
    # name, bold and centered.
    private def self.composite(items : Array(Render::DL::Prim), pl : Plan, k : Int32, x : Float64, y : Float64, w : Float64, h : Float64) : Nil
      paint = Render::DL::Paint.new(fill: "none", stroke: Render::DL::Stroke.new("#181818", 1.0))
      items << Render::DL::Rect.new(x, y, w, h, paint, 2.5, 2.5)
      uml2 = !pl.style.component_rect?
      icon(items, x + w, y, paint) if uml2
      pl.titles[k].runs(x, y + (uml2 ? COMPOSITE_ICON_DROP : 0.0), w).each { |t| Render::Draw.text(items, t, fill: "#000000") }
    end

    # The path's end tangent, unit length: from its last control point to
    # its end (the one before, if those two meet).
    private def self.tangent(ps : Array(Point)) : Point
      e = ps[-1]
      c = ps[-2][0] == e[0] && ps[-2][1] == e[1] ? ps[-3] : ps[-2]
      vx, vy = e[0] - c[0], e[1] - c[1]
      len = Math.sqrt(vx * vx + vy * vy)
      raise Render::Refused.new("a Graphviz path with no direction at its end") if len == 0
      {vx / len, vy / len}
    end

    # The arrowhead at the path's end (`ARROW_TRIANGLE`): its tip on the
    # end, its back `HEAD_LENGTH` along the tangent, `HEAD_HALF` either
    # side. A plain link's head (12 S33) is `PLAIN_LENGTH` long and
    # `PLAIN_HALF` either side, with a notch `PLAIN_NOTCH` back from its
    # tip. The polygon's points, closed on the tip.
    def self.head(ps : Array(Point), plain : Bool = false) : Array(Point)
      tip = ps[-1]
      c, s = tangent(ps)
      len, half = plain ? {PLAIN_LENGTH, PLAIN_HALF} : {HEAD_LENGTH, HEAD_HALF}
      back = {tip[0] - len * c, tip[1] - len * s}
      a = {back[0] + half * s, back[1] - half * c}
      b = {back[0] - half * s, back[1] + half * c}
      return [tip, a, b, tip] unless plain
      [tip, a, {tip[0] - PLAIN_NOTCH * c, tip[1] - PLAIN_NOTCH * s}, b, tip]
    end

    # The path pulled back `HEAD_LENGTH` at its head (`PLAIN_NOTCH` for a
    # plain link's): its last control point and its end both moved back
    # along the end tangent (12 S8; measured on c4-ctx1 to ctx7, every
    # other point dot's).
    def self.trim(ps : Array(Point), plain : Bool = false) : Array(Point)
      c, s = tangent(ps)
      by = plain ? PLAIN_NOTCH : HEAD_LENGTH
      out = ps.dup
      {-2, -1}.each { |i| out[i] = {ps[i][0] - by * c, ps[i][1] - by * s} }
      out
    end
  end
end

module PlantUML::Description
  module Draw
    # An interface's name, as the circle draws it below its node (12 S39).
    def self.interface_name(e : Entity) : Array(Render::Creole::Piece)
      Render::Creole.pieces(e.label, EntityImage::SIZE, "interface's name", e.line_number, plain_chars: true)
    end

    # An interface's shield (12 S39; `EntityImageDescription.getShield`): none
    # when another element is joined to it by two links or a visible link of
    # length 1 touches it; otherwise the name's overhang either side and its
    # height above and below.
    def self.interface_shield(g : Graph, e : Entity, m : Render::TextMeasure) : {Float64, Float64, Float64, Float64}?
      mine = g.links.select { |l| {l.from, l.to}.includes?(e.alias) }
      others = mine.map { |l| l.from == e.alias ? l.to : l.from }
      return nil if others.uniq.size < others.size
      return nil if mine.any? { |l| arrow(l)[1] == 1 && !l.hidden }
      name = interface_name(e)
      Render::InterfaceCircle.shield(name.sum { |p| Render::Creole.width(m, p) }, Render::Creole.ascent(m, name) + Render::Creole.descent(m, name))
    end

    # An interface: the circle shared with the class path, and its name.
    private def self.interface(items : Array(Render::DL::Prim), image : EntityImage, x : Float64, y : Float64) : Nil
      Render::InterfaceCircle.draw(items, interface_name(image.entity), x, y, image.measure, "#000000")
    end
  end
end

module PlantUML::Description
  module Draw
    # A plain diagram's element's extent, as `LimitFinder` takes it: a
    # component's box, as a rectangle's (12 S32); a node's polygon widened
    # by 10 each side and its `UEmpty(10, 10)` below (12 S37); an
    # interface's circle and name (12 S39).
    def self.plain_extent(img : EntityImage, x : Float64, y : Float64, m : Render::TextMeasure) : Array({Float64, Float64, Float64, Float64})
      case img.entity.shape
      when "interface" then Render::InterfaceCircle.extent(interface_name(img.entity), x, y, m)
      when "node"      then [{x - 10, y, x + img.width + 10, y + img.height}, {x, y + img.height, x + 10, y + img.height + 10}]
      else                  shape_extent("rectangle", x, y, img.width, img.height)
      end
    end
  end
end

module PlantUML::Description
  module Draw
    # A link's paint and the colours its path is drawn in, once each: a
    # plain link's own style over the skin's (12 S41). Its head takes the
    # first colour.
    def self.link_paint(style : Style, l : Link) : {Style::LinkPaint, Array(String)}
      lp = style.link(l)
      return {lp, [lp.colour]} unless p = l.paint
      colours = p.colours.empty? ? [lp.colour] : p.colours
      {Style::LinkPaint.new(colours.first, p.text || lp.text, p.dash || lp.dash, p.width || lp.width), colours}
    end

    # A dot path as cubic pieces, moved `d` right and down: a link drawn
    # in its k-th colour is moved 2k (12 S41).
    def self.cubic(ps : Array(Point), d : Float64, line : Int32) : Array(Render::DL::Segment)
      segs = [Render::DL::Segment.new('M', [ps[0][0] + d, ps[0][1] + d])]
      ps[1..].each_slice(3) do |c|
        raise Render::Refused.new("a Graphviz path that is not cubic", line) unless c.size == 3
        segs << Render::DL::Segment.new('C', c.flat_map { |(x, y)| [x + d, y + d] })
      end
      segs
    end
  end
end
