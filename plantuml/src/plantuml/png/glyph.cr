module PlantUML::PNG
  # A TrueType glyph's contours (the `glyf` table, OpenType §5.3.3), in
  # font units, y up: the quadratic splines flattened to points, the
  # implied on-curve midpoints restored, a composite's components placed
  # by their offsets and 2x2 transforms. No hinting, as rsvg-convert and
  # resvg draw at the scales the raster check compares.
  module Glyph
    BE    = IO::ByteFormat::BigEndian
    STEPS = 8 # line segments per quadratic

    alias Matrix = {Float64, Float64, Float64, Float64, Float64, Float64} # a b c d e f

    IDENTITY = {1.0, 0.0, 0.0, 1.0, 0.0, 0.0}

    def self.contours(font : PDF::TTF, gid : Int32, m : Matrix = IDENTITY, depth : Int32 = 0) : Array(Array(Point))
      raise ArgumentError.new("composite glyphs nested too deep") if depth > 8
      g = font.glyph(gid)
      return [] of Array(Point) if g.size < 10
      n = BE.decode(Int16, g[0, 2])
      n >= 0 ? simple(g, n.to_i, m) : composite(font, g, m, depth)
    end

    private def self.u16(g : Bytes, o : Int32) : Int32
      BE.decode(UInt16, g[o, 2]).to_i
    end

    private def self.i16(g : Bytes, o : Int32) : Int32
      BE.decode(Int16, g[o, 2]).to_i
    end

    private def self.apply(m : Matrix, x : Float64, y : Float64) : Point
      {m[0] * x + m[2] * y + m[4], m[1] * x + m[3] * y + m[5]}
    end

    private def self.simple(g : Bytes, n : Int32, m : Matrix) : Array(Array(Point))
      ends = (0...n).map { |i| u16(g, 10 + 2 * i) }
      count = n == 0 ? 0 : ends.last + 1
      o = 10 + 2 * n
      o += 2 + u16(g, o) # instructions
      flags = Array(UInt8).new(count, 0_u8)
      i = 0
      while i < count
        f = g[o]
        o += 1
        flags[i] = f
        i += 1
        if f & 0x08 != 0
          g[o].times { flags[i] = f; i += 1 }
          o += 1
        end
      end
      xs = Array(Int32).new(count, 0)
      ys = Array(Int32).new(count, 0)
      {xs, ys}.each_with_index do |coords, axis|
        short, same = axis == 0 ? {0x02, 0x10} : {0x04, 0x20}
        v = 0
        count.times do |k|
          f = flags[k]
          if f & short != 0
            d = g[o].to_i
            o += 1
            v += f & same != 0 ? d : -d
          elsif f & same == 0
            v += i16(g, o)
            o += 2
          end
          coords[k] = v
        end
      end
      start = 0
      ends.map do |e|
        pts = (start..e).map { |k| {xs[k].to_f, ys[k].to_f, flags[k] & 0x01 != 0} }
        start = e + 1
        flatten(pts).map { |(x, y)| apply(m, x, y) }
      end.reject(&.size.<(3))
    end

    # On- and off-curve points to a polyline: between two off-curve
    # points an on-curve point is implied at their midpoint.
    private def self.flatten(pts : Array({Float64, Float64, Bool})) : Array(Point)
      return [] of Point if pts.empty?
      # Start on an on-curve point, implying one if there is none.
      first = pts.index(&.[2])
      if first
        pts = pts[first..] + pts[0...first]
      else
        a, b = pts[0], pts[1 % pts.size]
        pts = [{(a[0] + b[0]) / 2, (a[1] + b[1]) / 2, true}] + pts[1..] + [pts[0]]
      end
      acc = [{pts[0][0], pts[0][1]}] of Point
      cur = acc[0]
      ctrl : Point? = nil
      (pts[1..] + [pts[0]]).each do |(x, y, on)|
        if on
          if c = ctrl
            quad(acc, cur, c, {x, y})
            ctrl = nil
          else
            acc << {x, y}
          end
          cur = {x, y}
        else
          if c = ctrl
            mid = {(c[0] + x) / 2, (c[1] + y) / 2}
            quad(acc, cur, c, mid)
            cur = mid
          end
          ctrl = {x, y}
        end
      end
      acc.pop if acc.size > 1 && acc[0] == acc[-1]
      acc
    end

    private def self.quad(acc : Array(Point), a : Point, c : Point, b : Point) : Nil
      (1..STEPS).each do |s|
        t = s / STEPS
        u = 1 - t
        acc << {u * u * a[0] + 2 * u * t * c[0] + t * t * b[0], u * u * a[1] + 2 * u * t * c[1] + t * t * b[1]}
      end
    end

    private def self.composite(font : PDF::TTF, g : Bytes, m : Matrix, depth : Int32) : Array(Array(Point))
      acc = [] of Array(Point)
      o = 10
      loop do
        flags = u16(g, o)
        gid = u16(g, o + 2)
        o += 4
        if flags & 0x01 != 0
          dx, dy = i16(g, o), i16(g, o + 2)
          o += 4
        else
          dx, dy = g[o].to_i8!.to_i, g[o + 1].to_i8!.to_i
          o += 2
        end
        raise ArgumentError.new("a composite glyph placed by point numbers") if flags & 0x02 == 0
        a, b, c, d = 1.0, 0.0, 0.0, 1.0
        f2 = ->(at : Int32) { i16(g, at) / 16384.0 }
        if flags & 0x08 != 0
          a = d = f2.call(o)
          o += 2
        elsif flags & 0x40 != 0
          a, d = f2.call(o), f2.call(o + 2)
          o += 4
        elsif flags & 0x80 != 0
          a, b, c, d = f2.call(o), f2.call(o + 2), f2.call(o + 4), f2.call(o + 6)
          o += 8
        end
        # The component's transform, then ours.
        e, f = dx.to_f, dy.to_f
        local = {m[0] * a + m[2] * b, m[1] * a + m[3] * b, m[0] * c + m[2] * d, m[1] * c + m[3] * d,
                 m[0] * e + m[2] * f + m[4], m[1] * e + m[3] * f + m[5]}
        acc.concat(contours(font, gid, local, depth + 1))
        break if flags & 0x20 == 0
      end
      acc
    end
  end
end
