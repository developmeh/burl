module PlantUML::Activity
  # A case's tile, room above it for the label on its way in and below for
  # the one on its way out, and wider when a label runs past its right
  # (`FtileDecorateInLabel`, `FtileDecorateOutLabel`).
  class Decorated < Tile
    def initialize(@inner : Tile, @top_w : Float64, @top_h : Float64, @bottom_w : Float64, @bottom_h : Float64)
    end

    def width : Float64
      w = @inner.width
      w += {0.0, @top_w - (w - @inner.left)}.max
      w + {0.0, @bottom_w - (w - @inner.left)}.max
    end

    def height : Float64
      @inner.height + @top_h + @bottom_h
    end

    def left : Float64
      @inner.left
    end

    def in_y : Float64
      @inner.in_y + @top_h
    end

    def out_y : Float64?
      @inner.out_y.try(&.+(@top_h))
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      @inner.draw(c, x, y + @top_h)
    end
  end

  # `switch` (formal-spec 15 S13; `FtileSwitchWithManyLinks`): the
  # condition's hexagon, the cases side by side 20 apart under it, and a
  # 24-wide hexagon below where they meet. When the hexagon is wider than
  # the cases between the first and the last, the first and last stand out
  # under its ends (`BIG_DIAMOND`); otherwise the three stack
  # (`SMALL_DIAMOND`).
  class SwitchTile < Tile
    SEP    = 20.0
    SUPP   = 15.0
    MARGIN = 10.0
    getter width : Float64
    getter height : Float64
    getter left : Float64
    @out : Float64?
    @big : Bool
    @w13 : Float64
    @w9 : Float64

    def initialize(@d1 : Hexagon, @tiles : Array(Tile), @labels : Array(Label), @d2 : Hexagon, @colour : String)
      t0, tl = @tiles.first, @tiles.last
      @w13 = @d1.width - (t0.width - t0.left) - tl.left
      @w9 = @tiles[1...-1].sum(&.width)
      @big = @w13 > @w9
      nude_w = @tiles.sum(&.width) + SEP * (@tiles.size - 1)
      nude_h = @tiles.max_of(&.height) + 100
      if @big
        @height = @d1.height + nude_h + @d2.height + delta1a + 10
        @width = t0.width + SUPP + @w13 + SUPP + tl.width
        @left = t0.left + SUPP + @d1.left
        @out = @height
      else
        # `appendBottom` of the hexagon, the cases (no way out of their
        # own: a four-argument geometry) and the end hexagon, then 30 more.
        l1 = Math.max(@d1.left, nude_w / 2)
        w1 = Math.max(@d1.width + l1 - @d1.left, nude_w + l1 - nude_w / 2)
        @left = Math.max(l1, @d2.left)
        @width = Math.max(w1 + @left - l1, @d2.width + @left - @d2.left)
        @height = @d1.height + nude_h + @d2.height + delta1a + 10
        @out = @d1.height + nude_h + @d2.out_y.not_nil! + delta1a + 10
      end
      @out = nil unless @tiles.any?(&.out_y)
    end

    def out_y : Float64?
      @out
    end

    # The room between the hexagon and the cases (`FtileSwitchWithManyLinks.getYdelta1a`):
    # the tallest case label, at least 10, half the hexagon more in
    # `BIG_DIAMOND`, and 10.
    private def delta1a : Float64
      m = {10.0, @labels.max_of(&.h)}.max
      m += @d1.height / 2 if @big
      m + 10
    end

    private def tile_x(i : Int32, x : Float64) : Float64
      if @big
        return x + @tiles.first.width + @w13 + 2 * SUPP if i == @tiles.size - 1
        supp = (@w13 - @w9) / (@tiles.size - 1)
        x + @tiles[0...i].sum { |t| t.width + supp }
      else
        x + @tiles[0...i].sum { |t| t.width + SEP }
      end
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      h1 = At.new(x + @left - @d1.left, y, @d1)
      h2 = At.new(x + @left - @d2.width / 2, y + @height - @d2.height, @d2)
      ty = y + @d1.height + delta1a
      ats = @tiles.map_with_index { |t, i| At.new(tile_x(i, x), ty, t) }
      @d1.draw(c, h1.x, h1.y)
      ats.each { |a| a.tile.draw(c, a.x, a.y) }
      @d2.draw(c, h2.x, h2.y) if @out
      d1b, d1d = h1.east_pt, h1.west_pt
      d1c = h1.out_pt.not_nil!
      last = @tiles.size - 1
      [0, last].each do |i|
        # `ConnectionHorizontalThenVertical`: out of a side vertex, across
        # and down into the first or the last case.
        p1 = i == 0 ? d1d : d1b
        p2 = ats[i].in_pt
        pts = [p1]
        if i == last && p1[0] > p2[0]
          pts << {p1[0] + Hexagon::HALF, p1[1]} << {p1[0] + Hexagon::HALF, p1[1] + @d1.height} << {p2[0], p1[1] + @d1.height}
        else
          pts << {p2[0], p1[1]}
        end
        s = Snake.new(pts << p2, Dir::Down, @colour)
        s.label = @labels[i]
        c.add(s)
      end
      (1...last).each do |i|
        # `ConnectionVerticalTop`: straight down into a case clear of the
        # hexagon, or out of its bottom with a jog a third of the way down.
        p2 = ats[i].in_pt
        s = if p2[0] < d1d[0] - MARGIN || p2[0] > d1b[0] + MARGIN
              Snake.new([{p2[0], d1d[1]}, p2], Dir::Down, @colour)
            else
              ym = (d1c[1] * 2 + p2[1]) / 3
              Snake.new([d1c, {d1c[0], ym}, {p2[0], ym}, p2], Dir::Down, @colour)
            end
        s.label, s.centre = @labels[i], true
        c.add(s)
      end
      return unless @out
      outs = (0..last).select { |i| ats[i].out_pt }
      first = (0...last).find { |i| ats[i].out_pt } || @tiles.size
      lst = outs.last? || -1
      return if lst == -1
      vth(c, ats[first].out_pt.not_nil!, h2) if first < @tiles.size
      vth(c, ats[lst].out_pt.not_nil!, h2) if lst > 0
      ((first + 1)...lst).each do |i|
        next unless o = ats[i].out_pt
        a = h2.in_pt
        if o[0] < d1d[0] - MARGIN || o[0] > d1b[0] + MARGIN
          c.add(Snake.new([o, {o[0], h2.west_pt[1]}], Dir::Down, @colour))
        else
          ym = (o[1] + a[1]) / 2
          c.add(Snake.new([o, {o[0], ym}, {a[0], ym}, a], Dir::Down, @colour))
        end
      end
    end

    # `ConnectionVerticalThenHorizontal`: down from a case, then into the
    # end hexagon's left or right vertex, or its top.
    private def vth(c : Canvas, o : Point, h2 : At) : Nil
      a, b, d = h2.in_pt, h2.east_pt, h2.west_pt
      p2, dir = if o[0] < d[0]
                  {d, Dir::Right}
                elsif o[0] > b[0]
                  {b, Dir::Left}
                else
                  {a, Dir::Down}
                end
      pts = [o]
      if dir.left? && p2[0] > o[0] - 10
        pts << {o[0], p2[1] - 8} << {o[0] + 12, p2[1] - 8} << {o[0] + 12, p2[1]}
      else
        pts << {o[0], p2[1]}
      end
      c.add(Snake.new(pts << p2, dir, @colour))
    end
  end

  module SwitchTiles
    # `FtileFactoryDelegatorSwitch.createWithLinks`: each case's tile with
    # room for its label; the two hexagons in the switch's colour.
    def self.of(s : Switch, m : Render::TextMeasure) : Tile
      at = s.line_number
      raise Render::Refused.new("a switch of one case in an activity diagram", at) if s.cases.size < 2
      fill = s.fill || Shapes::FILL
      none = Label.new(nil, m, at)
      labels = s.cases.map { |(l, _)| Label.new(l, m, at) }
      tiles = s.cases.map_with_index do |(_, body), i|
        Decorated.new(Draw.tile(body, m) || EmptyTile.new, labels[i].w, labels[i].h, 0.0, 0.0).as(Tile)
      end
      d1 = Hexagon.new(Label.new(s.cond, m, at), fill, none, none, none)
      d2 = Hexagon.new(none, fill, none, none, none)
      SwitchTile.new(d1, tiles, labels, d2, Shapes::INK)
    end
  end
end
