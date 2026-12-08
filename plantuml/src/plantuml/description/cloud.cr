module PlantUML::Description
  # A cloud's outline (12 S50; `USymbolCloud.getSpecificFrontierForCloudNew`):
  # bubbles along a box 8 in from the cloud's own, each side bowed out at
  # its middle, every point jittered and every piece a cubic bowed out
  # again, all drawn from one `java.util.Random` seeded by the cloud's
  # size. The same size draws the same cloud.
  module Cloud
    alias Point = {Float64, Float64}

    # The box the bubbles run along, this far in (`margin1`).
    INSET = 8.0
    # A big cloud's corners, cut this far back along each side (`margin2`).
    CUT = 7.0
    # A bubble's size, at least, and a cloud this many bubbles across or
    # more has bigger ones.
    BUBBLE  = 11.0
    BUBBLES = 16.0
    # A cloud bigger than this both ways cuts its corners (`complex`).
    BIG = 100.0

    # The outline at the origin: its first point, then each cubic piece's
    # two control points and its end, closing on the first point.
    def self.outline(w : Float64, h : Float64) : Array(Point)
      r = JavaRandom.new(w.to_i64 &+ 7919_i64 &* h.to_i64)
      bubble = Math.max(w, h) / BUBBLE > BUBBLES ? Math.max(w, h) / BUBBLES : BUBBLE
      a, b, c, d = {INSET, INSET}, {w - INSET, INSET}, {w - INSET, h - INSET}, {INSET, h - INSET}
      pts = [] of Point
      if w > BIG && h > BIG
        side(r, pts, bubble, {a[0] + CUT, a[1]}, {b[0] - CUT, b[1]})
        pts << {b[0], b[1] + CUT}
        side(r, pts, bubble, {b[0], b[1] + CUT}, {c[0], c[1] - CUT})
        pts << {c[0] - CUT, c[1]}
        side(r, pts, bubble, {c[0] - CUT, c[1]}, {d[0] + CUT, d[1]})
        pts << {d[0], d[1] - CUT}
        side(r, pts, bubble, {d[0], d[1] - CUT}, {a[0], a[1] + CUT})
        pts << {a[0] + CUT, a[1]}
      else
        side(r, pts, bubble, a, b)
        side(r, pts, bubble, b, c)
        side(r, pts, bubble, c, d)
        side(r, pts, bubble, d, a)
      end
      pts << pts[0]
      out = [pts[0]]
      (pts.size - 1).times do |i|
        f = Frame.new(pts[i], pts[i + 1])
        coef = between(r, 0.25, 0.35)
        out << f.at(f.length * coef, -f.length * between(r, 0.4, 0.55))
        out << f.at(f.length * (1 - coef), -f.length * between(r, 0.4, 0.55))
        out << pts[i + 1]
      end
      out
    end

    # The outline as path segments, its top-left at `x`, `y`.
    def self.segments(x : Float64, y : Float64, w : Float64, h : Float64) : Array(Render::DL::Segment)
      ps = outline(w, h)
      segs = [Render::DL::Segment.new('M', [x + ps[0][0], y + ps[0][1]])]
      ps[1..].each_slice(3) do |c|
        segs << Render::DL::Segment.new('C', c.flat_map { |p| [x + p[0], y + p[1]] })
      end
      segs
    end

    # What the outline reaches: every point it is built from, control
    # points too, as the jar bounds a path (`UPath`'s min and max).
    def self.extent(x : Float64, y : Float64, w : Float64, h : Float64) : {Float64, Float64, Float64, Float64}
      ps = outline(w, h)
      {x + ps.min_of(&.[0]), y + ps.min_of(&.[1]), x + ps.max_of(&.[0]), y + ps.max_of(&.[1])}
    end

    # One side (`specialLine`): bowed out at its middle by 1 to 1 + a
    # bubble's 0.8 (12 at most), then bubbles to the middle and on.
    private def self.side(r : JavaRandom, pts : Array(Point), bubble : Float64, p1 : Point, p2 : Point) : Nil
      f = Frame.new(p1, p2)
      middle = f.at(f.length / 2, -between(r, 1.0, 1 + Math.min(12.0, bubble * 0.8)))
      bubbles(r, pts, p1, middle, bubble)
      bubbles(r, pts, middle, p2, bubble)
    end

    # As many bubbles as fit (`bubbleLine`), each jittered right and down
    # by up to a fifth of a bubble; two when none fits.
    private def self.bubbles(r : JavaRandom, pts : Array(Point), p1 : Point, p2 : Point, bubble : Float64) : Nil
      f = Frame.new(p1, p2)
      n = (f.length / bubble).to_i
      if n == 0
        bubble = f.length / 2
        n = (f.length / bubble).to_i
      end
      n.times do |i|
        q = f.at(i * f.length / n, 0.0)
        x = q[0] + bubble * 0.2 * r.next_double
        y = q[1] + bubble * 0.2 * r.next_double
        pts << {x, y}
      end
    end

    private def self.between(r : JavaRandom, a : Float64, b : Float64) : Float64
      r.next_double * (b - a) + a
    end

    # `CoordinateChange`: along p1 to p2, and across it to the left.
    private struct Frame
      getter length : Float64
      @ux : Float64
      @uy : Float64

      def initialize(@p : Point, q : Point)
        dx, dy = @p[0] - q[0], @p[1] - q[1]
        @length = Math.sqrt(dx * dx + dy * dy)
        @ux = (q[0] - @p[0]) / @length
        @uy = (q[1] - @p[1]) / @length
      end

      def at(a : Float64, b : Float64) : Point
        {@p[0] + (a * @ux + b * -@uy), @p[1] + (a * @uy + b * @ux)}
      end
    end
  end
end
