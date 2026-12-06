module PlantUML::Activity
  alias Point = {Float64, Float64}

  # What a tile draws, in page coordinates before compression (S4). Each
  # shape knows the interval it covers on an axis, for the compression's
  # slots, and its extent as `LimitFinder` counts it, for the page (S5).
  module Shapes
    INK    = "#181818"
    FILL   = "#F1F1F1"
    CIRCLE = "#222"

    # `skip`: an axis whose compression does not count the rect
    # (`ignoreForCompressionOnX`, a fork's bar, S15); it is still moved
    # and narrowed with the rest.
    record Rect, x : Float64, y : Float64, w : Float64, h : Float64, fill : String, stroke : String, sw : Float64, r : Float64, skip : Axis? = nil, skip_both : Bool = false do
      def cover(ax : Axis) : {Float64, Float64}?
        return nil if skip == ax || skip_both
        ax.x? ? {x, x + w} : {y, y + h}
      end

      # What it covers for the compression: all of it, or on its `skip`
      # axis 2 at each end (`URectangle.drawWhenCompressed`).
      def covers(ax : Axis) : Array({Float64, Float64})
        return [cover(ax).not_nil!] unless skip == ax || skip_both
        a, b = ax.x? ? {x, x + w} : {y, y + h}
        [{a, a + 2}, {b - 2, b}]
      end

      def squeeze(ax : Axis, t : Squeeze) : Rect
        if ax.x?
          x2 = t.at(x + w)
          copy_with(x: t.at(x), w: x2 - t.at(x))
        else
          y2 = t.at(y + h)
          copy_with(y: t.at(y), h: y2 - t.at(y))
        end
      end

      def extent : {Float64, Float64, Float64, Float64}
        {x - 1, y - 1, x + w - 1, y + h - 1}
      end

      def moved(dx : Float64, dy : Float64) : Rect
        copy_with(x: x + dx, y: y + dy)
      end
    end

    record Ellipse, cx : Float64, cy : Float64, rx : Float64, ry : Float64, fill : String, stroke : String, sw : Float64 do
      def cover(ax : Axis) : {Float64, Float64}?
        ax.x? ? {cx - rx, cx + rx} : {cy - ry, cy + ry}
      end

      # Moved as a whole, from its drawing corner (`UGraphicCompressOnXorY`).
      def squeeze(ax : Axis, t : Squeeze) : Ellipse
        ax.x? ? moved(t.at(cx - rx) - (cx - rx), 0.0) : moved(0.0, t.at(cy - ry) - (cy - ry))
      end

      def extent : {Float64, Float64, Float64, Float64}
        {cx - rx, cy - ry, cx + rx - 1, cy + ry - 1}
      end

      def moved(dx : Float64, dy : Float64) : Ellipse
        copy_with(cx: cx + dx, cy: cy + dy)
      end
    end

    # A polygon, drawn from `origin`, the point its own coordinates are
    # relative to in the jar. `skip` is the axis on which the compression
    # does not count it (a horizontal worm's head, `Worm.java:160, 168`).
    record Poly, points : Array(Point), origin : Point, fill : String, stroke : String, sw : Float64, skip : Axis? = nil do
      def cover(ax : Axis) : {Float64, Float64}?
        return nil if skip == ax
        vs = points.map { |p| ax.x? ? p[0] : p[1] }
        {vs.min, vs.max}
      end

      def squeeze(ax : Axis, t : Squeeze) : Poly
        ax.x? ? moved(t.at(origin[0]) - origin[0], 0.0) : moved(0.0, t.at(origin[1]) - origin[1])
      end

      # `HACK_X_FOR_POLYGON`: 10 more on each side in x (S5).
      def extent : {Float64, Float64, Float64, Float64}
        xs = points.map(&.[0])
        ys = points.map(&.[1])
        {xs.min - 10, ys.min, xs.max + 10, ys.max}
      end

      def moved(dx : Float64, dy : Float64) : Poly
        copy_with(points: points.map { |(x, y)| {x + dx, y + dy} }, origin: {origin[0] + dx, origin[1] + dy})
      end
    end

    record Line, x1 : Float64, y1 : Float64, x2 : Float64, y2 : Float64, stroke : String, sw : Float64 do
      # A line is never counted by the compression (S4).
      def cover(ax : Axis) : {Float64, Float64}?
        nil
      end

      # A line is written from its upper end: the compression draws one
      # whose start is lower the other way round (`UGraphicCompressOnXorY.drawLine`),
      # so an upward segment's `<line>` runs down (web-beta-20).
      def squeeze(ax : Axis, t : Squeeze) : Line
        l = ax.x? ? copy_with(x1: t.at(x1), x2: t.at(x2)) : copy_with(y1: t.at(y1), y2: t.at(y2))
        l.y1 > l.y2 ? Line.new(l.x2, l.y2, l.x1, l.y1, l.stroke, l.sw) : l
      end

      def extent : {Float64, Float64, Float64, Float64}
        {Math.min(x1, x2), Math.min(y1, y2), Math.max(x1, x2), Math.max(y1, y2)}
      end

      def moved(dx : Float64, dy : Float64) : Line
        copy_with(x1: x1 + dx, y1: y1 + dy, x2: x2 + dx, y2: y2 + dy)
      end
    end

    # One run of text, drawn from its baseline; `h` is its line's height,
    # as `LimitFinder` and `TextLimitFinder` count it (S5). `lead` and
    # `full` give the run as measured, blanks and all: the jar counts and
    # moves the text it was given, and trims its blanks only on writing
    # it (`case ( condition A )`, web-beta-12).
    # A `ghost` run (`SpecialText`, S18) is counted by neither the
    # compression nor the page, and moves with its `anchor`, the origin of
    # the text block it is part of, not by its own x and y.
    record Text, run : Render::TextRun, h : Float64, fill : String, lead : Float64 = 0.0, full : Float64? = nil, ghost : Bool = false,
      anchor : Point? = nil do
      def cover(ax : Axis) : {Float64, Float64}?
        return nil if ghost
        ax.x? ? {start, start + (full || run.width)} : {run.y - h + 1.5, run.y + 1.5}
      end

      private def start : Float64
        run.x - lead
      end

      def squeeze(ax : Axis, t : Squeeze) : Text
        ox, oy = anchor || {start, run.y}
        ax.x? ? moved(t.at(ox) - ox, 0.0) : moved(0.0, t.at(oy) - oy)
      end

      def extent : {Float64, Float64, Float64, Float64}
        {start, run.y - h + 1.5, start + (full || run.width), run.y + 1.5}
      end

      def moved(dx : Float64, dy : Float64) : Text
        copy_with(run: run.copy_with(x: run.x + dx, y: run.y + dy), anchor: anchor.try { |(ax, ay)| {ax + dx, ay + dy} })
      end
    end
    # Room a connection reserves and nothing draws (`UEmpty`): counted by
    # the compression and the page, written nowhere.
    # An open path of straight runs (`UPath`; S16's `continuous` box): each
    # run a move then lines. The compression moves it by its origin, as
    # it moves a polygon, and counts it from its least to its greatest
    # point; so does the page, with no polygon hack.
    record Path, runs : Array(Array(Point)), origin : Point, fill : String, stroke : String, sw : Float64, skip : Axis? = nil do
      def cover(ax : Axis) : {Float64, Float64}?
        return nil if skip == ax
        vs = runs.flatten.map { |p| ax.x? ? p[0] : p[1] }
        {vs.min, vs.max}
      end

      def squeeze(ax : Axis, t : Squeeze) : Path
        ax.x? ? moved(t.at(origin[0]) - origin[0], 0.0) : moved(0.0, t.at(origin[1]) - origin[1])
      end

      def extent : {Float64, Float64, Float64, Float64}
        ps = runs.flatten
        {ps.min_of(&.[0]), ps.min_of(&.[1]), ps.max_of(&.[0]), ps.max_of(&.[1])}
      end

      def moved(dx : Float64, dy : Float64) : Path
        copy_with(runs: runs.map { |r| r.map { |(x, y)| {x + dx, y + dy} } }, origin: {origin[0] + dx, origin[1] + dy})
      end
    end

    # A path as the jar writes it (`UPath`; S19's note outline and fold):
    # moves, lines and its zero-radius arcs, absolute. Moved by its origin,
    # counted from its least to its greatest point, as a path is.
    record Curve, segs : Array(Render::DL::Segment), origin : Point, fill : String, stroke : String, sw : Float64 do
      private def points : Array(Point)
        segs.compact_map do |s|
          case s.op
          when 'M', 'L' then {s.args[0], s.args[1]}
          when 'A'      then {s.args[5], s.args[6]}
          end
        end
      end

      def cover(ax : Axis) : {Float64, Float64}?
        vs = points.map { |p| ax.x? ? p[0] : p[1] }
        {vs.min, vs.max}
      end

      def squeeze(ax : Axis, t : Squeeze) : Curve
        ax.x? ? moved(t.at(origin[0]) - origin[0], 0.0) : moved(0.0, t.at(origin[1]) - origin[1])
      end

      def extent : {Float64, Float64, Float64, Float64}
        ps = points
        {ps.min_of(&.[0]), ps.min_of(&.[1]), ps.max_of(&.[0]), ps.max_of(&.[1])}
      end

      def moved(dx : Float64, dy : Float64) : Curve
        shifted = segs.map do |s|
          args = s.args.dup
          case s.op
          when 'M', 'L'
            args[0] += dx
            args[1] += dy
          when 'A'
            args[5] += dx
            args[6] += dy
          end
          Render::DL::Segment.new(s.op, args)
        end
        copy_with(segs: shifted, origin: {origin[0] + dx, origin[1] + dy})
      end
    end

    record Empty, x : Float64, y : Float64, w : Float64, h : Float64 do
      def cover(ax : Axis) : {Float64, Float64}?
        ax.x? ? {x, x + w} : {y, y + h}
      end

      def squeeze(ax : Axis, t : Squeeze) : Empty
        ax.x? ? copy_with(x: t.at(x)) : copy_with(y: t.at(y))
      end

      def extent : {Float64, Float64, Float64, Float64}
        {x, y, x + w, y + h}
      end

      def moved(dx : Float64, dy : Float64) : Empty
        copy_with(x: x + dx, y: y + dy)
      end
    end
  end

  enum Axis
    X
    Y
  end

  alias Shape = Shapes::Rect | Shapes::Ellipse | Shapes::Poly | Shapes::Path | Shapes::Curve | Shapes::Line | Shapes::Text | Shapes::Empty

  # The compression of one axis (S4; `klimt/compress`): the covered
  # intervals, merged where they touch or overlap (`SlotSet.addSlot`), the
  # gaps between them, each shrunk by 5 at both ends and dropped at 10 or
  # less (`reverse().smaller(5.0)`), and every coordinate moved back by the
  # gap removed before it (`CompressionTransform`).
  class Squeeze
    getter gaps : Array({Float64, Float64})

    def initialize(covered : Array({Float64, Float64}))
      merged = [] of {Float64, Float64}
      covered.each do |c|
        # Only the slots that touch the new one as written merge with it,
        # not those the merge then reaches (`SlotSet.addSlot`).
        hit, merged = merged.partition { |m| touches?(m, c) }
        s, e = hit.reduce(c) { |acc, m| {Math.min(acc[0], m[0]), Math.max(acc[1], m[1])} }
        merged << {s, e}
      end
      merged.sort_by!(&.[0])
      @gaps = merged.each_cons_pair.compact_map do |(a, b)|
        g = {a[1], b[0]}
        g[1] - g[0] <= 10 ? nil : {g[0] + 5, g[1] - 5}
      end.to_a
    end

    private def touches?(a : {Float64, Float64}, b : {Float64, Float64}) : Bool
      inside = ->(v : Float64, s : {Float64, Float64}) { v >= s[0] && v <= s[1] }
      inside.call(b[0], a) || inside.call(b[1], a) || inside.call(a[0], b) || inside.call(a[1], b)
    end

    def at(v : Float64) : Float64
      d = 0.0
      @gaps.each do |(s, e)|
        next if s > v
        d += v > e ? e - s : v - s
      end
      v - d
    end

    def self.apply(shapes : Array(Shape), ax : Axis) : Array(Shape)
      t = new(shapes.flat_map { |sh| sh.is_a?(Shapes::Rect) ? sh.covers(ax) : [sh.cover(ax)].compact })
      shapes.map { |sh| sh.squeeze(ax, t).as(Shape) }
    end
  end
end
