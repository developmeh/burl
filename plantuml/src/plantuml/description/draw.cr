module PlantUML::Description
  # What the description subset paints, read from the skinparams C4 writes
  # (formal-spec 12 S6). Every key C4_Context writes is known (`KNOWN`).
  # The ones that reach a drawn element are read, and a value this does
  # not draw is refused by name. A key outside `KNOWN` is refused too,
  # rather than drawn as if absent.
  class Style
    ELEMENTS = %w(actor database queue participant person sequencebox package rectangle)
    PROPS    = %w(backgroundcolor bordercolor borderstyle fontcolor stereotypefontcolor stereotypefontsize
      roundcorner diagonalcorner fontstyle style)
    ROOT = %w(arrowcolor arrowfontcolor arrowfontsize defaulttextalignment legendbackgroundcolor legendbordercolor
      legendfontcolor maxmessagesize wrapwidth)
    KNOWN = /\A(?:(?:#{ELEMENTS.join('|')})(?:#{PROPS.join('|')})|#{ROOT.join('|')})(?:<<[^<>]*>>)?\z/

    # A rectangle's border width, which C4 does not set: 1.2026.8's
    # default for a description rectangle (12 T1).
    BORDER = 0.5

    getter stereotype_size : Float64
    getter wrap_width : Float64
    getter arrow : String
    getter arrow_font : String
    getter arrow_size : Float64

    def initialize(@d : Diagram)
      skinparams.each do |el|
        raise Render::Refused.new("skinparam #{el.key} in a description diagram", el.line_number) unless KNOWN.matches?(el.normalized_key)
      end
      if (a = last("defaulttextalignment")) && a.value.strip.downcase != "center"
        raise Render::Refused.new("skinparam defaultTextAlignment #{a.value.strip} in a description diagram", a.line_number)
      end
      ww = last("wrapwidth") || raise Render::Refused.new("a description diagram with no wrapWidth")
      @wrap_width = number(ww)
      @stereotype_size = number(last("rectanglestereotypefontsize") || raise Render::Refused.new("a description diagram with no rectangle StereotypeFontSize"))
      @arrow = colour("arrowcolor")
      @arrow_font = colour("arrowfontcolor")
      @arrow_size = number(last("arrowfontsize") || raise Render::Refused.new("a description diagram with no arrow FontSize"))
    end

    private def skinparams : Array(Skinparam)
      @d.elements.compact_map(&.as?(Skinparam))
    end

    # The last write of `key`, unqualified, or qualified by `stereo`
    # (normalized as `Render::Skin.labels` does), the qualified one first.
    def last(key : String, stereo : String? = nil) : Skinparam?
      ps = skinparams
      if stereo
        label = Render::Skin.labels(stereo).first
        ps.reverse_each { |el| return el if el.normalized_key == "#{key}<<#{label}>>" }
      end
      ps.reverse_each { |el| return el if el.normalized_key == key }
      nil
    end

    private def number(el : Skinparam) : Float64
      n = el.value.strip.to_f?
      raise Render::Refused.new("skinparam #{el.key} #{el.value.strip}", el.line_number) unless n && n > 0
      n
    end

    private def colour(key : String, stereo : String? = nil) : String
      el = last(key, stereo) || raise Render::Refused.new("a description diagram with no skinparam #{key}#{stereo ? "<<#{stereo}>>" : ""}")
      Render::Colour.parse(el.value, "skinparam #{el.key}", el.line_number)
    end

    # A description rectangle's corner radius when no `RoundCorner` reaches
    # it: 1.2026.8 draws `rx="2.5" ry="2.5"` (12 T6, `rect-default-corner`).
    # C4 writes `RoundCorner 0` for each kind it styles, which draws square.
    DEFAULT_CORNER = 2.5

    # A rectangle's paints under its stereotype: fill, border, its label's
    # color, its stereotype line's, and its corner radius (nil for square).
    # A `RoundCorner` other than 0, a diagonal corner, a border style or a
    # font style is not drawn.
    def rectangle(stereo : String, at : Int32) : {String, String, String, String, Float64?}
      {"roundcorner", "diagonalcorner"}.each do |k|
        if (el = last("rectangle#{k}", stereo)) && el.value.strip != "0"
          raise Render::Refused.new("skinparam #{el.key} #{el.value.strip}", el.line_number)
        end
      end
      corner = last("rectangleroundcorner", stereo) ? nil : DEFAULT_CORNER
      {"borderstyle", "fontstyle"}.each do |k|
        last("rectangle#{k}", stereo).try { |el| raise Render::Refused.new("skinparam #{el.key} on a drawn rectangle", el.line_number) }
      end
      {colour("rectanglebackgroundcolor", stereo), colour("rectanglebordercolor", stereo),
       colour("rectanglefontcolor", stereo), colour("rectanglestereotypefontcolor", stereo), corner}
    end
  end

  # A link's label as Svek sizes it (12 S7): its creole lines wrapped to
  # `wrapWidth` and centered in a block, with 1 of margin on every side
  # (`TextBlockMarged`). dot is given the margined size, truncated.
  class LinkLabel
    MARGIN = 1.0
    PLACE  = "link's label"

    getter lines : Array(Array(Render::Creole::Piece))
    getter width : Float64
    getter height : Float64

    def initialize(link : Link, style : Style, @m : Render::TextMeasure)
      @lines = [] of Array(Render::Creole::Piece)
      EntityImage.check_separators(link.label, PLACE, link.line_number)
      link.label.split("\\n").each do |l|
        raise Render::Refused.new("an empty line in a link's label", link.line_number) if l.empty?
        EntityImage.check_marks(l, PLACE, link.line_number)
        pieces = Render::Creole.pieces(l, style.arrow_size, PLACE, link.line_number, escape: EntityImage::ESCAPE)
        @lines.concat(EntityImage.wrap(pieces, style.wrap_width, link.line_number, @m, PLACE))
      end
      @width = @lines.max_of { |ps| line_width(ps) } + 2 * MARGIN
      @height = @lines.sum { |ps| Render::Creole.ascent(@m, ps) + Render::Creole.descent(@m, ps) } + 2 * MARGIN
    end

    def line_width(ps : Array(Render::Creole::Piece)) : Float64
      ps.sum { |p| Render::Creole.width(@m, p) }
    end

    # The runs, for the margined block whose top-left is `x`, `y`.
    def runs(x : Float64, y : Float64) : Array(Render::TextRun)
      block = @width - 2 * MARGIN
      baseline, below = y + MARGIN, 0.0
      @lines.flat_map do |ps|
        baseline += below + Render::Creole.ascent(@m, ps)
        below = Render::Creole.descent(@m, ps)
        Render::Creole.runs(ps, x + MARGIN + (block - line_width(ps)) / 2, baseline, below, @m)
      end
    end
  end

  # The page (formal-spec 12 S8-S10): dot's placements flipped, shifted
  # so the drawing's least corner is at 6, 6, as `SvekResult` shifts it;
  # then each entity, and each link's path, arrowhead and label.
  module Draw
    # The arrowhead's length and half width (`ARROW_TRIANGLE`), the
    # length the path is pulled back by at its head.
    HEAD_LENGTH = 8.0
    HEAD_HALF   = 3.0
    # Where `SvekResult` moves the drawing's least corner.
    CORNER = 6.0

    alias Point = {Float64, Float64}

    # Everything the page hands dot, and what it draws them with: the
    # entities' images and the links' labels, sized, and the graph they
    # make. `Dot.text(plan.nodes, plan.edges)` is the `.dot` text.
    record Plan, style : Style, images : Array(EntityImage), labels : Array(LinkLabel),
      nodes : Array(Dot::Node), edges : Array(Dot::Edge)

    def self.plan(g : Graph, m : Render::TextMeasure = SvekMeasure.new) : Plan
      raise Render::Refused.new("a description diagram of one element, which 1.2026.8 lays out without dot") if g.entities.size < 2
      raise Render::Refused.new("a description diagram with no link") if g.links.empty?
      style = Style.new(g.diagram)
      sprites = Render::Sprite.declared(g.diagram)
      images = g.entities.map { |e| EntityImage.of(e, style, sprites, m) }
      ids = {} of String => Int32
      nodes = g.entities.map_with_index do |e, i|
        ids[e.alias] = Dot::FIRST_NODE + i
        Dot::Node.new(Dot::FIRST_NODE + i, images[i].width, images[i].height)
      end
      labels = g.links.map { |l| LinkLabel.new(l, style, m) }
      edges = g.links.map_with_index do |l, j|
        Dot::Edge.new(ids[l.from], ids[l.to], Dot::FIRST_NODE + nodes.size + 4 * j, labels[j].width, labels[j].height)
      end
      Plan.new(style, images, labels, nodes, edges)
    end

    def self.page(g : Graph, m : Render::TextMeasure = SvekMeasure.new, dot : String = Dot::PINNED) : Render::DL::Document
      pl = plan(g, m)
      style, images, labels, nodes, edges = pl.style, pl.images, pl.labels, pl.nodes, pl.edges
      placed = Dot.read(Dot.run(Dot.text(nodes, edges), dot), nodes, edges)
      h = placed.height.to_f
      flip = ->(p : Point) { {p[0], p[1] + h} }

      # The drawing's extent, as `LimitFinder` takes it (12 S9): a rect
      # from 1 above and left of its corner to 1 short of its far one;
      # a path by all its points; an arrowhead 10 wider each way
      # (`HACK_X_FOR_POLYGON`); a label's text to 1 past its end.
      boxes = [] of {Float64, Float64, Float64, Float64}
      nodes.each_with_index do |n, i|
        x, y = flip.call(placed.nodes[n.id])
        boxes << {x - 1, y - 1, x + images[i].width - 1, y + images[i].height - 1}
      end
      paths = edges.map { |e| placed.paths[e.id].map { |p| flip.call(p) } }
      heads = paths.map { |ps| head(ps) }
      paths.each { |ps| ps.each { |(x, y)| boxes << {x, y, x, y} } }
      heads.each { |(tip, a, b)| [tip, a, b].each { |(x, y)| boxes << {x - 10, y, x + 10, y} } }
      label_at = edges.map { |e| flip.call(placed.labels[e.id]) }
      labels.each_with_index do |lb, j|
        lb.runs(*label_at[j]).each do |t|
          boxes << {t.x, t.y - m.line_height(t.size) + 1.5, t.x + t.width + 1, t.y + 1.5}
        end
      end
      dx = CORNER - boxes.min_of(&.[0])
      dy = CORNER - boxes.min_of(&.[1])
      width = (boxes.max_of(&.[2]) + dx + 15).to_i
      height = (boxes.max_of(&.[3]) + dy + 15).to_i
      move = ->(p : Point) { {p[0] + dx, p[1] + dy} }

      items = [] of Render::DL::Prim
      g.entities.each_with_index do |e, i|
        x, y = move.call(flip.call(placed.nodes[nodes[i].id]))
        fill, border, font, stereo_font, corner = style.rectangle(e.stereotype, e.line_number)
        items << Render::DL::Rect.new(x, y, images[i].width, images[i].height,
          Render::DL::Paint.new(fill: fill, stroke: Render::DL::Stroke.new(border, Style::BORDER)), corner, corner)
        images[i].runs(x, y).each_with_index do |t, k|
          if name = t.sprite
            items << Render::Sprite.prim(name, t.x, t.y, t.size, Render::DL::Colour.new(fill), Render::DL::Colour.new(font), t.scale)
          else
            Render::Draw.text(items, t, fill: k == 0 ? stereo_font : font)
          end
        end
      end
      g.links.each_with_index do |l, j|
        ps = paths[j].map { |p| move.call(p) }
        tip, a, b = head(ps)
        trimmed = trim(ps)
        segs = [Render::DL::Segment.new('M', [trimmed[0][0], trimmed[0][1]])]
        trimmed[1..].each_slice(3) do |c|
          raise Render::Refused.new("a Graphviz path that is not cubic", l.line_number) unless c.size == 3
          segs << Render::DL::Segment.new('C', c.flat_map { |(x, y)| [x, y] })
        end
        line = Render::DL::Stroke.new(style.arrow, 1.0)
        items << Render::DL::Path.new(segs, Render::DL::Paint.new(fill: "none", stroke: line))
        items << Render::DL::Poly.new([tip, a, b, tip], Render::DL::Paint.new(fill: style.arrow, stroke: line))
        lx, ly = move.call(label_at[j])
        labels[j].runs(lx, ly).each { |t| Render::Draw.text(items, t, fill: style.arrow_font) }
      end
      Render::DL::Document.new(width, height, items, kind: "DESCRIPTION")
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
    # side.
    def self.head(ps : Array(Point)) : {Point, Point, Point}
      tip = ps[-1]
      c, s = tangent(ps)
      back = {tip[0] - HEAD_LENGTH * c, tip[1] - HEAD_LENGTH * s}
      {tip, {back[0] + HEAD_HALF * s, back[1] - HEAD_HALF * c}, {back[0] - HEAD_HALF * s, back[1] + HEAD_HALF * c}}
    end

    # The path pulled back `HEAD_LENGTH` at its head: its last control
    # point and its end both moved back along the end tangent (12 S8;
    # measured on c4-ctx1 to ctx7, every other point dot's).
    def self.trim(ps : Array(Point)) : Array(Point)
      c, s = tangent(ps)
      out = ps.dup
      {-2, -1}.each { |i| out[i] = {ps[i][0] - HEAD_LENGTH * c, ps[i][1] - HEAD_LENGTH * s} }
      out
    end
  end
end
