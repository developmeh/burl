module PlantUML::PNG
  # The outline of a stroke as polygons for `Mask`: one quad per segment,
  # butt caps, and a miter (bevelled past SVG's default miter limit of 4)
  # where two segments meet. Every piece is wound the same way, so where
  # they overlap the coverage saturates rather than cancels.
  module Stroke
    MITER_LIMIT = 4.0

    def self.outline(points : Array(Point), closed : Bool, width : Float64) : Array(Array(Point))
      pts = dedupe(points, closed)
      return [] of Array(Point) if pts.size < 2
      hw = width / 2
      n = pts.size
      segs = closed ? n : n - 1
      pieces = [] of Array(Point)
      segs.times do |i|
        a, b = pts[i], pts[(i + 1) % n]
        nx, ny = normal(a, b)
        pieces << positive([{a[0] + nx * hw, a[1] + ny * hw}, {b[0] + nx * hw, b[1] + ny * hw},
                            {b[0] - nx * hw, b[1] - ny * hw}, {a[0] - nx * hw, a[1] - ny * hw}])
      end
      (closed ? (0...n) : (1...n - 1)).each do |i|
        join(pts[(i - 1) % n], pts[i], pts[(i + 1) % n], hw).try { |j| pieces << j }
      end
      pieces
    end

    # The wedge outside a corner at `p`, between the segment from `a` and
    # the segment to `b`.
    private def self.join(a : Point, p : Point, b : Point, hw : Float64) : Array(Point)?
      n0 = normal(a, p)
      n1 = normal(p, b)
      d0 = {p[0] - a[0], p[1] - a[1]}
      d1 = {b[0] - p[0], b[1] - p[1]}
      cross = d0[0] * d1[1] - d0[1] * d1[0]
      return nil if cross.abs < 1e-12
      s = cross > 0 ? -1.0 : 1.0 # the outer side
      o0 = {p[0] + s * n0[0] * hw, p[1] + s * n0[1] * hw}
      o1 = {p[0] + s * n1[0] * hw, p[1] + s * n1[1] * hw}
      cos = n0[0] * n1[0] + n0[1] * n1[1] # cos of the turn
      ratio = Math.sqrt(2 / (1 + cos))    # miter length / stroke width
      if ratio > MITER_LIMIT
        positive([p, o0, o1])
      else
        k = hw / (1 + cos)
        m = {p[0] + s * (n0[0] + n1[0]) * k, p[1] + s * (n0[1] + n1[1]) * k}
        positive([p, o0, m, o1])
      end
    end

    # A line cut into dashes by an SVG `stroke-dasharray` from offset 0:
    # on, off, on, ... repeating, an odd list read twice over.
    def self.dashes(a : Point, b : Point, pattern : Array(Float64)) : Array({Point, Point})
      pattern = pattern + pattern if pattern.size.odd?
      len = Math.hypot(b[0] - a[0], b[1] - a[1])
      return [{a, b}] if len == 0 || pattern.sum <= 0
      ux, uy = (b[0] - a[0]) / len, (b[1] - a[1]) / len
      acc = [] of {Point, Point}
      t = 0.0
      i = 0
      while t < len
        step = pattern[i % pattern.size]
        e = {t + step, len}.min
        acc << { {a[0] + ux * t, a[1] + uy * t}, {a[0] + ux * e, a[1] + uy * e} } if i.even? && e > t
        t += step
        i += 1
      end
      acc
    end

    private def self.normal(a : Point, b : Point) : Point
      dx, dy = b[0] - a[0], b[1] - a[1]
      l = Math.hypot(dx, dy)
      {-dy / l, dx / l}
    end

    private def self.dedupe(points : Array(Point), closed : Bool) : Array(Point)
      acc = [] of Point
      points.each { |p| acc << p unless acc.last?.try { |q| (q[0] - p[0]).abs < 1e-9 && (q[1] - p[1]).abs < 1e-9 } }
      acc.pop if closed && acc.size > 1 && (acc[0][0] - acc[-1][0]).abs < 1e-9 && (acc[0][1] - acc[-1][1]).abs < 1e-9
      acc
    end

    def self.area(poly : Array(Point)) : Float64
      s = 0.0
      poly.each_with_index { |a, i| b = poly[(i + 1) % poly.size]; s += a[0] * b[1] - b[0] * a[1] }
      s / 2
    end

    private def self.positive(poly : Array(Point)) : Array(Point)
      area(poly) < 0 ? poly.reverse : poly
    end
  end
end
