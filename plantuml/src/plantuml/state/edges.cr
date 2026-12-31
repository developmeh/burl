module PlantUML::State
  # How a state diagram draws its transitions (plan 1355 S1, S4, S5): a
  # path clipped at a cluster, its paint, its heads and their
  # decorations. Split from draw.cr, which holds the page and its runs.
  module Draw
    # A path clipped where it enters a cluster at its end (`head`) or
    # leaves one at its start (`tail`): `DotPath.simulateCompound` (read at
    # 149874a). The piece that crosses the frame is halved 8 times, each
    # half kept or dropped as its end is outside or inside; a frame contains
    # a point on its least sides and not on its greatest (`RectangleArea`).
    def self.clip(ps : Array(Point), head : {Float64, Float64, Float64, Float64}?, tail : {Float64, Float64, Float64, Float64}?) : Array(Point)
      raise Render::Refused.new("a Graphviz path that is not cubic") unless (ps.size - 1) % 3 == 0 && ps.size >= 4
      curves = (0...(ps.size - 1) // 3).map { |i| {ps[3 * i], ps[3 * i + 1], ps[3 * i + 2], ps[3 * i + 3]} }
      inside = ->(r : {Float64, Float64, Float64, Float64}, p : Point) { p[0] >= r[0] && p[0] < r[2] && p[1] >= r[1] && p[1] < r[3] }
      if (t = tail) && inside.call(t, curves.first[0])
        idx = 0
        while idx + 1 < curves.size && inside.call(t, curves[idx][3])
          idx += 1
        end
        unless inside.call(t, curves[idx][3])
          kept = [] of {Point, Point, Point, Point}
          current = curves[idx]
          8.times do
            a, b = halves(current)
            inside.call(t, a[3]) ? (current = b) : (kept.unshift(b); current = a)
          end
          curves = kept + curves[(idx + 1)..]
        end
      end
      if (hd = head) && inside.call(hd, curves.last[3])
        before = [] of {Point, Point, Point, Point}
        curves.each do |c|
          unless inside.call(hd, c[3])
            before << c
            next
          end
          break if inside.call(hd, c[0])
          current = c
          8.times do
            a, b = halves(current)
            inside.call(hd, a[3]) ? (current = a) : (before << a; current = b)
          end
          curves = before
          break
        end
      end
      [curves.first[0]] + curves.flat_map { |c| [c[1], c[2], c[3]] }
    end

    # De Casteljau at one half (`XCubicCurve2D.subdivide`).
    private def self.halves(c : {Point, Point, Point, Point}) : { {Point, Point, Point, Point}, {Point, Point, Point, Point} }
      p1, c1, c2, p2 = c
      mid = ->(a : Point, b : Point) { {(a[0] + b[0]) / 2.0, (a[1] + b[1]) / 2.0} }
      center = mid.call(c1, c2)
      l1 = mid.call(p1, c1)
      r2 = mid.call(p2, c2)
      l2 = mid.call(l1, center)
      r1 = mid.call(r2, center)
      m = mid.call(l2, r1)
      { {p1, l1, l2, m}, {m, r1, r2, p2} }
    end

    # A transition's paint (S5; w19, measured): its colour, a width of 2
    # for `bold`, and a dash of 7,7 for `dashed` or 1,3 for `dotted`, on its
    # path and its head alike.
    record LinkStyle, colour : String, width : Float64, dash : Array(Float64)?, cross : Bool, circle : Bool, head : Bool = true

    # The last colour written wins, and so does the last of `dashed` and
    # `dotted` (burl-support's break pass on 3060c3c4: `-[#red,#blue]->`
    # draws blue, `-[dashed,dotted]->` dotted).
    def self.style(l : Description::Link) : LinkStyle
      colour = l.tags.reverse.find(&.starts_with?("colour:")).try { |t| Render::Colour.parse(t.lchop("colour:"), "a transition's color", l.line_number) } || BORDER
      width = l.tags.includes?("line:bold") ? 2.0 : 1.0
      dash = case l.tags.reverse.find { |t| t == "line:dashed" || t == "line:dotted" }
             when "line:dashed" then [7.0, 7.0]
             when "line:dotted" then [1.0, 3.0]
             end
      cross, circle = l.tags.includes?("start:circlecross"), l.tags.includes?("end:arrowcircle")
      if (cross || circle) && (colour != BORDER || width != 1.0 || dash)
        raise Render::Refused.new("a styled transition with an x or o head", l.line_number)
      end
      # A node label's first half has no decoration at all (S11;
      # `CommandLinkStateCommon`: LinkType NONE, NONE).
      LinkStyle.new(colour, width, dash, cross, circle, !l.tags.includes?(NO_HEAD_TAG))
    end

    # How far each head pulls its end of the path back along it (w20,
    # measured against dot's own path): the arrow 5, its notch; the
    # circle-cross 8 at the start; the arrow-and-circle 8.
    CROSS_R     = 7.0
    RING_R      = 5.0
    DECOR_PULL  = 8.0
    RING_STROKE = 1.5

    # The arrowhead whose tip is `tip`, pointing along unit `c, s`: tip,
    # wing, notch, wing (`ExtremityArrow`, as `head`).
    def self.head_at(tip : Point, c : Float64, s : Float64) : {Point, Point, Point, Point}
      back = {tip[0] - HEAD_BACK * c, tip[1] - HEAD_BACK * s}
      notch = {tip[0] - HEAD_NOTCH * c, tip[1] - HEAD_NOTCH * s}
      {tip, {back[0] + HEAD_HALF * s, back[1] - HEAD_HALF * c}, notch, {back[0] - HEAD_HALF * s, back[1] + HEAD_HALF * c}}
    end

    # A transition's path, cut at its heads, its heads, and its label. The
    # head is on the transition's target: at a dot path's start for an
    # inverted edge (w42). `x->` draws a circle-cross on the source end and
    # `->o` an arrow 5 back from the target end with a ring on that end
    # (`ExtremityCircleCross`, `ExtremityArrowAndCircle`, read at 149874a).
    private def self.draw_link(items : Array(Render::DL::Prim), ps : Array(Point), at_start : Bool, l : Description::Link,
                               lb : Label?, at : Point, m : Render::TextMeasure, paints : Styled? = nil) : Nil
      return if l.hidden || opale?(l, ps)
      return draw_note_link(items, ps) if l.tags.includes?(NOTE_TAG)
      st = style(l)
      # A `<style>` paint (S12a); `Styled` refuses one beside an inline style.
      if p = paints
        st = st.copy_with(colour: p.arrow_line || st.colour, width: p.arrow_width || st.width)
      end
      ink = paints.try(&.arrow_ink) || INK
      run = at_start ? ps.reverse : ps
      c, s = PlantUML.tangent(run)
      dest = run[-1]
      tip = st.circle ? {dest[0] - RING_R * c, dest[1] - RING_R * s} : dest
      # Each end is pulled back by its decoration, in dot's own order: the
      # head on the target, the circle-cross (if any) on the source.
      head_pull = !st.head ? 0.0 : st.circle ? DECOR_PULL : HEAD_NOTCH
      cross_pull = st.cross ? DECOR_PULL : 0.0
      cut = at_start ? pulled(ps, head_pull, cross_pull) : pulled(ps, cross_pull, head_pull)
      segs = [Render::DL::Segment.new('M', [cut[0][0], cut[0][1]])]
      cut[1..].each_slice(3) do |k|
        raise Render::Refused.new("a Graphviz path that is not cubic") unless k.size == 3
        segs << Render::DL::Segment.new('C', k.flat_map { |(x, y)| [x, y] })
      end
      items << Render::DL::Path.new(segs, Render::DL::Paint.new(fill: "none", stroke: Render::DL::Stroke.new(st.colour, st.width, st.dash)))
      # 1.2026.8's order (w20): the path, the circle-cross, the arrowhead,
      # the ring.
      cross(items, st, run[0]) if st.cross
      if st.head
        t, wa, n, wb = head_at(tip, c, s)
        items << Render::DL::Poly.new([t, wa, n, wb, t], Render::DL::Paint.new(fill: st.colour, stroke: Render::DL::Stroke.new(st.colour, st.width)))
      end
      if st.circle
        items << Render::DL::Ellipse.new(dest[0], dest[1], RING_R, RING_R,
          Render::DL::Paint.new(fill: "#FFFFFF", stroke: Render::DL::Stroke.new(st.colour, RING_STROKE)))
      end
      return unless lb
      draw_link_note(items, lb, at, m) if lb.note
      label_lines(lb, at, m).each do |(tx, base, k, below)|
        Render::Creole.runs(lb.lines[k], tx, base, below, m).each { |tr| Render::Draw.text(items, tr, fill: ink) }
      end
    end

    # A dot path with its start pulled `start` along it and its end `stop`
    # (`DotPath.moveStartPoint`, `moveEndPoint`, read at 149874a): each end
    # and its control point moved back along the path. A start pulled at
    # least the chord of the first of several curves drops that curve and
    # moves the next one's start to where the first's would have gone
    # (burl-support's break pass on 3060c3c4: `Z x--> S`, S a cluster). An
    # end never drops a curve.
    def self.pulled(ps : Array(Point), start : Float64, stop : Float64) : Array(Point)
      moved = ps.dup
      if stop > 0
        c, s = PlantUML.tangent(ps)
        {-2, -1}.each { |i| moved[i] = {ps[i][0] - stop * c, ps[i][1] - stop * s} }
      end
      return moved unless start > 0
      c0, s0 = PlantUML.tangent(ps.reverse)
      dx, dy = -start * c0, -start * s0
      if moved.size > 4 && Math.hypot(dx, dy) >= Math.hypot(moved[3][0] - moved[0][0], moved[3][1] - moved[0][1])
        dx -= moved[3][0] - moved[0][0]
        dy -= moved[3][1] - moved[0][1]
        moved = moved[3..]
      end
      {0, 1}.each { |i| moved[i] = {moved[i][0] + dx, moved[i][1] + dy} }
      moved
    end

    # The circle-cross at a transition's source end: a white circle of 7
    # stroked 1.5, and two lines 1 wide, each from 45 degrees round the
    # circle to the opposite point (`ExtremityCircleCross`).
    private def self.cross(items : Array(Render::DL::Prim), st : LinkStyle, at : Point) : Nil
      sx, sy = at
      ring = Render::DL::Stroke.new(st.colour, RING_STROKE)
      items << Render::DL::Ellipse.new(sx, sy, CROSS_R, CROSS_R, Render::DL::Paint.new(fill: "#FFFFFF", stroke: ring))
      d = CROSS_R * Math.cos(Math::PI / 4)
      one = Render::DL::Paint.new(stroke: Render::DL::Stroke.new(st.colour, 1.0))
      items << Render::DL::Line.new(sx + d, sy + d, sx - d, sy - d, one)
      items << Render::DL::Line.new(sx + d, sy - d, sx - d, sy + d, one)
    end

    # A transition from a cluster to itself is moved right by the
    # cluster's width less its path's start's distance from the frame's
    # left (`SvekEdge.drawU`, `isAutoLinkOfAGroup`, read at 149874a), the
    # start as its circle-cross has pulled it (burl-support's break pass on
    # eb2653e2: `S x--> S` 5.365 right where it was taken unpulled).
    # `LimitFinder` takes the move with both in dot's place; the page draws
    # it with the frame already moved by `dx`, so `dx` further again
    # (measured: w07's `State3 --> State3`, 397 - (347.56 - 24) - 17 =
    # 56.44 from where dot put it; probe t11, its page 7 narrower than the
    # drawn label reaches, `dx` being 7). By edge index.
    private def self.loop_shifts(pl : RunPlan, paths : Array(Array(Point)), frames : Array({Float64, Float64, Float64, Float64})) : Hash(Int32, Float64)
      shifts = {} of Int32 => Float64
      pl.edges.each_with_index do |e, j|
        next unless e.from < 0 && e.from == e.to
        x0, _, x1, _ = frames[pl.clusters.index!(&.za.==(-e.from))]
        start = pulled(paths[j], style(pl.links[j]).cross ? DECOR_PULL : 0.0, 0.0)[0][0]
        shifts[j] = (x1 - x0) - (start - x0)
      end
      shifts
    end

    private def self.shift_loops(paths : Array(Array(Point)), label_at : Array(Point), by : Hash(Int32, Float64)) : Nil
      by.each do |j, s|
        paths[j] = paths[j].map { |(px, py)| {px + s, py} }
        label_at[j] = {label_at[j][0] + s, label_at[j][1]}
      end
    end
  end
end
