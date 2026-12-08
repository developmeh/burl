module PlantUML::Description
  # A plain component diagram's paints (plan 2290; 12 S32, S33), apart from
  # C4's, which draw.cr reads from the skinparams C4 writes.
  class Style
    # The font names a plain diagram measures (12 S44): the oracle's
    # fontconfig resolves Courier to its monospace, Hack, and has no Impact,
    # which it sets in the default sans. Each is written as named.
    PLAIN_FONTS = {"courier" => {"Courier", true}, "impact" => {"Impact", false}}

    # A plain component diagram's paints (12 S32, S33): 1.2026.10's
    # defaults, as no C4 library sets them. Measured skinparams (12 S36,
    # S44): `componentStyle` uml2 or rectangle, `BackgroundColor
    # transparent`, the component block's font, size and paints (and
    # `BackgroundColor<<s>>`, `BorderColor<<s>>`), the arrow's colour, font
    # colour and font name, the interface's paints, and `actorStyle` awesome
    # or hollow (12 S53). Any other is refused by name.
    def self.plain(d : Diagram) : Style
      rect, transparent = false, false
      arrow, arrow_font = "#181818", "#000000"
      s = new(d, Float64::INFINITY, 14.0, "", "", 13.0)
      d.elements.each do |el|
        next unless el.is_a?(Skinparam)
        key, value = el.normalized_key, el.value.strip
        paint = ->(what : String) { Render::Colour.parse(value, what, el.line_number) }
        case {key, value.downcase}
        when {"componentstyle", "uml2"}         then rect = false
        when {"componentstyle", "rectangle"}    then rect = true
        when {"backgroundcolor", "transparent"} then transparent = true
        when {"actorstyle", "awesome"}          then s.actor_figure = Actor::Figure::Awesome
        when {"actorstyle", "hollow"}           then s.actor_figure = Actor::Figure::Hollow
        else
          case key
          when "componentfontsize"
            s.component_size = value.to_f? || raise Render::Refused.new("skinparam #{el.key} #{value} in a component diagram", el.line_number)
          when "componentfontname"
            s.component_family = plain_font(el, value, "courier")
          when "componentbackgroundcolor"                  then s.component_fills[""] = paint.call("a component color")
          when "componentbordercolor"                      then s.component_borders[""] = paint.call("a component color")
          when /\Acomponentbackgroundcolor<<([^<>&]+)>>\z/ then s.component_fills[$1.strip] = paint.call("a component color")
          when /\Acomponentbordercolor<<([^<>&]+)>>\z/     then s.component_borders[$1.strip] = paint.call("a component color")
          when "arrowcolor"                                then arrow = paint.call("an arrow color")
          when "arrowfontcolor"                            then arrow_font = paint.call("an arrow color")
          when "arrowfontname"                             then s.arrow_family = plain_font(el, value, "impact")
          when "interfacebackgroundcolor"                  then s.interface_fill = paint.call("an interface color")
          when "interfacebordercolor"                      then s.interface_border = paint.call("an interface color")
          else
            raise Render::Refused.new("skinparam #{el.key} #{value} in a component diagram", el.line_number)
          end
        end
      end
      s.arrow = Render::Colour.parse(arrow, "an arrow color")
      s.arrow_font = Render::Colour.parse(arrow_font, "an arrow color")
      s.component_rect = rect
      s.transparent = transparent
      s
    end

    # The one font name measured for each key (12 S44).
    private def self.plain_font(el : Skinparam, value : String, only : String) : {String, Bool}
      (value.downcase == only ? PLAIN_FONTS[only]? : nil) || raise Render::Refused.new("skinparam #{el.key} #{value} in a component diagram", el.line_number)
    end

    def initialize(@d : Diagram, @wrap_width : Float64, @stereotype_size : Float64, @arrow : String, @arrow_font : String, @arrow_size : Float64)
    end

    setter arrow : String
    setter arrow_font : String

    # `componentStyle rectangle`: no icon, margins of 10 (12 S36).
    property? component_rect : Bool = false
    # `BackgroundColor transparent`: no page background (12 S36).
    property? transparent : Bool = false
    # `actorStyle`: every plain actor's figure but a business one (12 S53).
    property actor_figure : Actor::Figure = Actor::Figure::Stick
    # A plain component's name and stereotype size (12 S44).
    property component_size : Float64 = 14.0
    # A plain component's font as written, and whether it is measured as
    # the monospace (12 S44); nil for the default sans.
    property component_family : {String, Bool}? = nil
    # A plain component's fill and border, by stereotype, "" for the
    # unqualified key (12 S44).
    getter component_fills = {} of String => String
    getter component_borders = {} of String => String
    # A link label's font as written, measured as the sans (12 S44).
    property arrow_family : {String, Bool}? = nil
    property interface_fill : String = Render::InterfaceCircle::FILL
    property interface_border : String = Render::InterfaceCircle::LINE

    # Whether a component skinparam other than `componentStyle` is set,
    # which a composite's frame is unmeasured under (12 S44).
    def component_skinned? : Bool
      !@component_fills.empty? || !@component_borders.empty? || !@component_family.nil? || @component_size != 14.0
    end

    # A plain component's paint: a qualified key of its last stereotype
    # carrying one over the unqualified key, over the default (12 S44).
    def component_paint(stereos : Array(String)) : Paint
      pick = ->(h : Hash(String, String), default : String) do
        hits = stereos.compact_map { |t| h[t.downcase]? }.uniq!
        raise Render::Refused.new("a component two of whose stereotypes a skinparam colors") if hits.size > 1
        hits.first? || h[""]? || default
      end
      Paint.new(pick.call(@component_fills, "#F1F1F1"), pick.call(@component_borders, "#181818"), "#000000", "#000000", 2.5, nil, nil, BORDER)
    end
  end

  # A plain component's drawing, and the arrowheads every link draws
  # (12 S8, S33).
  module Draw
    # A plain component (12 S32; `USymbolComponent2.drawComponent2`): its
    # box with corners of 2.5, then the 15 x 10 icon and its two 4 x 2
    # tabs, all filled #F1F1F1 and stroked #181818 at 0.5 unless a
    # skinparam paints them (12 S44), then its name.
    COMPONENT_PAINT = Style::Paint.new("#F1F1F1", "#181818", "#000000", "#000000", 2.5, nil, nil, Style::BORDER)

    private def self.component(items : Array(Render::DL::Prim), image : EntityImage, x : Float64, y : Float64, p : Style::Paint) : Nil
      paint = Render::DL::Paint.new(fill: p.fill, stroke: Render::DL::Stroke.new(p.border, Style::BORDER))
      items << Render::DL::Rect.new(x, y, image.width, image.height, paint, 2.5, 2.5)
      # `componentStyle rectangle` draws the box alone (12 S36).
      icon(items, x + image.width, y, paint) unless image.rect?
      image.draw_text(items, x, y, p)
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
      node_shape(items, x, y, image.width, image.height, "#F1F1F1", Style::BORDER)
      image.draw_text(items, x, y, COMPONENT_PAINT)
    end

    # The node's polygon and its three lines, in `fill`, stroked #181818
    # `width` wide: an element's (12 S37), or a node body's frame (S45).
    private def self.node_shape(items : Array(Render::DL::Prim), x : Float64, y : Float64, w : Float64, h : Float64, fill : String, width : Float64) : Nil
      paint = Render::DL::Paint.new(fill: fill, stroke: Render::DL::Stroke.new("#181818", width))
      items << Render::DL::Poly.new([{x, y + 10}, {x + 10, y}, {x + w, y}, {x + w, y + h - 10}, {x + w - 10, y + h}, {x, y + h}, {x, y + 10}], paint)
      line = Render::DL::Paint.new(stroke: Render::DL::Stroke.new("#181818", width))
      items << Render::DL::Line.new(x + w - 10, y + 10, x + w, y, line)
      items << Render::DL::Line.new(x, y + 10, x + w - 10, y + 10, line)
      items << Render::DL::Line.new(x + w - 10, y + 10, x + w - 10, y + h, line)
    end

    # How much lower a uml2 composite's title sits than the rectangle
    # style's, under its icon (12 S35: 27.966 against 16.966).
    COMPOSITE_ICON_DROP = 11.0
    # How far left of its frame's middle a node body's name is centred
    # (12 S45: 26 of its title table's 60 on the left).
    NODE_TITLE_SHIFT = 4.0

    # A composite component's frame on dot's cluster box (12 S35): stroked
    # #181818 at 1, unfilled, corners of 2.5; the icon under uml2; then its
    # name, bold and centered.
    # A node body's frame is a node's shape, unfilled and 1 wide, its name
    # centred 4 left of the frame's middle (12 S45).
    private def self.composite(items : Array(Render::DL::Prim), pl : Plan, k : Int32, x : Float64, y : Float64, w : Float64, h : Float64, node : Bool) : Nil
      if node
        node_shape(items, x, y, w, h, "none", 1.0)
        pl.titles[k].runs(x - NODE_TITLE_SHIFT, y + COMPOSITE_ICON_DROP, w).each { |t| Render::Draw.text(items, t, fill: "#000000") }
        return
      end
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
    private def self.interface(items : Array(Render::DL::Prim), image : EntityImage, x : Float64, y : Float64, style : Style) : Nil
      Render::InterfaceCircle.draw(items, interface_name(image.entity), x, y, image.measure, "#000000", style.interface_fill, style.interface_border)
    end
  end
