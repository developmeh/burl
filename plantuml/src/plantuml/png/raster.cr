module PlantUML::PNG
  alias Point = {Float64, Float64}

  # How much of each pixel a set of closed polygons covers, exactly: each
  # edge deposits the signed area it sweeps into the cells it crosses,
  # and a running sum along each row turns those into coverage (the
  # accumulation rasteriser of font-rs and stb_truetype). Winding is
  # nonzero to the extent the summed coverage saturates at 1, which is
  # exact wherever contours do not overlap and holds for the outlines,
  # strokes and fills the shard draws.
  #
  # The mask spans only its polygons' bounding box, so no edge needs
  # clipping; `Canvas#paint` clips it to the image.
  class Mask
    getter x0 : Int32
    getter y0 : Int32
    getter w : Int32
    getter h : Int32

    @acc : Array(Float64)

    def self.of(polygons : Array(Array(Point))) : Mask?
      pts = polygons.flat_map(&.itself)
      return nil if pts.empty?
      x0 = pts.min_of(&.[0]).floor.to_i
      y0 = pts.min_of(&.[1]).floor.to_i
      x1 = pts.max_of(&.[0]).ceil.to_i
      y1 = pts.max_of(&.[1]).ceil.to_i
      m = new(x0, y0, x1 - x0, y1 - y0)
      polygons.each do |poly|
        poly.each_with_index { |a, i| m.edge(a, poly[(i + 1) % poly.size]) }
      end
      m
    end

    def initialize(@x0, @y0, @w, @h)
      @acc = Array(Float64).new((@w + 2) * @h, 0.0)
    end

    # One edge, in image coordinates.
    def edge(a : Point, b : Point) : Nil
      ax, ay = a[0] - @x0, a[1] - @y0
      bx, by = b[0] - @x0, b[1] - @y0
      return if ay == by
      dir = 1.0
      if ay > by
        dir = -1.0
        ax, ay, bx, by = bx, by, ax, ay
      end
      dxdy = (bx - ax) / (by - ay)
      x = ax
      stride = @w + 2
      y = ay.floor.to_i
      while y < by && y < @h
        if y >= 0
          top = {y.to_f, ay}.max
          dy = {(y + 1).to_f, by}.min - top
          xnext = x + dxdy * dy
          deposit(y * stride, x, xnext, dy * dir)
          x = xnext
        end
        y += 1
      end
    end

    private def deposit(row : Int32, xa : Float64, xb : Float64, d : Float64) : Nil
      l, r = xa < xb ? {xa, xb} : {xb, xa}
      lf = l.floor
      li = lf.to_i
      ri = r.ceil.to_i
      if ri <= li + 1
        # The edge stays in one cell: the area right of its mid-x.
        xm = 0.5 * (xa + xb) - lf
        @acc[row + li] += d - d * xm
        @acc[row + li + 1] += d * xm
      else
        s = 1.0 / (r - l)
        lfrac = l - lf
        a0 = 0.5 * s * (1 - lfrac) ** 2
        rfrac = r - ri + 1
        am = 0.5 * s * rfrac ** 2
        @acc[row + li] += d * a0
        if ri == li + 2
          @acc[row + li + 1] += d * (1 - a0 - am)
        else
          a1 = s * (1.5 - lfrac)
          @acc[row + li + 1] += d * (a1 - a0)
          (li + 2...ri - 1).each { |xi| @acc[row + xi] += d * s }
          a2 = a1 + (ri - li - 3) * s
          @acc[row + ri - 1] += d * (1 - a2 - am)
        end
        @acc[row + ri] += d * am
      end
    end

    # Coverage 0..1 of each pixel, row by row.
    def each_coverage(& : Int32, Int32, Float64 ->) : Nil
      stride = @w + 2
      @h.times do |y|
        sum = 0.0
        stride.times do |x|
          sum += @acc[y * stride + x]
          c = sum.abs
          yield @x0 + x, @y0 + y, c > 1 ? 1.0 : c if c > 1e-9
        end
      end
    end
  end

  # An image painted by masks in document order, each blended over what
  # is there as SVG's source-over blends it. It starts white, or, when
  # `transparent` (a page whose background is `transparent` or `none`),
  # with nothing on it; the colour is then premultiplied by an alpha of
  # its own, which an opaque canvas does not keep.
  class Canvas
    getter width : Int32
    getter height : Int32

    def initialize(@width, @height, transparent : Bool = false)
      @value = Array(Float64).new(@width * @height * 3, transparent ? 0.0 : 1.0)
      @alpha = transparent ? Array(Float64).new(@width * @height, 0.0) : nil
    end

    # Every pixel set to `colour`, opaque.
    def fill(colour : {Float64, Float64, Float64}) : Nil
      (@width * @height).times { |p| 3.times { |k| @value[p * 3 + k] = colour[k] } }
      @alpha.try(&.fill(1.0))
    end

    def paint(mask : Mask?, colour : {Float64, Float64, Float64}, opacity : Float64 = 1.0) : Nil
      return unless mask
      alpha = @alpha
      mask.each_coverage do |x, y, c|
        next unless 0 <= x < @width && 0 <= y < @height
        a = c * opacity
        p = y * @width + x
        3.times { |k| @value[p * 3 + k] = @value[p * 3 + k] * (1 - a) + colour[k] * a }
        alpha[p] = alpha[p] * (1 - a) + a if alpha
      end
    end

    # 4 when some pixel is not opaque, so the image carries an alpha
    # channel; otherwise 3, and an opaque page is the RGB it always was
    # (the refusal picture too, whose white rect covers its transparent
    # page).
    def channels : Int32
      (al = @alpha) && al.any? { |v| v < 1.0 } ? 4 : 3
    end

    # The image as 8-bit RGB, or as RGBA with straight (unpremultiplied)
    # colour when `channels` is 4: a pixel nothing covers is (0,0,0,0),
    # and a #181818 line at half coverage is `#1818187E`, as 1.2026.3 and
    # 1.2026.8 both write a transparent page (measured 2026-10-11).
    def bytes : Bytes
      n = channels
      px = Bytes.new(@width * @height * n)
      al = @alpha
      (@width * @height).times do |p|
        a = al ? al[p] : 1.0
        3.times do |k|
          v = @value[p * 3 + k]
          px[p * n + k] = n == 3 ? Canvas.byte(v) : a > 0 ? Canvas.byte(v / a) : 0_u8
        end
        px[p * n + 3] = Canvas.byte(a) if n == 4
      end
      px
    end

    def self.byte(v : Float64) : UInt8
      (v.clamp(0.0, 1.0) * 255).round.to_u8
    end
  end
end
