module PlantUML::Description
  # A use case's ellipse (12 S52), as 1.2026.10 fits it round its label
  # (`TextBlockInEllipse`, `Footprint`, `ContainingEllipse` and
  # `SmallestEnclosingCircle`, read at a00eddaf): the corners of each
  # line's box, squeezed by the block's ratio, inside the smallest circle,
  # stretched back.
  module Usecase
    alias Point = {Float64, Float64}

    # What the ellipse grows by, each way (`UEllipse.bigger(6)`).
    GROW = 6.0
    # How far the text is drawn above where the ellipse centers it.
    RAISE = 2.0

    # The fit, for lines `{width, height, ascent}` centered in their block:
    # the ellipse's width and height, and the block's corner from the
    # ellipse's box's.
    def self.fit(lines : Array({Float64, Float64, Float64})) : {Float64, Float64, Float64, Float64}
      bw = lines.max_of?(&.[0]) || 0.0
      bh = lines.sum(&.[1])
      alpha = (bh / bw).clamp(0.2, 0.8)
      points = [] of Point
      top = 0.0
      lines.each do |(w, h, a)|
        x = (bw - w) / 2
        # `Footprint.drawText`: the run's top is 1.5 under its height above
        # its baseline.
        y = top + a - h + 1.5
        {x, y, x, y + h, x + w, y, x + w, y + h}.each_slice(2) do |(px, py)|
          q = {px, py / alpha}
          points << q unless points.includes?(q)
        end
        top += h
      end
      center, r = smallest(points.size, points, 0, points.dup)
      w = 2 * r + GROW
      h = 2 * r * alpha + GROW
      {w, h, w / 2 - center[0], h / 2 - center[1] * alpha - RAISE}
    end

    # `SmallestEnclosingCircle.findSec`: Welzl's recursion, in the order
    # the points came. `b` holds the boundary points found so far.
    private def self.smallest(n : Int32, p : Array(Point), m : Int32, b : Array(Point)) : {Point, Float64}
      circle = case m
               when 1 then {b[0], 0.0}
               when 2 then diameter(b[0], b[1])
               when 3 then return through(b[0], b[1], b[2])
               else        { {0.0, 0.0}, 0.0 }
               end
      n.times do |i|
        if distance(circle[0], p[i]) > circle[1]
          b[m] = p[i]
          circle = smallest(i, p, m + 1, b)
        end
      end
      circle
    end

    private def self.diameter(a : Point, b : Point) : {Point, Float64}
      c = {(a[0] + b[0]) / 2, (a[1] + b[1]) / 2}
      {c, distance(a, c)}
    end

    # `Circle.getCircle`: the circle through three points, the first two
    # swapped when the last two are level.
    private def self.through(p1 : Point, p2 : Point, p3 : Point) : {Point, Float64}
      p1, p2 = p2, p1 if p3[1] == p2[1]
      num1 = p3[0] * p3[0] * (p1[1] - p2[1]) +
             (p1[0] * p1[0] + (p1[1] - p2[1]) * (p1[1] - p3[1])) * (p2[1] - p3[1]) +
             p2[0] * p2[0] * (-p1[1] + p3[1])
      den1 = 2 * (p3[0] * (p1[1] - p2[1]) + p1[0] * (p2[1] - p3[1]) + p2[0] * (-p1[1] + p3[1]))
      x = num1 / den1
      y = (p2[1] + p3[1]) / 2 - (p3[0] - p2[0]) / (p3[1] - p2[1]) * (x - (p2[0] + p3[0]) / 2)
      c = {x, y}
      {c, distance(c, p1)}
    end

    private def self.distance(a : Point, b : Point) : Float64
      Math.sqrt((a[0] - b[0]) ** 2 + (a[1] - b[1]) ** 2)
    end
  end
end
