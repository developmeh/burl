module PlantUML::ClassDiagram
  # A link's label as Svek sizes it (formal-spec 14 S7): its lines at 13 pt, with 1 of
  # margin on every side, and a `<` or `>` glyph before them as wide and as high as the
  # font (`TextBlockArrow2`). dot is given the margined size, truncated.
  class Label
    SIZE   = 13.0
    MARGIN =  1.0
    PLACE  = "link's label"

    getter lines : Array(Array(Render::Creole::Piece))
    getter width : Float64
    getter height : Float64
    getter glyph : Symbol?

    def initialize(link : Link, @m : Render::TextMeasure)
      @glyph = link.glyph
      @lines = (link.label || "").split("\\n").map do |l|
        raise Render::Refused.new("an empty line in a link's label", link.line_number) if l.empty?
        Render::Creole.pieces(l, SIZE, PLACE, link.line_number, plain_chars: true)
      end
      text_w = @lines.max_of? { |ps| line_width(ps) } || 0.0
      @width = text_w + glyph_w + 2 * MARGIN
      @height = {text_h, glyph_w}.max + 2 * MARGIN
    end

    def glyph_w : Float64
      @glyph ? SIZE : 0.0
    end

    def text_h : Float64
      @lines.sum { |ps| Render::Creole.ascent(@m, ps) + Render::Creole.descent(@m, ps) }
    end

    def line_width(ps : Array(Render::Creole::Piece)) : Float64
      ps.sum { |p| Render::Creole.width(@m, p) }
    end

    # The runs, for the margined block whose top-left is `x`, `y`: centred lines after
    # the glyph's room.
    def runs(x : Float64, y : Float64) : Array(Render::TextRun)
      block = @width - 2 * MARGIN - glyph_w
      top = y + MARGIN + ({text_h, glyph_w}.max - text_h) / 2
      baseline, below = top, 0.0
      @lines.flat_map do |ps|
        baseline += below + Render::Creole.ascent(@m, ps)
        below = Render::Creole.descent(@m, ps)
        Render::Creole.runs(ps, x + MARGIN + glyph_w + (block - line_width(ps)) / 2, baseline, below, @m)
      end
    end

    # The glyph's triangle for the margined block at `x`, `y`, pointing along `angle`
    # (radians, 0 down and pi/2 right, as `TextBlockArrow2.getPoint` turns them): its
    # tip, then the corners 4/5 of pi either side, at (int)(size * 0.8) / 2 from a centre
    # that half the triangle's size and half the font's size place in the block.
    def glyph_points(x : Float64, y : Float64, angle : Float64) : Array({Float64, Float64})
      tri = (SIZE * 0.8).to_i
      r = (tri // 2).to_f
      # Its centre is (int)(size * 0.8) / 2 in from the block's own left, with no margin (c2-w06).
      cx = x + (tri // 2)
      cy = y + MARGIN + ({text_h, glyph_w}.max - SIZE) / 2 + SIZE / 2
      beta = Math::PI * 4 / 5
      pt = ->(a : Float64) { {cx + r * Math.sin(a), cy + r * Math.cos(a)} }
      [pt.call(angle), pt.call(angle + beta), pt.call(angle - beta), pt.call(angle)]
    end
  end

  # The page (formal-spec 14 S4-S7).
  module Draw
    alias Point = {Float64, Float64}
    # `EntityImageDegenerated`'s margin round a class drawn alone, and the size of an
    # empty page's drawing (`EntityImageSimpleEmpty`), measured on c1-one and pop25013's
    # `title Only`.
    ALONE =  7.0
    EMPTY = 10.0
    # Where `SvekResult` moves the drawing's least corner.
    CORNER = 6.0

    def self.page(g : Graph, m : Render::TextMeasure = Description::SvekMeasure.new, dot : String = Description::Dot::PINNED) : Render::DL::Document
      boxes = g.entities.map { |e| Box.new(e, m) }
      g.entities.size < 2 ? alone(g, boxes, m) : laid_out(g, boxes, m, dot)
    end

    # A page of one class or none, drawn without dot (formal-spec 14 T3, S4).
    private def self.alone(g : Graph, boxes : Array(Box), m : Render::TextMeasure) : Render::DL::Document
      w, h = boxes.first?.try { |b| {b.width + 2 * ALONE, b.height + 2 * ALONE} } || {EMPTY, EMPTY}
      wr = Description::Draw.wrap(g.diagram, m, w, h)
      items = [] of Render::DL::Prim
      paints = Render::Paints.new(Render::Skin.for(g.diagram))
      wr.title.each { |cd| Render::Draw.chrome(items, cd, paints) }
      wr.legend.try { |ld| Render::Draw.legend(items, ld, paints) if ld.top? }
      boxes.first?.try(&.draw(items, ALONE + wr.sx, ALONE + wr.sy))
      wr.legend.try { |ld| Render::Draw.legend(items, ld, paints) unless ld.top? }
      Render::DL::Document.new(wr.width, wr.height, items, kind: "CLASS")
    end

    # Each decoration's length, the amount it pulls its end of the path back (formal-spec
    # 14 S5; `Extremity*.getDecorationLength`, a00eddaf).
    PULL = {"<|" => 18.0, "|>" => 18.0, "^" => 18.0, "*" => 12.0, "o" => 12.0, "<" => 5.0, ">" => 5.0,
            "x" => 8.0, "}" => 8.0, "{" => 8.0, "+" => 16.0, "#" => 5.0}

    # A link's arrow as Svek reads it, as a description link's is: whether it is
    # inverted (`UP` and `LEFT` swap its ends), and its length: 1 for `LEFT` and `RIGHT`,
    # otherwise its body's characters. `minlen` is the length less 1.
    def self.arrow(l : Link) : {Bool, Int32}
      inv = l.direction == "UP" || l.direction == "LEFT"
      {inv, l.direction == "LEFT" || l.direction == "RIGHT" ? 1 : l.length}
    end

    private def self.laid_out(g : Graph, boxes : Array(Box), m : Render::TextMeasure, dot : String) : Render::DL::Document
      links = svek_order(g.links)
      ids = {} of String => Int32
      g.entities.each_with_index { |e, i| ids[e.name] = Description::Dot::FIRST_NODE + i }
      next_id = Description::Dot::FIRST_NODE + g.entities.size
      nodes = g.entities.map_with_index { |e, i| Description::Dot::Node.new(ids[e.name], boxes[i].width, boxes[i].height, together: e.together) }
      labels = links.map { |l| l.label || l.glyph ? Label.new(l, m) : nil }
      edges = links.map_with_index do |l, j|
        inv, length = arrow(l)
        from, to = inv ? {ids[l.to], ids[l.from]} : {ids[l.from], ids[l.to]}
        Description::Dot::Edge.new(from, to, next_id + 4 * j, labels[j].try(&.width), labels[j].try(&.height), length - 1, inv)
      end
      edges.concat(grid(g, links, ids, next_id + 4 * edges.size))
      placed = Description::Dot.read(Description::Dot.run(Description::Dot.text(nodes, edges), dot), nodes, edges)
      h = placed.height.to_f
      flip = ->(p : Point) { {p[0], p[1] + h} }
      corners = nodes.map { |n| flip.call(placed.nodes[n.id]) }
      paths = links.map_with_index { |_, j| placed.paths[edges[j].id].map { |p| flip.call(p) } }
      label_at = links.map_with_index { |_, j| edges[j].label_w ? flip.call(placed.labels[edges[j].id]) : {0.0, 0.0} }
      ends = links.map_with_index { |l, j| edges[j].inverted ? {l.decor2, l.decor1} : {l.decor1, l.decor2} }

      extent = [] of {Float64, Float64, Float64, Float64}
      corners.each_with_index { |(x, y), i| extent << {x - 1, y - 1, x + boxes[i].width, y + boxes[i].height} }
      links.each_with_index do |l, j|
        paths[j].each { |(x, y)| extent << {x, y, x, y} }
        next if l.hidden
        decorations(paths[j], ends[j], l).each { |prim| extent.concat(prim_extent(prim)) }
        labels[j].try &.runs(*label_at[j]).each { |t| extent << {t.x, t.y - m.line_height(t.size) + 1.5, t.x + t.width + 1, t.y + 1.5} }
      end
      dx = CORNER - extent.min_of(&.[0])
      dy = CORNER - extent.min_of(&.[1])
      wr = Description::Draw.wrap(g.diagram, m, extent.max_of(&.[2]) + dx - CORNER + 15, extent.max_of(&.[3]) + dy - CORNER + 15)
      dx, dy = dx + wr.sx, dy + wr.sy
      move = ->(p : Point) { {p[0] + dx, p[1] + dy} }

      items = [] of Render::DL::Prim
      paints = Render::Paints.new(Render::Skin.for(g.diagram))
      wr.title.each { |cd| Render::Draw.chrome(items, cd, paints) }
      wr.legend.try { |ld| Render::Draw.legend(items, ld, paints) if ld.top? }
      boxes.each_with_index do |b, i|
        x, y = move.call(corners[i])
        b.draw(items, x, y)
      end
      links.each_with_index do |l, j|
        next if l.hidden
        ps = paths[j].map { |p| move.call(p) }
        draw_link(items, l, ps, ends[j])
        lb = labels[j] || next
        lx, ly = move.call(label_at[j])
        if glyph = lb.glyph
          a = angle(ps, glyph == :second)
          pts = lb.glyph_points(lx, ly, a)
          items << Render::DL::Poly.new(pts, Render::DL::Paint.new(fill: INK, stroke: Render::DL::Stroke.new(INK, 1.0)))
        end
        lb.runs(lx, ly).each { |t| Render::Draw.text(items, t, fill: l.text_colour) }
      end
      wr.legend.try { |ld| Render::Draw.legend(items, ld, paints) unless ld.top? }
      Render::DL::Document.new(wr.width, wr.height, items, kind: "CLASS")
    end

    # The order Svek hands its links to dot in, as a description diagram's (12 S23):
    # each link joins the end of the run of links already placed between the same two
    # classes, in either direction; a link with no such partner goes last.
    def self.svek_order(links : Array(Link)) : Array(Link)
      ordered = [] of Link
      links.each do |l|
        same = ->(o : Link) { (o.from == l.from && o.to == l.to) || (o.from == l.to && o.to == l.from) }
        if i = ordered.index { |o| same.call(o) }
          while i < ordered.size && same.call(ordered[i])
            i += 1
          end
          ordered.insert(i, l)
        else
          ordered << l
        end
      end
      ordered
    end

    # The invisible edges Svek adds to arrange unlinked classes, as a description
    # diagram's (12 S14; c2-four): 3 or more classes no link touches, in id order, fill
    # rows of ceil(sqrt n), each row a chain of `minlen=0` edges and each row's first
    # joined to the row before's first by a `minlen=1` edge, ahead of its chain.
    private def self.grid(g : Graph, links : Array(Link), ids : Hash(String, Int32), first_id : Int32) : Array(Description::Dot::Edge)
      linked = Set(String).new
      links.each { |l| linked << l.from << l.to }
      free = g.entities.reject { |e| linked.includes?(e.name) }.map { |e| ids[e.name] }.sort!
      return [] of Description::Dot::Edge if free.size < 3
      out = [] of Description::Dot::Edge
      next_id = first_id
      rows = free.each_slice(Math.sqrt(free.size).ceil.to_i).to_a
      rows.each_with_index do |row, r|
        if r > 0
          out << Description::Dot::Edge.new(rows[r - 1][0], row[0], next_id, nil, nil, 1, invis: true)
          next_id += 4
        end
        row.each_cons_pair do |a, b|
          out << Description::Dot::Edge.new(a, b, next_id, nil, nil, 0, invis: true)
          next_id += 4
        end
      end
      out
    end

    # The path's direction for a label's glyph (`GuideLine`): from its start to its end,
    # or back for a `<`, in `TextBlockArrow2`'s angle, 0 down and pi/2 right.
    private def self.angle(ps : Array(Point), forward : Bool) : Float64
      a, b = ps.first, ps.last
      vx, vy = forward ? {b[0] - a[0], b[1] - a[1]} : {a[0] - b[0], a[1] - b[1]}
      Math.atan2(vx, vy)
    end

    # The path's end tangent, unit length: from its last control point to its end.
    private def self.tangent(ps : Array(Point)) : Point
      e = ps[-1]
      c = ps[-2][0] == e[0] && ps[-2][1] == e[1] ? ps[-3] : ps[-2]
      vx, vy = e[0] - c[0], e[1] - c[1]
      len = Math.sqrt(vx * vx + vy * vy)
      raise Render::Refused.new("a Graphviz path with no direction at its end") if len == 0
      {vx / len, vy / len}
    end

    private def self.stroke(l : Link, width : Float64? = nil) : Render::DL::Stroke
      Render::DL::Stroke.new(l.colour, width || l.width)
    end

    # The shapes at each end of a link's path: its start's decoration, then its end's
    # (formal-spec 14 S5), each with its tip on the path's end, turned along it.
    private def self.decorations(ps : Array(Point), ends : {String, String}, l : Link) : Array(Render::DL::Prim)
      out = [] of Render::DL::Prim
      start, stop = ends
      out.concat(decoration(start, ps.reverse, l)) unless start.empty?
      out.concat(decoration(stop, ps, l)) unless stop.empty?
      out
    end

    private def self.decoration(d : String, ps : Array(Point), l : Link) : Array(Render::DL::Prim)
      tip = ps[-1]
      c, s = tangent(ps)
      at = ->(back : Float64, side : Float64) { {tip[0] - back * c + side * s, tip[1] - back * s - side * c} }
      line = stroke(l)
      case d
      when "<|", "|>", "^"
        [Render::DL::Poly.new([tip, at.call(18.0, 6.0), at.call(18.0, -6.0), tip], Render::DL::Paint.new(fill: "none", stroke: line)).as(Render::DL::Prim)]
      when "*", "o"
        fill = d == "*" ? l.colour : "none"
        [Render::DL::Poly.new([tip, at.call(6.0, 4.0), at.call(12.0, 0.0), at.call(6.0, -4.0), tip], Render::DL::Paint.new(fill: fill, stroke: line)).as(Render::DL::Prim)]
      when "<", ">"
        t, wa, n, wb = State::Draw.head_at(tip, c, s)
        [Render::DL::Poly.new([t, wa, n, wb, t], Render::DL::Paint.new(fill: l.colour, stroke: line)).as(Render::DL::Prim)]
      when "x"
        segs = [{'M', at.call(5.0, 4.0)}, {'L', at.call(13.0, -4.0)}, {'M', at.call(5.0, -4.0)}, {'L', at.call(13.0, 4.0)}].map do |(op, p)|
          Render::DL::Segment.new(op, [p[0], p[1]])
        end
        [Render::DL::Path.new(segs, Render::DL::Paint.new(fill: "none", stroke: line)).as(Render::DL::Prim)]
      when "}", "{"
        base = at.call(8.0, 0.0)
        [at.call(0.0, 8.0), at.call(0.0, -8.0), tip].map do |p|
          Render::DL::Line.new(base[0], base[1], p[0], p[1], Render::DL::Paint.new(stroke: line)).as(Render::DL::Prim)
        end
      when "+"
        ctr = at.call(8.0, 0.0)
        a, b, e, f = at.call(16.0, 0.0), tip, at.call(8.0, 8.0), at.call(8.0, -8.0)
        [Render::DL::Ellipse.new(ctr[0], ctr[1], 8.0, 8.0, Render::DL::Paint.new(fill: "#FFFFFF", stroke: line)).as(Render::DL::Prim),
         Render::DL::Line.new(a[0], a[1], b[0], b[1], Render::DL::Paint.new(stroke: line)),
         Render::DL::Line.new(e[0], e[1], f[0], f[1], Render::DL::Paint.new(stroke: line))]
      when "#"
        [Render::DL::Rect.new(tip[0] - 5, tip[1] - 5, 10.0, 10.0, Render::DL::Paint.new(fill: "#FFFFFF", stroke: stroke(l, 1.5))).as(Render::DL::Prim)]
      else
        raise Render::Refused.new("a link decoration #{d}", l.line_number)
      end
    end

    # A drawn link: its path, pulled back at each end by that end's decoration, then the
    # decorations, start first.
    private def self.draw_link(items : Array(Render::DL::Prim), l : Link, ps : Array(Point), ends : {String, String}) : Nil
      start, stop = ends
      cut = State::Draw.pulled(ps, PULL[start]? || 0.0, PULL[stop]? || 0.0)
      segs = [Render::DL::Segment.new('M', [cut[0][0], cut[0][1]])]
      cut[1..].each_slice(3) do |k|
        raise Render::Refused.new("a Graphviz path that is not cubic", l.line_number) unless k.size == 3
        segs << Render::DL::Segment.new('C', k.flat_map { |(x, y)| [x, y] })
      end
      items << Render::DL::Path.new(segs, Render::DL::Paint.new(fill: "none", stroke: Render::DL::Stroke.new(l.colour, l.width, l.dash)))
      items.concat(decorations(ps, ends, l))
    end

    # What a decoration adds to the drawing's extent (`LimitFinder`): a polygon its
    # points 10 wider each way (`HACK_X_FOR_POLYGON`), any other shape its own box.
    private def self.prim_extent(p : Render::DL::Prim) : Array({Float64, Float64, Float64, Float64})
      case p
      when Render::DL::Poly    then p.points.map { |(x, y)| {x - 10, y, x + 10, y} }
      when Render::DL::Ellipse then [{p.cx - p.rx, p.cy - p.ry, p.cx + p.rx, p.cy + p.ry}]
      when Render::DL::Rect    then [{p.x, p.y, p.x + p.w, p.y + p.h}]
      when Render::DL::Line    then [{ {p.x1, p.x2}.min, {p.y1, p.y2}.min, {p.x1, p.x2}.max, {p.y1, p.y2}.max }]
      when Render::DL::Path    then p.segments.flat_map { |sg| sg.args.each_slice(2).map { |(x, y)| {x, y, x, y} }.to_a }
      else                          [] of {Float64, Float64, Float64, Float64}
      end
    end
  end
end
