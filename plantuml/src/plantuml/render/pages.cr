module PlantUML::Render
  # The pages `newpage` divides a diagram into (§8.10, T46; ruling I:
  # 1.2026.8's pages, see `NewpageTile`).
  module Pages
    CLIP = 1.0 # a page's clip reaches 1 past its end

    # Each page's span of the body, in body y: from the previous newpage
    # tile's top (0 for the first) to this one's top + its height, or the
    # whole body for the last.
    def self.spans(tiles : Array(Tile), body_h : Float64) : Array({Float64, Float64})
      tops = tiles.compact_map { |t| t.top if t.is_a?(NewpageTile) }
      starts = [0.0] + tops
      ends = tops.map { |t| {t + NewpageTile::HEIGHT, body_h}.min } + [body_h]
      starts.zip(ends)
    end

    # A page's clip on the canvas, `{top, bottom}`: from its span's start
    # to 1 past its end (`PlayingSpaceWithParticipants.drawU`'s `UClip`,
    # v1.2026.8). nil on a one-page diagram, which 1.2026.8 does not clip.
    def self.clip(layout : Layout) : {Float64, Float64}?
      return nil if layout.page_count == 1
      {layout.cy(layout.page_span[0]), layout.cy(layout.page_span[1]) + CLIP}
    end

    # `UClip.getClippedLine` in y, the clip being unbounded in x: a line with
    # both ends inside is kept; with both outside it is dropped unless it is
    # vertical and still spans something once clamped; with one inside a
    # vertical line is clamped (to zero length, when the other end is on the
    # edge) and any other is dropped.
    def self.line(x1 : Float64, y1 : Float64, x2 : Float64, y2 : Float64, clip : {Float64, Float64}) : {Float64, Float64, Float64, Float64}?
      lo, hi = clip
      in1, in2 = lo <= y1 <= hi, lo <= y2 <= hi
      return {x1, y1, x2, y2} if in1 && in2
      return nil unless x1 == x2
      a, b = y1.clamp(lo, hi), y2.clamp(lo, hi)
      return nil if !in1 && !in2 && a == b
      {x1, a, x2, b}
    end

    # `UClip.getClippedRectangle` in y, and `DriverRectangleSvg` dropping
    # what is left 0 tall or less: `{y, h}` or nil.
    def self.rect(y : Float64, h : Float64, clip : {Float64, Float64}) : {Float64, Float64}?
      top, bottom = {y, clip[0]}.max, {y + h, clip[1]}.min
      bottom - top > 0 ? {top, bottom - top} : nil
    end

    # A primitive as the page's clip leaves it, by the rule of the SVG
    # driver that draws it (`klimt/drawing/svg/Driver*Svg`, v1.2026.8): a
    # rect is cut (`rect`) and a line clipped (`line`); a text is kept
    # when its x and baseline are inside, a polygon when every point is,
    # and a path or an ellipse when its bounding box is, and otherwise
    # each is dropped whole. A group keeps its title whatever is left
    # inside.
    def self.prim(prim : DL::Prim, clip : {Float64, Float64}) : DL::Prim?
      inside = ->(y : Float64) { clip[0] <= y <= clip[1] }
      case prim
      when DL::Group
        DL::Group.new(prim.children.compact_map { |c| prim(c, clip) }, title: prim.title, klass: prim.klass, source_line: prim.source_line)
      when DL::Rect
        rect(prim.y, prim.h, clip).try { |(y, h)| DL::Rect.new(prim.x, y, prim.w, h, prim.paint, prim.rx, prim.ry) }
      when DL::Line
        line(prim.x1, prim.y1, prim.x2, prim.y2, clip).try { |(x1, y1, x2, y2)| DL::Line.new(x1, y1, x2, y2, prim.paint) }
      when DL::Text
        prim if inside.call(prim.y)
      when DL::Poly
        prim if prim.points.all? { |(_, y)| inside.call(y) }
      when DL::Ellipse
        prim if inside.call(prim.cy - prim.ry) && inside.call(prim.cy + prim.ry)
      when DL::Path
        ys = prim.segments.flat_map { |s| path_ys(s) }
        prim if ys.empty? || (inside.call(ys.min) && inside.call(ys.max))
      else
        prim
      end
    end

    # The y of every point a path segment adds to `UPath`'s bounding box:
    # an arc's end point alone, every point of any other segment.
    private def self.path_ys(s : DL::Segment) : Array(Float64)
      return [s.args[6]] if s.op == 'A'
      s.args.each_slice(2).compact_map { |pt| pt[1]? }.to_a
    end
  end

  class Layout
    property page : Int32 = 0
    property page_count : Int32 = 1
    property page_span : {Float64, Float64} = {0.0, 0.0}

    # Whether a top-level tile is drawn on this page: it meets the page's
    # span and its 1 of clip. 1.2026.8 draws every tile on every page and
    # lets the clip trim each primitive (`Pages.prim`), so a tile wholly on
    # another page draws nothing here, and one starting at this page's end
    # leaves what the clip keeps of it: the top pixel of a ref's frame or
    # of a created head's box (probes r1, c2).
    def on_page?(t : Tile) : Bool
      return true if @page_count == 1
      ymin, ymax = @page_span
      t.top <= ymax + Pages::CLIP + 1e-9 && t.top + t.height(@context) >= ymin - 1e-9
    end
  end
end
