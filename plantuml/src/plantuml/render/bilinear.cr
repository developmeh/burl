module PlantUML::Render
  # Java2D's bilinear scale of an ARGB image, pixel for pixel. 1.2026.8
  # scales a sprite with `AffineTransformOp` and `TYPE_BILINEAR`
  # (`PortableImageAwt.scale`), which the JDK hands to its native medialib:
  # `mlib_ImageAffine` with `MLIB_BILINEAR` and `MLIB_EDGE_SRC_EXTEND`
  # (`awt_ImagingLib.c`, `transformBI`). This is that code, ported from the
  # flake lock's JDK (21.0.12+8) source, `libmlib_image`: the clipping of
  # `mlib_AffineEdges` (`mlib_ImageScanPoly.c`), the 16.16 fixed-point
  # interior of `mlib_ImageAffine_u8_4ch_bl` (`mlib_c_ImageAffine_BL.c`),
  # and the floating-point border of `mlib_ImageAffineEdgeExtend_BL`
  # (`mlib_ImageAffineEdge.c`). Each of the four channels is interpolated
  # on its own, alpha unpremultiplied, as medialib reads the raster's bytes.
  # Only a scale is ported: no rotation, shear or translation.
  module Bilinear
    SHIFT = 16
    MASK  = (1 << SHIFT) - 1
    ROUND = 1 << (SHIFT - 1)

    # One pass's rows, as `mlib_AffineEdges` leaves them in its param: each
    # row's first and last destination pixel, and the source point of the
    # first, in 16.16.
    private record Edges, left : Array(Int32), right : Array(Int32), xs : Array(Int32), ys : Array(Int32),
      top : Int32, bot : Int32, dx : Int32, dy : Int32

    # `src` scaled by `s`, `round(w * s)` by `round(h * s)` pixels, each one
    # `0xAARRGGBB`.
    def self.scale(src : Array(UInt32), w : Int32, h : Int32, s : Float64) : {Array(UInt32), Int32, Int32}
      dw = (w * s + 0.5).floor.to_i
      dh = (h * s + 0.5).floor.to_i
      sb = Bytes.new(w * h * 4)
      src.each_with_index { |p, i| 4.times { |k| sb[i * 4 + k] = (p >> (8 * k)).to_u8! } }
      db = Bytes.new(dw * dh * 4)
      inner = edges(w, h, dw, dh, s, process: false)
      interior(sb, w, h, db, dw, inner)
      border(sb, w, h, db, dw, inner, edges(w, h, dw, dh, s, process: true))
      out = Array(UInt32).new(dw * dh) do |i|
        (0...4).reduce(0_u32) { |acc, k| acc | (db[i * 4 + k].to_u32 << (8 * k)) }
      end
      {out, dw, dh}
    end

    # `SAT_32`: a double to an int, saturated, truncated toward zero.
    private def self.sat32(v : Float64) : Int32
      return Int32::MAX if v >= Int32::MAX
      return Int32::MIN if v <= Int32::MIN
      v.to_i32!
    end

    # `mlib_AffineEdges` for the matrix `[s 0 0; 0 s 0]`, kw = kh = 2 and
    # kw1 = kh1 = 0 (bilinear). `process` is its `edge < 0` call, the one
    # whose clip is the whole source and which the border pass reads.
    private def self.edges(sw : Int32, sh : Int32, dw : Int32, dh : Int32, s : Float64, process : Bool) : Edges
      e = Edges.new(Array(Int32).new(dh, 0), Array(Int32).new(dh, 0), Array(Int32).new(dh, 0), Array(Int32).new(dh, 0), 0, -1, 0, 0)
      clip = clip(sw, sh, process)
      return e if clip.x >= clip.w || clip.y >= clip.h
      span = scan(corners(clip, s), dh, e.left, e.right) || return e
      top, bot = span
      sdx, sdy = clip_rows(e, top, bot, dw, s, clip)
      while top <= bot && e.left[top] > e.right[top]
        top += 1
      end
      while top < bot && e.left[bot] > e.right[bot]
        bot -= 1
      end
      e.copy_with(top: top, bot: bot, dx: sdx, dy: sdy)
    end

    # The source rectangle a pass may read, and the half-pixel `delta` the
    # bilinear pass shifts it by.
    private record Clip, x : Float64, y : Float64, w : Float64, h : Float64, delta : Float64

    private def self.clip(sw : Int32, sh : Int32, process : Bool) : Clip
      return Clip.new(0.0, 0.0, sw.to_f, sh.to_f, 0.0) if process
      delta = -0.5
      Clip.new(0 - delta, 0 - delta, sw - (1 - (0 - delta)), sh - (1 - (0 - delta)), delta)
    end

    # The clip's four corners in destination space, less half a pixel, in
    # medialib's order for a positive determinant.
    private def self.corners(c : Clip, s : Float64) : Array({Float64, Float64})
      [{c.x * s - 0.5, c.y * s - 0.5}, {c.w * s - 0.5, c.y * s - 0.5}, {c.w * s - 0.5, c.h * s - 0.5}, {c.x * s - 0.5, c.h * s - 0.5}]
    end

    # Each destination row's first and last pixel inside the corners'
    # quadrilateral, walked down its left and right edges from the top
    # corner. The rows it spans, or nil when none is on the page.
    private def self.scan(coords : Array({Float64, Float64}), dh : Int32, left : Array(Int32), right : Array(Int32)) : {Int32, Int32}?
      top_idx = 0
      (1...4).each { |i| top_idx = i if coords[i][1] < coords[top_idx][1] }
      d_top = coords[top_idx][1]
      top = sat32(d_top)
      return nil if top >= dh
      if d_top < 0.0
        top = 0
      elsif d_top == top
        level = [coords[top_idx][0]] + {(top_idx + 1) & 3, (top_idx - 1) & 3}.select { |n| coords[n][1] == d_top }.map { |n| coords[n][0] }
        left[top] = ceil32(level.min)
        right[top] = sat32(level.max)
      else
        top += 1
      end
      2.times { |i| walk(coords[(top_idx - i) & 3], coords[(top_idx - i - 1) & 3], dh) { |j, x| left[j] = ceil32(x) } }
      bot = -1
      2.times do |i|
        walk(coords[(top_idx + i) & 3], coords[(top_idx + i + 1) & 3], dh) { |j, x| right[j] = sat32(x) }.try { |y2| bot = y2 }
      end
      {top, bot}
    end

    # `t >= x ? t : ++t` after `SAT32`: `x` rounded up, saturated.
    private def self.ceil32(x : Float64) : Int32
      return Int32::MAX if x >= Int32::MAX
      t = sat32(x)
      t >= x ? t : t + 1
    end

    # One edge from `p1` down to `p2`: each row it crosses, with the edge's
    # x there. The last row it reaches, or nil for a level edge.
    private def self.walk(p1 : {Float64, Float64}, p2 : {Float64, Float64}, dh : Int32, & : Int32, Float64 ->) : Int32?
      dx1, dy1 = p1
      dx2, dy2 = p2
      return nil if dy1 == dy2
      slope = (dx2 - dx1) / (dy2 - dy1)
      return nil unless slope.finite?
      y1 = dy1 < 0.0 ? 0 : sat32(dy1 + 1)
      y2 = {sat32(dy2), dh - 1}.min
      x = dx1 + slope * (y1 - dy1)
      (y1..y2).each do |j|
        yield j, x
        x += slope
      end
      y2
    end

    # Each row trimmed to the pixels whose centres map inside the clip, and
    # its first pixel's source point in 16.16. The per-pixel step, which a
    # row whose last step would leave the clip trims by one for itself and
    # every row after it, as medialib does.
    private def self.clip_rows(e : Edges, top : Int32, bot : Int32, dw : Int32, s : Float64, c : Clip) : {Int32, Int32}
      # The determinant, `a * d - b * c` with b = c = 0, and its inverse.
      det = s * s
      inv = 1.0 / det
      d_cl = {c.x * det, c.y * det, c.w * det, c.h * det}
      cl = {c.x, c.y, c.w, c.h}.map { |v| (v + c.delta).to_i32! }
      sdx = (s * inv * (1 << SHIFT)).to_i32!
      sdy = 0
      outside = ->(px : Float64, py : Float64) { px < d_cl[0] || px >= d_cl[2] || py < d_cl[1] || py >= d_cl[3] }
      (top..bot).each do |i|
        x_left = {e.left[i], 0}.max
        x_right = {e.right[i], dw - 1}.min
        ii = i + 0.5
        dxs, dys = (x_left + 0.5) * s, ii * s
        if outside.call(dxs, dys)
          dxs += s
          x_left += 1 if x_left < Int32::MAX
          x_right = -1 if outside.call(dxs, dys)
        end
        dxe, dye = (x_right + 0.5) * s, ii * s
        if outside.call(dxe, dye)
          dxe -= s
          x_right -= 1 if x_right > Int32::MIN
          x_right = -1 if outside.call(dxe, dye)
        end
        xs = fixed(dxs * inv + c.delta, cl[0], cl[2])
        ys = fixed(dys * inv + c.delta, cl[1], cl[3])
        if x_right >= x_left
          x_e = ((x_right - x_left) &* sdx &+ xs) >> SHIFT
          y_e = ((x_right - x_left) &* sdy &+ ys) >> SHIFT
          sdx += sdx > 0 ? -1 : 1 if x_e < cl[0] || x_e >= cl[2]
          sdy += sdy > 0 ? -1 : 1 if y_e < cl[1] || y_e >= cl[3]
        end
        e.left[i], e.right[i], e.xs[i], e.ys[i] = x_left, x_right, xs, ys
      end
      {sdx, sdy}
    end

    # `v` in 16.16, its whole part clamped to `lo...hi`.
    private def self.fixed(v : Float64, lo : Int32, hi : Int32) : Int32
      f = (v * (1 << SHIFT)).to_i32!
      return lo << SHIFT if (f >> SHIFT) < lo
      return (hi << SHIFT) - 1 if (f >> SHIFT) >= hi
      f
    end

    # The source row medialib's `lineAddr` gives for `y`: the first row
    # above the image, the last at and below its last row.
    private def self.row(y : Int32, sh : Int32) : Int32
      y.clamp(0, sh - 1)
    end

    # `mlib_ImageAffine_u8_4ch_bl`: every pixel the clip keeps, in 16.16.
    # The second row is the one after `y` in memory, which the clip keeps
    # inside the image.
    private def self.interior(sb : Bytes, sw : Int32, sh : Int32, db : Bytes, dw : Int32, e : Edges) : Nil
      (e.top..e.bot).each do |j|
        x_left, x_right = e.left[j], e.right[j]
        next if x_left > x_right
        xx, yy = e.xs[j], e.ys[j]
        (x_left..x_right).each do |i|
          fdx = xx & MASK
          fdy = yy & MASK
          p0 = (row(yy >> SHIFT, sh) * sw + (xx >> SHIFT)) * 4
          p1 = p0 + sw * 4
          4.times do |k|
            a00 = sb[p0 + k].to_i32
            a01 = sb[p0 + 4 + k].to_i32
            a10 = sb[p1 + k].to_i32
            a11 = sb[p1 + 4 + k].to_i32
            pix0 = a00 + ((fdy * (a10 - a00) + ROUND) >> SHIFT)
            pix1 = a01 + ((fdy * (a11 - a01) + ROUND) >> SHIFT)
            db[(j * dw + i) * 4 + k] = (pix0 + ((fdx * (pix1 - pix0) + ROUND) >> SHIFT)).to_u8!
          end
          xx &+= e.dx
          yy &+= e.dy
        end
      end
    end

    # `mlib_ImageAffineEdgeExtend_BL`: the pixels of the whole-source pass
    # that the interior did not draw, read with the source's edge repeated,
    # in doubles, truncated.
    private def self.border(sb : Bytes, sw : Int32, sh : Int32, db : Bytes, dw : Int32, inner : Edges, outer : Edges) : Nil
      line = ->(j : Int32, from : Int32, to : Int32, x0 : Int32, y0 : Int32) do
        xx, yy = x0, y0
        (from...to).each do |i|
          y_src = (yy - 32768) >> SHIFT
          x_src = (xx - 32768) >> SHIFT
          t = ((xx - 32768) & MASK) / (1 << SHIFT).to_f
          u = ((yy - 32768) & MASK) / (1 << SHIFT).to_f
          x_delta = x_src + 1 < sw ? 4 : 0
          y_delta = y_src + 1 < sh ? sw * 4 : 0
          if x_src < 0
            x_src += 1
            x_delta = 0
          end
          if y_src < 0
            y_src += 1
            y_delta = 0
          end
          sp = (row(y_src, sh) * sw + x_src) * 4
          4.times do |k|
            a00 = sb[sp + k].to_f
            a01 = sb[sp + k + x_delta].to_f
            a10 = sb[sp + k + y_delta].to_f
            a11 = sb[sp + k + y_delta + x_delta].to_f
            pix = (a00 * (1 - t) + a01 * t) * (1 - u) + (a10 * (1 - t) + a11 * t) * u
            db[(j * dw + i) * 4 + k] = pix.to_u8!
          end
          xx &+= outer.dx
          yy &+= outer.dy
        end
      end

      i = outer.top
      while i < inner.top
        line.call(i, outer.left[i], outer.right[i] + 1, outer.xs[i], outer.ys[i])
        i += 1
      end
      while i <= inner.bot
        x_left_e, x_right_e = outer.left[i], outer.right[i] + 1
        x_left, x_right = inner.left[i], inner.right[i] + 1
        if x_left < x_right
          line.call(i, x_left_e, x_left, outer.xs[i], outer.ys[i])
        else
          x_right = x_left_e
        end
        line.call(i, x_right, x_right_e, outer.xs[i] &+ outer.dx &* (x_right - x_left_e), outer.ys[i] &+ outer.dy &* (x_right - x_left_e))
        i += 1
      end
      while i <= outer.bot
        line.call(i, outer.left[i], outer.right[i] + 1, outer.xs[i], outer.ys[i])
        i += 1
      end
    end
  end
end
