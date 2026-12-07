module PlantUML::ClassDiagram
  # `skinparam groupInheritance N` (formal-spec 14 S36; `DotData.removeIrrelevantSametail`,
  # `EntityImageProtected` and `Neighborhood @ a00eddaf`; c8a2-w72, -w73, -w74). A class
  # with N or more extension links (`A <|-- B`) is laid out 20 px bigger each way, its
  # box drawn in the middle; its extension links share one tail in dot (`sametail`) and
  # are drawn with no heads; and one hollow triangle is drawn on the box's edge toward the
  # point they leave from, with a stroke from its base to that point.
  module Inherit
    alias Point = {Float64, Float64}

    # The margin round a grouped class's box (`new EntityImageProtected(.., 20, ..)`).
    BORDER = 20.0

    # Each grouped class's name and the indexes in `links` of its extension links; empty
    # when `groupInheritance` merges none. A grouping this slice has not measured is
    # refused by name: a `|>` or `^` head, a link with a direction, a label, an end's
    # text, a port or a package end, a grouped class with other links, and a hidden one.
    def self.groups(g : Graph, links : Array(Link)) : Hash(String, Array(Int32))
      found = {} of String => Array(Int32)
      n = g.skin.group_inheritance || return found
      # The triangle is stroked with the arrow style's color, unmeasured under `arrowColor`.
      raise Render::Refused.new("skinparam arrowColor with groupInheritance") if g.skin.arrow
      links.each_with_index do |l, j|
        if (h = {l.decor1, l.decor2}.find(&.in?("|>", "^"))) && !l.invisible
          raise Render::Refused.new("a #{h} head with groupInheritance", l.line_number)
        end
        (found[l.from] ||= [] of Int32) << j if l.decor1 == "<|"
      end
      found.select! { |_, js| js.size >= n }
      found.each do |parent, js|
        js.each do |j|
          l = links[j]
          plain = l.direction.nil? && l.label.nil? && l.glyph.nil? && l.note_on.nil? && !l.hidden && l.port1.nil? && l.port2.nil? &&
                  {l.card1, l.card2, l.role1, l.role2, l.qual1, l.qual2}.all?(Nil) && !l.to.starts_with?(PACKAGE_END)
          raise Render::Refused.new("a grouped extension link with a direction, a text, a port or a package end", l.line_number) unless plain
        end
        if other = links.each_with_index.find { |(l, j)| !js.includes?(j) && !l.invisible && (l.from == parent || l.to == parent) }
          raise Render::Refused.new("a class with grouped extensions and other links", other[0].line_number)
        end
        raise Render::Refused.new("a hidden class with grouped extensions") if g.hidden.includes?(parent)
      end
      found
    end

    # The jar's name for a grouped class's tail (`Entity.getUid`).
    def self.tail(e : Entity) : String
      "ent#{e.uid.to_s.rjust(4, '0')}"
    end

    # Each grouped link's shared tail, by its index in `links`.
    def self.tails(g : Graph, grouped : Hash(String, Array(Int32))) : Hash(Int32, String)
      found = {} of Int32 => String
      grouped.each { |p, js| t = tail(g.entities.find!(&.name.==(p))); js.each { |j| found[j] = t } }
      found
    end

    # Each grouped class's box moved inside its margin (`EntityImageProtected.drawU`).
    def self.inset(corners : Array(Point), g : Graph, grouped : Hash(String, Array(Int32))) : Array(Point)
      corners.map_with_index do |c, i|
        grouped.has_key?(g.entities[i].name) ? {c[0] + BORDER, c[1] + BORDER} : c
      end
    end

    alias Drawn = {Array(Point), Point, Point}

    # Each grouped class's triangle, its base's middle and the one point its links leave
    # from, by the class's index, each added to `extent` as `LimitFinder` sees it (a
    # polygon 10 wider each way, a line its box). Links leaving from more than one point,
    # or from inside the box, are refused by name.
    def self.triangles(g : Graph, grouped : Hash(String, Array(Int32)), paths : Array(Array(Point)), corners : Array(Point),
                       boxes : Array(Box), extent : Array({Float64, Float64, Float64, Float64})) : Hash(Int32, Drawn)
      found = {} of Int32 => Drawn
      grouped.each do |p, js|
        i = g.entities.index!(&.name.==(p))
        starts = js.compact_map { |j| paths[j].first? }.uniq!
        raise Render::Refused.new("grouped extensions leaving from more than one point", g.entities[i].line_number) unless starts.size == 1
        pt = starts[0]
        pts, mid = triangle(corners[i][0], corners[i][1], boxes[i].width, boxes[i].height, pt) ||
                   raise Render::Refused.new("grouped extensions leaving from inside their class", g.entities[i].line_number)
        found[i] = {pts, mid, pt}
        extent.concat(pts.map { |(px, py)| {px - 10, py, px + 10, py} })
        extent << { {mid[0], pt[0]}.min, {mid[1], pt[1]}.min, {mid[0], pt[0]}.max, {mid[1], pt[1]}.max }
      end
      found
    end

    # One class's triangle and the stroke from its base to its links, moved onto the page,
    # stroked 1 in the arrow's color with no fill.
    def self.draw(items : Array(Render::DL::Prim), t : Drawn?, move : Point -> Point) : Nil
      return unless t
      pts, mid, pt = t
      line = Render::DL::Stroke.new(LINE, 1.0)
      items << Render::DL::Poly.new(pts.map { |q| move.call(q) }, Render::DL::Paint.new(fill: "none", stroke: line))
      a, z = move.call(mid), move.call(pt)
      items << Render::DL::Line.new(a[0], a[1], z[0], z[1], Render::DL::Paint.new(stroke: line))
    end

    # The triangle on a grouped class's box `x, y, w, h` toward `pt`, where its links
    # leave from, and the base's middle (`Neighborhood.drawU` and `drawExtends`): the
    # line from the box's centre to `pt` meets the box's top, bottom, left or right
    # edge, tried in that order; the triangle's tip is there, its base 20 px back
    # toward `pt` and 14 px wide.
    def self.triangle(x : Float64, y : Float64, w : Float64, h : Float64, pt : Point) : {Array(Point), Point}?
      cx, cy = x + w / 2, y + h / 2
      edges = [{ {x, y}, {x + w, y} }, { {x, y + h}, {x + w, y + h} }, { {x, y}, {x, y + h} }, { {x + w, y}, {x + w, y + h} }]
      tip = edges.each_with_object([] of Point) { |(a, b), found| found.empty? && cross(a, b, {cx, cy}, pt).try { |p| found << p } }.first? || return nil
      theta = Math.atan2(cx - pt[0], -(cy - pt[1]))
      c, s = Math.cos(theta), Math.sin(theta)
      turn = ->(px : Float64, py : Float64) { {tip[0] + px * c - py * s, tip[1] + px * s + py * c} }
      pts = [tip, turn.call(7.0, 20.0), turn.call(-7.0, 20.0)]
      {pts, {(pts[1][0] + pts[2][0]) / 2, (pts[1][1] + pts[2][1]) / 2}}
    end

    EPSILON = 0.001

    # Where segment a-b meets segment p-q, within `EPSILON`, or nil (`Neighborhood.intersection`).
    private def self.cross(a : Point, b : Point, p : Point, q : Point) : Point?
      x1, y1 = a
      x2, y2 = b
      x3, y3 = p
      x4, y4 = q
      d = (x1 - x2) * (y3 - y4) - (y1 - y2) * (x3 - x4)
      return nil if d == 0
      xi = ((x3 - x4) * (x1 * y2 - y1 * x2) - (x1 - x2) * (x3 * y4 - y3 * x4)) / d
      yi = ((y3 - y4) * (x1 * y2 - y1 * x2) - (y1 - y2) * (x3 * y4 - y3 * x4)) / d
      return nil if xi + EPSILON < {x1, x2}.min || xi - EPSILON > {x1, x2}.max
      return nil if xi + EPSILON < {x3, x4}.min || xi - EPSILON > {x3, x4}.max
      return nil if yi + EPSILON < {y1, y2}.min || yi - EPSILON > {y1, y2}.max
      return nil if yi + EPSILON < {y3, y4}.min || yi - EPSILON > {y3, y4}.max
      {xi, yi}
    end
  end
end