end

module PlantUML::Description
  module Draw
    # A plain diagram's element's extent, as `LimitFinder` takes it: a
    # component's box, as a rectangle's (12 S32); a node's polygon widened
    # by 10 each side and its `UEmpty(10, 10)` below (12 S37); an
    # interface's circle and name (12 S39).
    # A node's polygon widened by 10 each side, and its `UEmpty(10, 10)`
    # below (12 S37): an element's, or a node body's frame (S45).
    def self.node_extent(x : Float64, y : Float64, w : Float64, h : Float64) : Array({Float64, Float64, Float64, Float64})
      [{x - 10, y, x + w + 10, y + h}, {x, y + h, x + 10, y + h + 10}]
    end

    # A folder's outline is a path; a database reaches 10 past its box,
    # right and below (12 S49).
    def self.plain_extent(img : EntityImage, x : Float64, y : Float64, m : Render::TextMeasure) : Array({Float64, Float64, Float64, Float64})
      case img.entity.shape
      when "interface" then Render::InterfaceCircle.extent(interface_name(img.entity), x, y, m)
      when "node"      then node_extent(x, y, img.width, img.height)
      when "file"      then [{x, y, x + img.width, y + img.height}]
      when "folder"    then [{x, y, x + img.width, y + img.height}]
      when "database"  then shape_extent("database", x, y, img.width, img.height)
      when "cloud"     then [Cloud.extent(x, y, img.width, img.height)]
      when "actor"     then Actor.extent(img, x, y, m)
      when "usecase"   then [{x, y, x + img.width - 1, y + img.height - 1}]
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

