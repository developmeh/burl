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

    # A business use case's margin, each side (12 S54; `USymbolUsecase`'s
    # `withMargin(tmp, 7, 0)`).
    BUSINESS_MARGIN = 7.0

    # The fit, for lines `{box, width, height, ascent}` centered in their
    # block, which is as wide as the widest box: the ellipse's width and
    # height, and the block's corner from the ellipse's box's. A
    # stereotype's box has 1 of room each side, which counts in the ratio
    # and the centering but not in the points (12 S54). A `margin` widens
    # the block each side, as `TextBlockMarged` does: the ratio is the
    # wider block's, and its corners, the `UEmpty` it draws, are the first
    # points (12 S54).
    def self.fit(lines : Array({Float64, Float64, Float64, Float64}), margin : Float64 = 0.0) : {Float64, Float64, Float64, Float64}
      bw = lines.max_of?(&.[0]) || 0.0
      bh = lines.sum(&.[2])
      alpha = (bh / (bw + 2 * margin)).clamp(0.2, 0.8)
      points = [] of Point
      if margin > 0
        points << {0.0, 0.0}
        points << {bw + 2 * margin, bh / alpha}
      end
      top = 0.0
      lines.each do |(_, w, h, a)|
        x = margin + (bw - w) / 2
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
      {w, h, w / 2 - center[0] + margin, h / 2 - center[1] * alpha - RAISE}
    end

    # A business use case's line (12 S54; `USymbolUsecase.specialBusiness`),
    # for an ellipse `w` by `h`: its two ends from the ellipse's box's
    # corner, on the ellipse scaled by 0.99, at -t1 and at -t2, the angle
    # the ellipse turned by pi/4 pairs with t1 (`RotatedEllipse`).
    def self.slash(w : Float64, h : Float64) : {Point, Point}
      t1 = 20.0 * Math::PI / 180
      beta = Math::PI / 4
      z = (w / 2) * Math.cos(t1) * Math.cos(beta) - (h / 2) * Math.sin(t1) * Math.sin(beta)
      a = (w / 2) * Math.cos(beta)
      b = (h / 2) * Math.sin(beta)
      t2 = -Math.acos(2 * a * z / (a * a + b * b) - Math.cos(t1))
      sw, sh = w * 0.99, h * 0.99
      at = ->(t : Float64) { {sw / 2 + sw / 2 * Math.cos(t), sh / 2 + sh / 2 * Math.sin(t)} }
      {at.call(-t1), at.call(-t2)}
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
