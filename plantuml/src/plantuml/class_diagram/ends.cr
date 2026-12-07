module PlantUML::ClassDiagram
  # A link's cardinality or role as Svek sizes it (formal-spec 14 S16, S18): its lines at
  # 13 pt, each centred, with no margin. dot is given its size truncated. A role marked
  # with a visibility, as a member is, draws that visibility's icon before it, hollow as
  # a field's (`RoleLabels.create`, a00eddaf).
  class EndText
    PLACE     = "link's cardinality"
    LONE_STAR = /(?<!\*)\*(?!\*)/
    # The icon's block, as a label's (14 S17).
    ICON_W = 12.0
    ICON_H = 13.0

    @lines : Array(Array(Render::Creole::Piece))
    getter width : Float64
    getter height : Float64
    getter visibility : Char?

    def initialize(text : String, line : Int32, @m : Render::TextMeasure, role : Bool = false)
      if role && text.size > 2 && text[1] != text[0] && text[0].in?('-', '#', '~', '+', '*')
        raise Render::Refused.new("a link's role marked *", line) if text[0] == '*'
        @visibility = text[0]
        text = text[1..].strip
      end
      @lines = text.split("\\n").map do |l|
        raise Render::Refused.new("an empty line in a link's cardinality or role", line) if l.empty?
        # A lone `*` (many) is no creole: only `**` is (`* ` at the start, a bullet, is
        # refused by `pieces`).
        Render::Creole.pieces(l, Label::SIZE, PLACE, line, plain_chars: true,
          escape: ->(t : String) { Render::DiagramChecks.creole?(t.gsub(Render::Creole::LONE_BRACKET, "").gsub(LONE_STAR, "")) })
      end
      @width = text_w + icon_w
      @height = {text_h, @visibility ? ICON_H : 0.0}.max
    end

    private def icon_w : Float64
      @visibility ? ICON_W : 0.0
    end

    private def line_w(ps : Array(Render::Creole::Piece)) : Float64
      ps.sum { |p| Render::Creole.width(@m, p) }
    end

    private def text_w : Float64
      @lines.max_of { |ps| line_w(ps) }
    end

    private def text_h : Float64
      @lines.sum { |ps| Render::Creole.ascent(@m, ps) + Render::Creole.descent(@m, ps) }
    end

    # The runs for the block whose top-left is `x`, `y`: after the icon's room, centred
    # on it.
    def runs(x : Float64, y : Float64) : Array(Render::TextRun)
      baseline, below = y + (@height - text_h) / 2, 0.0
      @lines.flat_map do |ps|
        baseline += below + Render::Creole.ascent(@m, ps)
        below = Render::Creole.descent(@m, ps)
        Render::Creole.runs(ps, x + icon_w + (text_w - line_w(ps)) / 2, baseline, below, @m)
      end
    end

    # The icon, for the block at `x`, `y`, or nothing.
    def icon(x : Float64, y : Float64) : Array(Render::DL::Prim)
      prims = [] of Render::DL::Prim
      @visibility.try { |v| Box.icon(prims, v, false, x, y + (@height - ICON_H) / 2 + 2) }
      prims
    end

    # Where the block at `x`, `y` reaches, as `LimitFinder` takes what it draws (14 S16,
    # S18): each text from its x to its end, from 1.5 below its baseline up its line's
    # height; and the icon's margined block (`TextBlockMarged` draws a `UEmpty` its
    # size) and its shape: a rectangle from 1 left and above to 1 short of its far
    # corner, an ellipse from its corner to 1 short, a polygon 10 wider each way.
    def extent(x : Float64, y : Float64) : Array({Float64, Float64, Float64, Float64})
      reach = runs(x, y).map { |t| {t.x, t.y - @m.line_height(t.size) + 1.5, t.x + t.width, t.y + 1.5} }
      return reach unless @visibility
      top = y + (@height - ICON_H) / 2
      reach << {x, top, x + ICON_W, top + ICON_H}
      icon(x, y).each do |p|
        case p
        when Render::DL::Rect    then reach << {p.x - 1, p.y - 1, p.x + p.w - 1, p.y + p.h - 1}
        when Render::DL::Ellipse then reach << {p.cx - p.rx, p.cy - p.ry, p.cx + p.rx - 1, p.cy + p.ry - 1}
        when Render::DL::Poly    then p.points.each { |(px, py)| reach << {px - 10, py, px + 10, py} }
        end
      end
      reach
    end

    # The margin a role asks of its class on either side (`SvekEdge.marginsForRole`).
    def margin : Float64
      @width.ceil + 2
    end
  end

  # A qualifier `[key]` at one end of a link (`svek/Kal.java`, a00eddaf; formal-spec 14
  # S19): its text at 14 pt in a box 4 wider and 2 higher, filled as a class and
  # stroked 0.5. It hangs off its class on the side `side` names: right of the tail
  # and left of the head of a link of length 1, below the tail and above the head
  # otherwise. Its class keeps that much margin on that side for it.
  class Qualifier
    SIZE  = 14.0
    PLACE = "link's qualifier"

    @lines : Array(Array(Render::Creole::Piece))
    getter width : Float64
    getter height : Float64
    getter side : Symbol
    getter entity : String
    # The box's corner once placed, and how far `fix_overlaps` moved it.
    property x = 0.0
    property y = 0.0

    def initialize(text : String, line : Int32, @m : Render::TextMeasure, @side : Symbol, @entity : String)
      @lines = text.split("\\n").map do |l|
        raise Render::Refused.new("an empty line in a link's qualifier", line) if l.empty?
        Render::Creole.pieces(l, SIZE, PLACE, line, plain_chars: true)
      end
      @width = @lines.max_of { |ps| ps.sum { |p| Render::Creole.width(@m, p) } } + 4
      @height = @lines.sum { |ps| Render::Creole.ascent(@m, ps) + Render::Creole.descent(@m, ps) } + 2
    end

    # The class's margins left, right, top and bottom for it (`Kal`'s `ensureMargins`).
    def margins : {Float64, Float64, Float64, Float64}
      case @side
      when :right then {0.0, @width, 0.0, 0.0}
      when :left  then {@width, 0.0, 0.0, 0.0}
      when :down  then {0.0, 0.0, 0.0, @height}
      else             {0.0, 0.0, @height, 0.0}
      end
    end

    # How far its end's decoration moves past it (`getTranslateForDecoration`).
    def shift : {Float64, Float64}
      case @side
      when :right then {@width, 0.0}
      when :left  then {-@width, 0.0}
      when :down  then {0.0, @height}
      else             {0.0, -@height}
      end
    end

    # Placed at the end of dot's path (`computeKal`, `getTextDelta`).
    def place(at : {Float64, Float64}) : Nil
      dx, dy = case @side
               when :right then {0.0, -@height / 2}
               when :left  then {-@width + 0.5, -@height / 2}
               when :down  then {-@width / 2, 0.0}
               else             {-@width / 2, -@height + 0.5}
               end
      @x, @y = at[0] + dx, at[1] + dy
    end

    # The span `fix_overlaps` keeps apart: 5 more each side (`getX1`, `getX2`).
    def x1 : Float64
      @x - 5
    end

    def x2 : Float64
      x1 + @width + 10
    end

    def draw(items : Array(Render::DL::Prim), ox : Float64, oy : Float64) : Nil
      items << Render::DL::Rect.new(@x + ox, @y + oy, @width, @height, Render::DL::Paint.new(fill: Box::FILL, stroke: Render::DL::Stroke.new(LINE, 0.5)))
      runs(@x + ox, @y + oy).each { |t| Render::Draw.text(items, t, fill: INK) }
    end

    private def runs(x : Float64, y : Float64) : Array(Render::TextRun)
      baseline, below = y + 1, 0.0
      @lines.flat_map do |ps|
        baseline += below + Render::Creole.ascent(@m, ps)
        below = Render::Creole.descent(@m, ps)
        Render::Creole.runs(ps, x + 2, baseline, below, @m)
      end
    end

    # As `LimitFinder` takes it: the rectangle from 1 left and above to 1 short of its
    # far corner, and its text.
    def extent : Array({Float64, Float64, Float64, Float64})
      reach = [{@x - 1, @y - 1, @x + @width - 1, @y + @height - 1}]
      runs(@x, @y).each { |t| reach << {t.x, t.y - @m.line_height(t.size) + 1.5, t.x + t.width, t.y + 1.5} }
      reach
    end

    # `SvekNode.fixHoverlap` with `LineOfSegments.solveOverlaps`: the qualifiers on one
    # side of a class, sorted by their middles, pushed apart from the right where two
    # overlap, as many rounds as there are qualifiers, then all moved back so their mean
    # middle is where it was. Returns how far each moved, in the list's order.
    def self.fix_overlaps(list : Array(Qualifier)) : Array(Float64)
      segs = list.map_with_index { |q, i| {i, (q.x1 + q.x2) / 2, (q.x2 - q.x1) / 2} }
      return list.map { 0.0 } if segs.size < 2
      mean = segs.sum(&.[1]) / segs.size
      # `Collections.sort` is stable: equal middles keep their order.
      mids = segs.sort_by { |s| {s[1], s[0]} }.map { |s| [s[0].to_f, s[1], s[2]] }
      mids.size.times do
        pushed = false
        (mids.size - 2).downto(0) do |i|
          gap = mids[i + 1][1] - mids[i][1] - mids[i][2] - mids[i + 1][2]
          next if gap >= 0
          (i + 1...mids.size).each { |k| mids[k][1] += -gap }
          pushed = true
          break
        end
        break unless pushed
      end
      diff = mean - mids.sum(&.[1]) / mids.size
      mids.each { |s| s[1] += diff } if diff != 0
      moved = list.map { 0.0 }
      mids.each { |s| i = s[0].to_i; moved[i] = s[1] - s[2] - list[i].x1 }
      moved
    end
  end

  # Where a link's cardinalities and roles go once dot has placed their tables.
  module Ends
    alias Point = {Float64, Float64}
    alias Rect = {Float64, Float64, Float64, Float64}
    alias Placed = {EndText, Point}

    # A link's tail and head blocks moved off the classes (`SvekEdge.manageCollision`,
    # a00eddaf; formal-spec 14 S16): for each class in order, with 8 of margin round it,
    # the tail's then the head's, each where it overlaps that class. `rects` are x, y,
    # width, height.
    def self.collide(tail : Placed?, head : Placed?, rects : Array(Rect)) : {Placed?, Placed?}
      rects.each do |(x, y, w, h)|
        fixed = {x - 8, y - 8, w + 16, h + 16}
        tail = tail.try { |(c, p)| {c, move_away(fixed, p, c.width, c.height)} }
        head = head.try { |(c, p)| {c, move_away(fixed, p, c.width, c.height)} }
      end
      {tail, head}
    end

    # `PositionableUtils.moveAwayFrom`: when the block at `p` overlaps `fixed`, it moves
    # along the line from `fixed`'s centre through its own, by the least multiple of that
    # line found by doubling from 0.1, then five halvings, and the midpoint of the last.
    private def self.move_away(fixed : Rect, p : Point, w : Float64, h : Float64) : Point
      fx, fy, fw, fh = fixed
      hit = ->(c : Float64, dx : Float64, dy : Float64) do
        x, y = p[0] + dx * c, p[1] + dy * c
        w > 0 && h > 0 && fw > 0 && fh > 0 && fx < x + w && fx + fw > x && fy < y + h && fy + fh > y
      end
      return p unless hit.call(0.0, 0.0, 0.0)
      dx = p[0] + w / 2 - (fx + fw / 2)
      dy = p[1] + h / 2 - (fy + fh / 2)
      raise Render::Refused.new("a cardinality centred on a class") if dx == 0 && dy == 0
      min, max = 0.0, 0.1
      while hit.call(max, dx, dy)
        max *= 2
      end
      5.times do
        c = (min + max) / 2
        hit.call(c, dx, dy) ? (min = c) : (max = c)
      end
      c = (min + max) / 2
      {p[0] + dx * c, p[1] + dy * c}
    end

    # `DotPath.sample`: each cubic of the path cut in halves until it is flat to 0.5
    # squared and its control points are within 4, then those control points.
    def self.samples(ps : Array(Point)) : Array(Point)
      found = [] of Point
      ps[1..].each_slice(3).with_index do |k, i|
        raise Render::Refused.new("a Graphviz path that is not cubic") unless k.size == 3
        a = i == 0 ? ps[0] : ps[3 * i]
        sample(a, k[0], k[1], k[2], found)
      end
      found.uniq
    end

    private def self.sample(a : Point, b : Point, c : Point, d : Point, found : Array(Point)) : Nil
      flat = {seg_dist_sq(a, d, b), seg_dist_sq(a, d, c)}.max
      if flat > 0.5 || Math.hypot(b[0] - c[0], b[1] - c[1]) > 4
        # `XCubicCurve2D.subdivide`.
        cx, cy = (b[0] + c[0]) / 2.0, (b[1] + c[1]) / 2.0
        b1 = {(a[0] + b[0]) / 2.0, (a[1] + b[1]) / 2.0}
        c2 = {(d[0] + c[0]) / 2.0, (d[1] + c[1]) / 2.0}
        c12 = {(b1[0] + cx) / 2.0, (b1[1] + cy) / 2.0}
        c21 = {(c2[0] + cx) / 2.0, (c2[1] + cy) / 2.0}
        mid = {(c12[0] + c21[0]) / 2.0, (c12[1] + c21[1]) / 2.0}
        sample(a, b1, c12, mid, found)
        sample(mid, c21, c2, d, found)
      else
        found << b << c
      end
    end

    # `XLine2D.ptSegDistSq`: the squared distance from `pt` to the segment `a`-`b`.
    private def self.seg_dist_sq(a : Point, b : Point, pt : Point) : Float64
      x2, y2 = b[0] - a[0], b[1] - a[1]
      px, py = pt[0] - a[0], pt[1] - a[1]
      dot = px * x2 + py * y2
      proj = 0.0
      if dot > 0.0
        px, py = x2 - px, y2 - py
        dot = px * x2 + py * y2
        proj = dot > 0.0 ? dot * dot / (x2 * x2 + y2 * y2) : 0.0
      end
      {px * px + py * py - proj, 0.0}.max
    end

    GAP          =  2.0
    MIN_DISTANCE = 15.0
    STEP         =  2.0
    RANGE        = 30.0

    # A role drawn beside its end's cardinality (`RoleLabels.getPosition`, a00eddaf;
    # formal-spec 14 S18): mirrored across the line where it leaves the class, or, when
    # that place is taken by `obstacles` (the link's two classes, x1, y1, x2, y2), the
    # cardinality or the path, the free place nearest the ideal on a grid round the end.
    def self.role_at(q : EndText, r : EndText, qp : Point, this_end : Point, other_end : Point,
                     samples : Array(Point), obstacles : Array(Rect)) : Point
      towards = other_end
      best = Float64::MAX
      samples.each do |pt|
        d = Math.hypot(pt[0] - this_end[0], pt[1] - this_end[1])
        if d >= MIN_DISTANCE && d < best
          best = d
          towards = pt
        end
      end
      dx, dy = towards[0] - this_end[0], towards[1] - this_end[1]
      return {qp[0], qp[1] + q.height} if dx.abs + dy.abs < 0.001
      preferred = mirrored(q, r, qp, this_end, dx, dy, samples)
      forbidden = obstacles + [{qp[0], qp[1], qp[0] + q.width, qp[1] + q.height}]
      return preferred if free?(preferred, r, forbidden, nil)
      search(q, r, qp, this_end, dx, dy, samples, forbidden) || preferred
    end

    private def self.mirrored(q : EndText, r : EndText, qp : Point, e : Point, dx : Float64, dy : Float64, samples : Array(Point)) : Point
      if dy.abs >= dx.abs
        ry = qp[1]
        if qp[0] + q.width / 2 < e[0]
          rx = e[0] + GAP
          samples.each { |pt| rx = {rx, pt[0] + GAP}.max if pt[1] >= ry - GAP && pt[1] <= ry + r.height + GAP }
        else
          rx = e[0] - r.width - GAP
          samples.each { |pt| rx = {rx, pt[0] - r.width - GAP}.min if pt[1] >= ry - GAP && pt[1] <= ry + r.height + GAP }
        end
        return {rx, ry}
      end
      rx = qp[0]
      if qp[1] + q.height / 2 < e[1]
        ry = e[1] + GAP
        samples.each { |pt| ry = {ry, pt[1] + GAP}.max if pt[0] >= rx - GAP && pt[0] <= rx + r.width + GAP }
      else
        ry = e[1] - r.height - GAP
        samples.each { |pt| ry = {ry, pt[1] - r.height - GAP}.min if pt[0] >= rx - GAP && pt[0] <= rx + r.width + GAP }
      end
      {rx, ry}
    end

    private def self.search(q : EndText, r : EndText, qp : Point, e : Point, dx : Float64, dy : Float64,
                            samples : Array(Point), forbidden : Array(Rect)) : Point?
      len = Math.hypot(dx, dy)
      tx, ty = dx / len, dy / len
      qx, qy = qp[0] + q.width / 2, qp[1] + q.height / 2
      along = (qx - e[0]) * tx + (qy - e[1]) * ty
      ix = 2 * (e[0] + tx * along) - qx
      iy = 2 * (e[1] + ty * along) - qy
      best = nil.as(Point?)
      best_d = Float64::MAX
      x = e[0] - r.width - RANGE
      while x <= e[0] + RANGE
        y = e[1] - r.height - RANGE
        while y <= e[1] + RANGE
          ddx = x + r.width / 2 - ix
          ddy = y + r.height / 2 - iy
          d = (ddx * tx + ddy * ty).abs + 2 * (-ddx * ty + ddy * tx).abs
          if d < best_d && free?({x, y}, r, forbidden, samples)
            best = {x, y}
            best_d = d
          end
          y += STEP
        end
        x += STEP
      end
      best
    end

    private def self.free?(p : Point, r : EndText, forbidden : Array(Rect), samples : Array(Point)?) : Bool
      x1, y1 = p
      x2, y2 = x1 + r.width, y1 + r.height
      return false if forbidden.any? { |(ax1, ay1, ax2, ay2)| x1 < ax2 && x2 > ax1 && y1 < ay2 && y2 > ay1 }
      return true unless samples
      samples.none? { |pt| pt[0] >= x1 - GAP && pt[0] <= x2 + GAP && pt[1] >= y1 - GAP && pt[1] <= y2 + GAP }
    end
  end
end