module PlantUML::Description
  module Draw
    FILE_FOLD   = 10.0
    FILE_CORNER =  2.5

    # A file (12 S45; `USymbolFile`): its outline, corners of 2.5 but the
    # folded one, then the fold, both filled #F1F1F1 and stroked #181818 at
    # 0.5; then its name.
    private def self.file(items : Array(Render::DL::Prim), image : EntityImage, x : Float64, y : Float64) : Nil
      w, h, c, f = image.width, image.height, FILE_CORNER, FILE_FOLD
      paint = Render::DL::Paint.new(fill: "#F1F1F1", stroke: Render::DL::Stroke.new("#181818", Style::BORDER))
      arc = ->(ex : Float64, ey : Float64) { Render::DL::Segment.new('A', [c, c, 0.0, 0.0, 0.0, ex, ey]) }
      outline = [
        Render::DL::Segment.new('M', [x, y + c]), Render::DL::Segment.new('L', [x, y + h - c]), arc.call(x + c, y + h),
        Render::DL::Segment.new('L', [x + w - c, y + h]), arc.call(x + w, y + h - c),
        Render::DL::Segment.new('L', [x + w, y + f]), Render::DL::Segment.new('L', [x + w - f, y]),
        Render::DL::Segment.new('L', [x + c, y]), arc.call(x, y + c),
      ]
      items << Render::DL::Path.new(outline, paint)
      fold = [
        Render::DL::Segment.new('M', [x + w - f, y]), Render::DL::Segment.new('L', [x + w - f, y + f - c]),
        arc.call(x + w - f + c, y + f), Render::DL::Segment.new('L', [x + w, y + f]),
      ]
      items << Render::DL::Path.new(fold, paint)
      image.draw_text(items, x, y, COMPONENT_PAINT)
    end
  end
end

