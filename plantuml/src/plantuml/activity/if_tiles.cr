module PlantUML::Activity
  # A tile shifted right by `m1` with `m2` more beside it (`FtileMarged`).
  class Marged < Tile
    def initialize(@inner : Tile, @m1 : Float64, @m2 : Float64)
    end

    def width : Float64
      @inner.width + @m1 + @m2
    end

    def height : Float64
      @inner.height
    end

    def left : Float64
      @inner.left + @m1
    end

    def in_y : Float64
      @inner.in_y
    end

    def out_y : Float64?
      @inner.out_y
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      @inner.draw(c, x + @m1, y)
    end
  end

  # A tile shifted down by `top` with `bottom` more below it
  # (`FtileMargedVertically`).
  class MargedV < Tile
    def initialize(@inner : Tile, @top : Float64, @bottom : Float64)
    end

    def width : Float64
      @inner.width
    end

    def height : Float64
      @inner.height + @top + @bottom
    end

    def left : Float64
      @inner.left
    end

    def in_y : Float64
      @inner.in_y + @top
    end

    def out_y : Float64?
      @inner.out_y.try(&.+(@top))
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      @inner.draw(c, x, y + @top)
    end
  end

  # A tile at least `min` wide, centred in it (`FtileMinWidthCentered`).
  class MinWidth < Tile
    def initialize(@inner : Tile, @min : Float64 = 30.0)
    end

    private def pad : Float64
      @inner.width < @min ? (@min - @inner.width) / 2 : 0.0
    end

    def width : Float64
      Math.max(@inner.width, @min)
    end

    def height : Float64
      @inner.height
    end

    def left : Float64
      @inner.left + pad
    end

    def in_y : Float64
      @inner.in_y
    end

    def out_y : Float64?
      @inner.out_y
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      @inner.draw(c, x + pad, y)
    end
  end

  # Nothing, `w` by `h`, with a way through it (`FtileEmpty`): an empty
  # branch, 0 by 0, or the 0 by 6 that stands for a merge no branch
  # reaches.
  class EmptyTile < Tile
    getter width : Float64
    getter height : Float64

    def initialize(@width = 0.0, @height = 0.0)
    end

    def left : Float64
      @width / 2
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
    end
  end

  # A branch label or a condition's text: creole at 11, one or more lines,
  # drawn from its top left (`Display.create0`, the diamond's font; skin
  # 377-383).
  class Label
    SIZE = 11.0
    getter w : Float64 = 0.0
    getter h : Float64 = 0.0
    @lines = [] of Array(Render::Creole::Piece)

    def initialize(text : String?, @m : Render::TextMeasure, at : Int32, @size : Float64 = SIZE)
      return if text.nil? || text.empty?
      @lines = text.split("\\n").map { |l| Render::Creole.pieces(Activity.creole(l), @size, "label in an activity diagram", at, underline: true, colours: true) }
      @w = @lines.max_of { |ps| ps.sum { |p| Render::Creole.width(@m, p) } }
      @h = @lines.sum { |ps| line_h(ps) }
    end

    private def line_h(ps : Array(Render::Creole::Piece)) : Float64
      ps.empty? ? @m.line_height(@size) : Render::Creole.ascent(@m, ps) + Render::Creole.descent(@m, ps)
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      c.shapes.concat(texts(x, y))
    end

    # Its runs as shapes, from its top left.
    def texts(x : Float64, y : Float64) : Array(Shape)
      acc = [] of Shape
      top = y
      @lines.each do |ps|
        unless ps.empty?
          base = top + Render::Creole.ascent(@m, ps)
          at = x
          Render::Creole.runs(ps, x, base, Render::Creole.descent(@m, ps), @m).zip(ps).each do |(r, p)|
            w = Render::Creole.width(@m, p)
            acc << Shapes::Text.new(r, @m.line_height(r.size), "#000", r.x - at, w)
            at += w
          end
        end
        top += line_h(ps)
      end
      acc
    end
  end

  # The condition's hexagon with its text inside (S7;
  # `FtileDiamondInside`, `Hexagon`): the text's size, at least 24 by 24,
  # and 24 wider; a branch label at its west, east or south.
  class Hexagon < Tile
    HALF = 12.0
    getter width : Float64
    # The hexagon's own height; a north label adds to the tile's, not to
    # where its way out is (`FtileGeometry.incHeight`).
    getter hex_h : Float64

    def initialize(@test : Label, @fill : String, @west : Label, @east : Label, @south : Label, @north : Label? = nil)
      if @test.w == 0 || @test.h == 0
        @width, @hex_h = 2 * HALF, 2 * HALF
      else
        @width = Math.max(@test.w, 2 * HALF) + 2 * HALF
        @hex_h = Math.max(@test.h, 2 * HALF)
      end
    end

    def height : Float64
      @hex_h + (@north.try(&.h) || 0.0)
    end

    def out_y : Float64?
      @hex_h
    end

    def left : Float64
      @width / 2
    end

    def east_w : Float64
      @east.w
    end

    def south_h : Float64
      @south.h
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      w, h = @width, @hex_h
      pts = [{HALF, 0.0}, {w - HALF, 0.0}, {w, h / 2}, {w - HALF, h}, {HALF, h}, {0.0, h / 2}, {HALF, 0.0}]
      c.shapes << Shapes::Poly.new(pts.map { |(px, py)| {x + px, y + py} }, {x, y}, @fill, Shapes::INK, 0.5)
      @north.try(&.draw(c, x + 4 + w / 2, y + h))
      @south.draw(c, x + 4 + w / 2, y + h)
      @test.draw(c, x + (w - @test.w) / 2, y + (h - @test.h) / 2)
      @west.draw(c, x - @west.w, y - @west.h + h / 2)
      @east.draw(c, x + w, y - @east.h + h / 2)
    end
  end

  # A tile where it is drawn, and its points (`FtileGeometry`): in, out,
  # and `pointD` and `pointB`, the middle of its left and right sides.
  record At, x : Float64, y : Float64, tile : Tile do
    def in_pt : Point
      {x + tile.left, y + tile.in_y}
    end

    def out_pt : Point?
      tile.out_y.try { |o| {x + tile.left, y + o} }
    end

    def west_pt : Point
      {x, y + (tile.in_y + (tile.out_y || tile.height)) / 2}
    end

    def east_pt : Point
      {x + tile.width, y + (tile.in_y + (tile.out_y || tile.height)) / 2}
    end
  end

  # Two branches side by side under the hexagon, joined below at the merge
  # diamond (S7; `FtileIfWithLinks`, `ConditionalBuilder.createWithLinks`).
  class IfLinks < Tile
    getter width : Float64
    getter height : Float64
    getter left : Float64
    @out : Float64?

    def initialize(@d1 : Hexagon, @t1 : Tile, @t2 : Tile, @d2 : Tile, @empty1 : Bool, @empty2 : Bool, @colour : String, @hline : Bool = false)
      inner = Math.max((@t1.width - @t1.left) + @t2.left, @d1.width + 20)
      nude_w = @t1.left + inner + (@t2.width - @t2.left)
      nude_h = Math.max(@t1.height, @t2.height)
      nude_left = @t1.left + inner / 2
      l1 = Math.max(@d1.left, nude_left)
      w1 = Math.max(@d1.width + l1 - @d1.left, nude_w + l1 - nude_left)
      h1 = @d1.height + nude_h
      @left = Math.max(l1, @d2.left)
      @width = Math.max(w1 + @left - l1, @d2.width + @left - @d2.left)
      two = !!(@t1.out_y && @t2.out_y)
      labels = (d = @d2).is_a?(Diamond) ? d.label_h : 0.0
      delta = 10.0 + (two ? 6.0 : 0.0) + labels
      @height = h1 + @d2.height + delta
      # No way out when neither branch has one (`FtileIfNude.calculateDimensionFtile`).
      @out = (@t1.out_y || @t2.out_y) ? @d2.out_y.try { |o| o + h1 + delta } : nil
    end

    def out_y : Float64?
      @out
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      a1 = At.new(x, y + @d1.height + 10, @t1)
      a2 = At.new(x + @width - @t2.width, y + @d1.height + 10, @t2)
      h1 = At.new(x + @left - @d1.left, y, @d1)
      h2 = At.new(x + @left - @d2.width / 2, y + @height - @d2.height, @d2)
      @d1.draw(c, h1.x, h1.y)
      @t1.draw(c, a1.x, a1.y)
      @t2.draw(c, a2.x, a2.y)
      @d2.draw(c, h2.x, h2.y)
      d, b = h1.west_pt, h1.east_pt
      i1, i2 = a1.in_pt, a2.in_pt
      c.add(Snake.new([d, {i1[0], d[1]}, i1], @empty1 ? nil : Dir::Down, @colour))
      c.add(Snake.new([b, {i2[0], b[1]}, i2], @empty2 ? nil : Dir::Down, @colour))
      o1, o2 = a1.out_pt, a2.out_pt
      if o1 && o2 && @hline
        # ConditionEndStyle `hline` (S17; `ConnectionVerticalOut`,
        # `ConnectionHline`): each branch straight down to the bottom, head
        # and all, and a line with no head and no merging across them, from
        # the middle at the least.
        y2 = y + @height
        c.add(Snake.new([o1, {o1[0], y2}], Dir::Down, @colour))
        c.add(Snake.new([o2, {o2[0], y2}], Dir::Down, @colour))
        mid = x + @width / 2
        c.add(Snake.new([{Math.min(mid, Math.min(o1[0], o2[0])), y2}, {Math.max(mid, Math.max(o1[0], o2[0])), y2}], nil, @colour, merge: Merge::None))
      elsif o1 && o2
        e1, e2 = h2.west_pt, h2.east_pt
        c.add(Snake.new([o1, {o1[0], e1[1]}, e1], e1[0] > o1[0] ? Dir::Right : Dir::Left, @colour, @empty1 ? Dir::Down : nil))
        c.add(Snake.new([o2, {o2[0], e2[1]}, e2], e2[0] > o2[0] ? Dir::Right : Dir::Left, @colour, @empty2 ? Dir::Down : nil))
      elsif o = (o1 || o2)
        # `ConnectionVerticalThenHorizontalDirect`: down to the tile's
        # bottom, across to its line, no head.
        empty = o1 ? @empty1 : @empty2
        x2, y2 = x + @left, y + @height
        c.add(Snake.new([o, {o[0], y2}, {x2, y2}], nil, @colour, empty ? Dir::Down : nil))
      end
    end
  end

  # One branch below the hexagon, the other round its east side, into the
  # merge diamond's east vertex; or, when that other branch is a lone
  # `stop`, the stop beside the hexagon (S7; `FtileIfDown`).
  class IfDown < Tile
    getter width : Float64
    getter height : Float64
    getter left : Float64

    def initialize(@d1 : Hexagon, @then : Tile, @d2 : Tile, @stop : Tile?, @colour : String, @hline : Bool = false)
      l1 = Math.max(@d1.left, @then.left)
      w1 = Math.max(@d1.width + l1 - @d1.left, @then.width + l1 - @then.left)
      @left = Math.max(l1, @d2.left)
      geo_w = Math.max(w1 + @left - l1, @d2.width + @left - @d2.left)
      geo_h = @d1.height + @then.height + @d2.height
      @height = geo_h + 3 * Hexagon::HALF + Math.max(Hexagon::HALF, @d1.south_h)
      @width = geo_w + Hexagon::HALF
      if s = @stop
        @width += s.width + additional
      end
    end

    private def additional : Float64
      s = @stop.not_nil!
      Math.max(s.width, @d1.east_w + s.width / 2)
    end

    def out_y : Float64?
      @stop && @then.out_y.nil? ? nil : @height
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      ty = y + @d1.height + (@height - @d1.height - @d2.height - @then.height) / 2
      at = At.new(x + @left - @then.left, ty, @then)
      h1 = At.new(x + @left - @d1.left, y, @d1)
      h2 = At.new(x + @left - @d2.left, y + @height - @d2.height, @d2)
      @then.draw(c, at.x, at.y)
      @d1.draw(c, h1.x, h1.y)
      st = nil
      if s = @stop
        st = At.new(h1.x + @d1.width + additional, y + @d1.in_y + (@d1.height - @d1.in_y - s.height) / 2, s)
        s.draw(c, st.x, st.y)
      else
        @d2.draw(c, h2.x, h2.y)
      end
      c.add(Snake.new([h1.out_pt.not_nil!, at.in_pt], Dir::Down, @colour))
      if st
        p = h1.east_pt
        c.add(Snake.new([p, {st.x, st.y + st.tile.height / 2}], Dir::Right, @colour))
      elsif @hline && @then.out_y
        # ConditionEndStyle `hline` (S17; `ConnectionElseHline`,
        # `ConnectionHline`): the else runs down to the end's middle, head
        # down, and a line with no head and no merging goes across to the
        # end and down through it.
        p1 = h1.east_pt
        p2 = h2.east_pt
        xmax = Math.max(p1[0] + Hexagon::HALF, at.x + @then.width)
        c.empties << Shapes::Empty.new(xmax, p2[1] - Hexagon::HALF, 5.0, Hexagon::HALF)
        c.add(Snake.new([p1, {xmax, p1[1]}, {xmax, p2[1]}], Dir::Down, @colour))
        c.add(Snake.new([{xmax, p2[1]}, p2, {p2[0], h2.y + (@d2.out_y || @d2.height)}], nil, @colour, merge: Merge::None))
      else
        p1 = h1.east_pt
        p2 = @then.out_y ? h2.east_pt : {x + @left, y + @height}
        xmax = Math.max(p1[0] + Hexagon::HALF, at.x + @then.width)
        c.empties << Shapes::Empty.new(p2[0], p2[1] - Hexagon::HALF, 5.0, Hexagon::HALF)
        c.add(Snake.new([p1, {xmax, p1[1]}, {xmax, p2[1]}, p2], Dir::Left, @colour, Dir::Down))
      end
      if o = at.out_pt
        # With `hline` it ends at the end's middle, where the line runs
        # (`ConnectionOut.getP2hline`).
        to = @hline ? h2.east_pt : h2.in_pt
        c.add(Snake.new([o, to], Dir::Down, @colour))
      end
    end
  end

  # An elseif chain's hexagon (S8; `FtileDiamondInside2`): drawn as the
  # condition's hexagon, its branch label below and right of its middle,
  # and as tall as both, and wider when that label runs past its middle.
  class Hexagon2 < Tile
    def initialize(@hex : Hexagon, @north : Label)
    end

    def width : Float64
      @north.w > @hex.left ? @hex.left + @north.w : @hex.width
    end

    def height : Float64
      @hex.height + @north.h
    end

    def left : Float64
      @hex.left
    end

    def out_y : Float64?
      @hex.height
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      @hex.draw(c, x, y)
    end
  end

  # One tile on another, with nothing between them (`FtileAssemblySimple`).
  class Pile < Tile
    getter left : Float64
    getter width : Float64

    def initialize(@top : Tile, @bottom : Tile)
      @left = Math.max(@top.left, @bottom.left)
      @width = Math.max(@left - @top.left + @top.width, @left - @bottom.left + @bottom.width)
    end

    def height : Float64
      @top.height + @bottom.height
    end

    def in_y : Float64
      @top.in_y
    end

    def out_y : Float64?
      @bottom.out_y.try(&.+(@top.height))
    end

    def top_at(x : Float64, y : Float64) : At
      At.new(x + @left - @top.left, y, @top)
    end

    def bottom_at(x : Float64, y : Float64) : At
      At.new(x + @left - @bottom.left, y + @top.height, @bottom)
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      @top.draw(c, top_at(x, y).x, y)
      b = bottom_at(x, y)
      @bottom.draw(c, b.x, b.y)
    end
  end

  # An `if` with an `elseif` (S8; `FtileIfLongHorizontal`): each branch's
  # hexagon over its tile, side by side 20 apart and 25 down, the else's
  # tile last, centred in the height; no merge diamond, but a line across
  # the bottom from the middle to the furthest way out.
  class IfChain < Tile
    SEP = 20.0
    getter width : Float64
    getter height : Float64
    @couples : Array(Tile)
    @piles : Array(Pile)
    @has_out : Bool

    # `diams` are the hexagons, each already moved down to line up with the
    # tallest (`alignDiamonds`); `inlabels` the widths of their west labels.
    def initialize(@diams : Array(Tile), @tiles : Array(Tile), @tile2 : Tile, @inlabels : Array(Float64), @max_out : Float64, @colour : String)
      @piles = @diams.zip(@tiles).map { |(d, t)| Pile.new(d, t) }
      @couples = @piles.map_with_index { |p, i| Marged.new(p, @inlabels[i], 0.0).as(Tile) }
      diam_h = @diams.max_of(&.height)
      @width = @couples.sum(&.width) + @tile2.width + SEP * @couples.size
      @height = Math.max(@couples.max_of(&.height), @tile2.height + diam_h / 2) + Math.max(100.0, @max_out)
      @has_out = (@tiles + [@tile2]).any?(&.out_y)
    end

    def left : Float64
      @width / 2
    end

    def out_y : Float64?
      @has_out ? @height : nil
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      cx = x
      couple_at = [] of Float64
      @couples.each do |cp|
        couple_at << cx
        cp.draw(c, cx, y + 25)
        cx += cp.width + SEP
      end
      t2 = At.new(x + @width - @tile2.width, y + (@height - @tile2.height) / 2, @tile2)
      @tile2.draw(c, t2.x, t2.y)
      diam = @piles.map_with_index { |p, i| p.top_at(couple_at[i] + @inlabels[i], y + 25) }
      tile = @piles.map_with_index { |p, i| p.bottom_at(couple_at[i] + @inlabels[i], y + 25) }
      bottom = y + @height
      nb_out = 0
      @piles.each_index do |i|
        c.add(Snake.new([diam[i].out_pt.not_nil!, tile[i].in_pt], Dir::Down, @colour))
        if o = tile[i].out_pt
          nb_out += 1
          c.add(Snake.new([o, {o[0], bottom}], Dir::Down, @colour))
        end
      end
      (0...@piles.size - 1).each do |i|
        a, b = diam[i], diam[i + 1]
        mid_a = a.y + (a.tile.in_y + a.tile.out_y.not_nil!) / 2
        mid_b = b.y + (b.tile.in_y + b.tile.out_y.not_nil!) / 2
        c.add(Snake.new([{a.x + a.tile.left * 2, mid_a}, {b.x, mid_b}], Dir::Right, @colour))
      end
      p1 = {x + @width / 2, y}
      d0 = diam[0].in_pt
      c.add(Snake.new([p1, {d0[0], p1[1]}, d0], Dir::Down, @colour))
      last = diam.last
      lp = {last.x + last.tile.left * 2, last.y + (last.tile.in_y + last.tile.out_y.not_nil!) / 2}
      ti = t2.in_pt
      c.add(Snake.new([lp, {ti[0], lp[1]}, ti], Dir::Down, @colour))
      if o = t2.out_pt
        pts = [o, {o[0], bottom}]
        pts << {x + @width / 2, bottom} if nb_out == 0
        c.add(Snake.new(pts, Dir::Down, @colour))
      end
      if nb_out > 0
        # `ConnectionHline`, `getMinmaxSimple`: from the middle to the
        # furthest way out of a couple or the else's tile; never merged.
        xs = [x + @width / 2]
        @couples.each_with_index { |cp, i| xs << couple_at[i] + cp.left if cp.out_y }
        xs << t2.x + @tile2.left if @tile2.out_y
        c.add(Snake.new([{xs.min, bottom}, {xs.max, bottom}], nil, @colour, merge: Merge::None))
      end
    end
  end

  # `if` tiles (formal-spec 15 S7): which form 1.2026.10 builds
  # (`ConditionalBuilder.create`), and each built.
  module IfTiles
    def self.of(i : If, m : Render::TextMeasure) : Tile
      return chain(i, m) if i.branches.size > 1
      b1 = i.branches.first
      back = i.fill || Shapes::FILL
      body1, body2 = b1.body, i.else_body
      label1, label2 = b1.label, i.else_label
      e = ->(b : Array(Node)) { b.empty? || single_stop?(b) }
      if e.call(body2) && !e.call(body1)
        down(i, b1, body1, label1, body2, label2, back, m)
      elsif body1.empty? && single_stop?(body2)
        down(i, b1, body1, label1, body2, label2, back, m)
      elsif e.call(body1) && !e.call(body2)
        down(i, b1, body2, label2, body1, label1, back, m)
      elsif body2.empty? && single_stop?(body1)
        down(i, b1, body2, label2, body1, label1, back, m)
      else
        links(i, b1, back, m)
      end
    end

    # `FtileIfLongHorizontal.create`: each branch's hexagon carries its
    # label below it, the label written before its `elseif` west of it, and
    # the last one the else's label east of it; each is moved down to line
    # up with the tallest, and 20 more below (`alignDiamonds`).
    private def self.chain(i : If, m : Render::TextMeasure) : Tile
      at = i.line_number
      back = i.fill || Shapes::FILL
      none = Label.new(nil, m, at)
      tiles = i.branches.map { |b| MinWidth.new(branch(b.body, m)).as(Tile) }
      tile2 = MinWidth.new(branch(i.else_body, m))
      last = i.branches.size - 1
      hexes = i.branches.map_with_index do |b, k|
        north = Label.new(b.label, m, at)
        east = k == last ? Label.new(i.else_label, m, at) : none
        Hexagon2.new(Hexagon.new(Label.new(b.cond, m, at), b.fill || back, Label.new(b.before, m, at), east, north), north)
      end
      max_out = hexes.max_of(&.out_y.not_nil!)
      diams = hexes.map { |h| MargedV.new(h, (max_out - h.out_y.not_nil!) / 2, 20.0).as(Tile) }
      inlabels = i.branches.map { |b| Label.new(b.before, m, at).w }
      IfChain.new(diams, tiles, tile2, inlabels, max_out, Shapes::INK)
    end

    # The if's end (`ConditionalBuilder.getShape2`): with ConditionEndStyle
    # `hline` an empty tile 12 high (S17), else the 24 by 24 diamond when
    # both branches go on, or an empty tile 6 high.
    private def self.end_tile(i : If, two, back : String, none : Label) : Tile
      return EmptyTile.new(0.0, 12.0) if i.hline?
      two ? Diamond.new(back, none, none, none) : EmptyTile.new(0.0, 6.0)
    end

    # A lone `stop` or `end`, or a lone action `detach` or `kill` ended
    # (S22; `InstructionList.isOnlySingleStopOrSpot`).
    def self.single_stop?(b : Array(Node)) : Bool
      return false unless b.size == 1
      n = b.first
      n.is_a?(Stop) || n.is_a?(End) || (n.is_a?(Action) && n.killed?)
    end

    def self.branch(b : Array(Node), m : Render::TextMeasure) : Tile
      Draw.tile(b, m) || EmptyTile.new
    end

    # `ConditionalBuilder.createWithLinks`: the tile, then room for the
    # west and east labels beside the hexagon, and above it for one taller.
    private def self.links(i : If, b1 : Branch, back : String, m : Render::TextMeasure) : Tile
      at = i.line_number
      none = Label.new(nil, m, at)
      t1 = MinWidth.new(branch(b1.body, m))
      t2 = MinWidth.new(branch(i.else_body, m))
      yes, no = Label.new(b1.label, m, at), Label.new(i.else_label, m, at)
      d1 = Hexagon.new(Label.new(b1.cond, m, at), back, yes, no, none)
      d2 = end_tile(i, t1.out_y && t2.out_y, back, none)
      tile = IfLinks.new(d1, Marged.new(t1, 10.0, 10.0), Marged.new(t2, 10.0, 10.0), d2, b1.body.empty?, i.else_body.empty?, Shapes::INK, i.hline?)
      d1x = tile.left - d1.left
      diff1 = Math.max(0.0, yes.w - d1x)
      diff2 = Math.max(0.0, d1x + d1.width + no.w - tile.width)
      supp = Math.max(0.0, Math.max(yes.h, no.h) - d1.height)
      MargedV.new(Marged.new(tile, diff1, diff2), supp, 0.0)
    end

    # `ConditionalBuilder.createDown`: `first` goes down and `second`
    # round, or stands beside the hexagon when it is a lone stop. The
    # hexagon's text is always the `if`'s condition.
    private def self.down(i : If, b1 : Branch, first : Array(Node), first_label : String?, second : Array(Node),
                          second_label : String?, back : String, m : Render::TextMeasure) : Tile
      at = i.line_number
      none = Label.new(nil, m, at)
      tile1 = MinWidth.new(branch(first, m))
      tile2 = MinWidth.new(branch(second, m))
      d1 = Hexagon.new(Label.new(b1.cond, m, at), back, none, Label.new(second_label, m, at), Label.new(first_label, m, at))
      d2 = end_tile(i, tile1.out_y && tile2.out_y, back, none)
      if single_stop?(second)
        IfDown.new(d1, Marged.new(tile1, 10.0, 10.0), EmptyTile.new, branch(second, m), Shapes::INK)
      elsif single_stop?(first)
        IfDown.new(d1, Marged.new(tile2, 10.0, 10.0), EmptyTile.new, branch(first, m), Shapes::INK)
      elsif first.empty?
        IfDown.new(d1, Marged.new(tile2, 10.0, 10.0), d2, nil, Shapes::INK, i.hline?)
      else
        IfDown.new(d1, Marged.new(tile1, 10.0, 10.0), d2, nil, Shapes::INK, i.hline?)
      end
    end
  end
end
