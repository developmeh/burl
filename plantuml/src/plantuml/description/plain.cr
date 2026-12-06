module PlantUML::Description
  # A plain component diagram's paints (plan 2290; 12 S32, S33), apart from
  # C4's, which draw.cr reads from the skinparams C4 writes.
  class Style
    # A plain component diagram's paints (12 S32, S33): 1.2026.10's
    # defaults, as no C4 library sets them. Any skinparam in one is
    # unmeasured (plan 2290 P1c), and refused by name.
    def self.plain(d : Diagram) : Style
      d.elements.each do |el|
        raise Render::Refused.new("skinparam #{el.key} in a component diagram", el.line_number) if el.is_a?(Skinparam)
      end
      new(d, Float64::INFINITY, 14.0, Render::Colour.parse("#181818", "an arrow colour"), Render::Colour.parse("#000000", "an arrow colour"), 13.0)
    end

    def initialize(@d : Diagram, @wrap_width : Float64, @stereotype_size : Float64, @arrow : String, @arrow_font : String, @arrow_size : Float64)
    end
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
      w = image.width
      items << Render::DL::Rect.new(x, y, w, image.height, paint, 2.5, 2.5)
      items << Render::DL::Rect.new(x + w - 20, y + 5, 15.0, 10.0, paint)
      items << Render::DL::Rect.new(x + w - 22, y + 7, 4.0, 2.0, paint)
      items << Render::DL::Rect.new(x + w - 22, y + 11, 4.0, 2.0, paint)
      image.draw_text(items, x, y, COMPONENT_PAINT)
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