module PlantUML::Description
  module Draw
    # A card (12 S46; `USymbolCard`): a rect with corners of 2.5, filled
    # #F1F1F1 and stroked #181818 at 0.5, then its name.
    private def self.card(items : Array(Render::DL::Prim), image : EntityImage, x : Float64, y : Float64) : Nil
      paint = Render::DL::Paint.new(fill: "#F1F1F1", stroke: Render::DL::Stroke.new("#181818", Style::BORDER))
      items << Render::DL::Rect.new(x, y, image.width, image.height, paint, FILE_CORNER, FILE_CORNER)
      image.draw_text(items, x, y, COMPONENT_PAINT)
    end

    # A use case (12 S52, S54; `USymbolUsecase`): its ellipse, filling its
    # box, filled #F1F1F1 and stroked #181818 at 0.5 unless its own color
    # says otherwise, then its label, then a business use case's line.
    private def self.usecase(items : Array(Render::DL::Prim), image : EntityImage, x : Float64, y : Float64) : Nil
      p = ElementColor.paint(image.entity.color, COMPONENT_PAINT, image.entity.line_number)
      stroke = Render::DL::Stroke.new(p.border, p.width, p.dash)
      rx, ry = image.width / 2, image.height / 2
      items << Render::DL::Ellipse.new(x + rx, y + ry, rx, ry, Render::DL::Paint.new(fill: p.fill, stroke: stroke))
      image.draw_text(items, x, y, p)
      return unless image.business?
      p1, p2 = Usecase.slash(image.width, image.height)
      x1, y1 = p1
      x2, y2 = p2
      items << Render::DL::Line.new(x + x1, y + y1, x + x2, y + y2, Render::DL::Paint.new(stroke: stroke))
    end

    # The tab's top corner, its slope's run, and how far it reaches past
    # the name, each side of it (12 S46).
    PACKAGE_TAB_CORNER = 3.75
    PACKAGE_TAB_SLOPE  =  7.0
    PACKAGE_TAB_ROOM   =  6.0
    PACKAGE_NAME_IN    =  4.0
    PACKAGE_STROKE     =  1.5

    # A package's folder on dot's cluster box (12 S46): its outline, the
    # line under its tab, then its name, bold, 4 in.
    private def self.package(items : Array(Render::DL::Prim), pl : Plan, k : Int32, x : Float64, y : Float64, w : Float64, h : Float64) : Nil
      title = pl.titles[k]
      t = title.block + PACKAGE_TAB_ROOM
      th = title.text_height + PACKAGE_TAB_ROOM
      folder(items, x, y, w, h, t, th, Render::DL::Paint.new(fill: "none", stroke: Render::DL::Stroke.new("#000000", PACKAGE_STROKE)))
      title.left_runs(x + PACKAGE_NAME_IN, y).each { |tr| Render::Draw.text(items, tr, fill: "#000000") }
    end

    # The jar's folder (`USymbolFolder`, corners of 2.5): the outline with
    # a tab `t` wide and `th` high, then the line under the tab, both in
    # `paint` (12 S46, S49).
    private def self.folder(items : Array(Render::DL::Prim), x : Float64, y : Float64, w : Float64, h : Float64,
                            t : Float64, th : Float64, paint : Render::DL::Paint) : Nil
      c, r = FILE_CORNER, PACKAGE_TAB_CORNER
      arc = ->(rad : Float64, ex : Float64, ey : Float64) { Render::DL::Segment.new('A', [rad, rad, 0.0, 0.0, 1.0, ex, ey]) }
      line = ->(ex : Float64, ey : Float64) { Render::DL::Segment.new('L', [ex, ey]) }
      outline = [
        Render::DL::Segment.new('M', [x + c, y]), line.call(x + t - c, y), arc.call(r, x + t, y + c),
        line.call(x + t + PACKAGE_TAB_SLOPE, y + th), line.call(x + w - c, y + th), arc.call(c, x + w, y + th + c),
        line.call(x + w, y + h - c), arc.call(c, x + w - c, y + h), line.call(x + c, y + h), arc.call(c, x, y + h - c),
        line.call(x, y + c), arc.call(c, x + c, y),
      ]
      items << Render::DL::Path.new(outline, paint)
      items << Render::DL::Line.new(x, y + th, x + t + PACKAGE_TAB_SLOPE, y + th, Render::DL::Paint.new(stroke: paint.stroke))
    end
  end
end
