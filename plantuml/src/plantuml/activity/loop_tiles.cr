module PlantUML::Activity
  # `while` (formal-spec 15 S11; `FtileWhile`): the hexagon, its `is`
  # label north of it and its `endwhile` label west; the body under it,
  # unwrapped; the way back round the right, up into the hexagon's east
  # vertex; and the way out from its west vertex, down the left side at
  # 12, then across to the middle at the bottom. A `stop` or `end` written
  # straight after `endwhile` is drawn left of the loop and the way out
  # leads into it, with no way out of the whole (`OutSpecial`).
  class WhileTile < Tile
    H = 12.0
    getter width : Float64
    getter height : Float64
    getter left : Float64

    def initialize(@d1 : Hexagon, @body : Tile, @special : Tile?, @backward : Tile?, @back1 : Label, @colour : String)
      gl = Math.max(@d1.left, @body.left)
      gw = Math.max(@d1.width + gl - @d1.left, @body.width + gl - @body.left)
      gh = @d1.height + @body.height
      sp = @special.try(&.width) || 0.0
      @width = sp + gw + 3 * H + (@backward.try(&.width) || 0.0)
      @height = gh + 4 * H + @back1.h
      @left = sp + gl + 2 * H
    end

    def in_y : Float64
      @d1.in_y
    end

    def out_y : Float64?
      @special ? nil : @height
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      h1 = At.new(x + @left - @d1.left, y, @d1)
      bd = At.new(x + @left - @body.left, y + @d1.height + (@height - @d1.height - @body.height - @back1.h) / 2, @body)
      bw = @backward.try { |t| At.new(x + @width - t.width, y + (@height - t.height) / 2, t) }
      @body.draw(c, bd.x, bd.y)
      @d1.draw(c, h1.x, h1.y)
      sp = nil
      if s = @special
        half = ((@d1.out_y || @d1.height) - @d1.in_y) / 2
        sp = At.new(Math.min(bd.x - H, h1.x) - s.width, y + Math.max(3 * half, 4 * H), s)
        s.draw(c, sp.x, sp.y)
      end
      if b = bw
        b.tile.draw(c, b.x, b.y)
      end
      ymid = h1.y + @d1.in_y + ((@d1.out_y || @d1.height) - @d1.in_y) / 2
      xe = h1.x + @d1.width
      if @body.width == 0 || @body.height == 0
        back(c, h1.out_pt.not_nil!, bd, x, ymid, xe, nil)
      else
        c.add(Snake.new([h1.out_pt.not_nil!, bd.in_pt], Dir::Down, @colour))
        if o = bd.out_pt
          if b = bw
            # `Backward1` and `Backward2`: up into the backward action, then
            # up and across into the hexagon's east vertex.
            y1b = Math.max(o[1], bd.y + @body.height) + H
            bx = b.x + b.tile.left
            c.empties << Shapes::Empty.new(o[0], y1b, 5.0, H)
            s1 = Snake.new([o, {o[0], y1b}, {bx, y1b}, {bx, b.y + (b.tile.out_y || b.tile.height)}], Dir::Up, @colour)
            s1.label, s1.bottom = @back1, true
            c.add(s1)
            c.add(Snake.new([{bx, b.y + b.tile.in_y}, {bx, ymid}, {xe, ymid}], Dir::Left, @colour))
          else
            back(c, o, bd, x, ymid, xe, @back1)
          end
        end
      end
      if s = sp
        sin = s.in_pt
        c.add(Snake.new([{h1.x, ymid}, {sin[0], ymid}, sin], Dir::Down, @colour))
      else
        # `ConnectionOut`: two snakes, the first LIMITED, with a head on its
        # way down and none at its end.
        c.add(Snake.new([{h1.x, ymid}, {x + H, ymid}, {x + H, y + @height}], nil, @colour, Dir::Down, Merge::Limited))
        c.add(Snake.new([{x + H, y + @height}, {x + @left, y + @height}], nil, @colour))
      end
    end

    # `BackSimple` and `BackEmpty`: down 12 below the body, across to the
    # tile's right edge, up, and left into the hexagon's east vertex, with a
    # head on the way up; room kept under the body's way out.
    private def back(c : Canvas, o : Point, bd : At, x : Float64, ymid : Float64, xe : Float64, label : Label?) : Nil
      y1b = Math.max(o[1], bd.y + @body.height) + H
      c.empties << Shapes::Empty.new(o[0], y1b, 5.0, H) if label
      s = Snake.new([o, {o[0], y1b}, {x + @width, y1b}, {x + @width, ymid}, {xe, ymid}], Dir::Left, @colour, Dir::Up)
      if l = label
        s.label, s.bottom = l, true
      end
      c.add(s)
    end
  end

  # `repeat` (S12; `FtileRepeat`): its start, a 24 by 24 diamond or the
  # action `repeat :R;` names, over the body; under it the hexagon of the
  # `repeat while` condition, its `is` label east and its `not` label
  # south; the way back round the right, up into the start's east side.
  class RepeatTile < Tile
    H = 12.0
    getter width : Float64
    getter height : Float64
    getter left : Float64

    # `cond_w`: the condition beside an EMPTY_DIAMOND (S17), which the tile
    # is at least as wide as, + 24 (`FtileRepeat.calculateDimensionFtile`).
    def initialize(@d1 : Tile, @body : Tile, @d2 : Tile, @backward : Tile?, @colour : String, cond_w : Float64 = 0.0)
      @left = {@body.left, @d1.width / 2, @d2.width / 2}.max
      right = {@body.width - @body.left, @d1.width / 2, @d2.width / 2}.max
      @width = {@left + right, cond_w + 2 * H}.max + (@backward.try(&.width) || 0.0) + 2 * H
      @height = @d1.height + @body.height + @d2.height + 8 * H
    end

    # The condition shape's own height, its middle the way back leaves from:
    # a hexagon's without its north label, else the shape's (S17).
    private def cond_h : Float64
      case d = @d2
      when Hexagon       then d.hex_h
      when Diamond       then d.hex_h
      when DiamondSquare then d.hex_h
      else                    d.height
      end
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      a1 = At.new(x + @left - @d1.width / 2, y, @d1)
      bd = At.new(x + @left - @body.left, y + @d1.height + (@height - @d1.height - @d2.height - @body.height) / 2, @body)
      a2 = At.new(x + @left - @d2.width / 2, y + @height - @d2.height, @d2)
      bw = @backward.try { |t| At.new(x + @width - t.width, y + (@height - t.height) / 2, t) }
      @body.draw(c, bd.x, bd.y)
      @d1.draw(c, a1.x, a1.y)
      @d2.draw(c, a2.x, a2.y)
      if b = bw
        b.tile.draw(c, b.x, b.y)
      end
      p1 = a1.out_pt.not_nil!
      p2 = bd.in_pt
      pts = [p1]
      if p1[0] != p2[0]
        my = (p1[1] + p2[1]) / 2
        pts << {p1[0], my} << {p2[0], my}
      end
      c.add(Snake.new(pts << p2, Dir::Down, @colour))
      d1mid = a1.y + @d1.height / 2
      d2mid = a2.y + cond_h / 2
      if b = bw
        bx = b.x + b.tile.left
        x1 = bx < a2.x + @d2.width / 2 ? a2.x : a2.x + @d2.width
        c.add(Snake.new([{x1, d2mid}, {bx, d2mid}, {bx, b.y + (b.tile.out_y || b.tile.height)}], Dir::Up, @colour))
        c.add(Snake.new([{bx, b.y + b.tile.in_y}, {bx, d1mid}, {a1.x + @d1.width, d1mid}], Dir::Left, @colour))
      else
        xr = x + @width - H
        c.add(Snake.new([{a2.x + @d2.width, d2mid}, {xr, d2mid}, {xr, d1mid}, {a1.x + @d1.width, d1mid}], Dir::Left, @colour, Dir::Up))
      end
      if o = bd.out_pt
        c.add(Snake.new([o, a2.in_pt], Dir::Down, @colour))
      end
    end
  end

  module LoopTiles
    # `FtileFactoryDelegatorWhile`: the hexagon with the `is` label north
    # and the `endwhile` label west; `special`, a stop or end written right
    # after `endwhile`.
    def self.while_tile(w : While, special : Tile?, m : Render::TextMeasure) : Tile
      at = w.line_number
      none = Label.new(nil, m, at)
      d1 = Hexagon.new(Label.new(w.cond, m, at), w.fill || Shapes::FILL, Label.new(w.out_label, m, at), none, none, Label.new(w.in_label, m, at))
      body = Draw.tile(w.body, m) || EmptyTile.new
      bw = w.backward.try { |a| NoteTiles.wrap(BoxTile.new(a, m), a, m) }
      WhileTile.new(d1, body, special, bw, none, Shapes::INK)
    end

    # `FtileFactoryDelegatorRepeat`: the start diamond, or the start action
    # filled with the `repeat` line's colour; the condition's hexagon in the
    # same colour, its `is` label east and its `not` label south.
    def self.repeat_tile(r : Repeat, m : Render::TextMeasure) : Tile
      at = r.line_number
      none = Label.new(nil, m, at)
      fill = r.fill || Shapes::FILL
      d1 = r.start.try { |a| BoxTile.new(a, m, fill).as(Tile) } || Diamond.new(fill, none, none, none).as(Tile)
      cond = Label.new(r.cond, m, at)
      d2 = case r.style
           when :empty_diamond  then Diamond.new(fill, none, none, cond)
           when :inside_diamond then DiamondSquare.new(cond, fill, Label.new(r.yes, m, at), Label.new(r.no, m, at))
           else                      Hexagon.new(cond, fill, none, Label.new(r.yes, m, at), Label.new(r.no, m, at))
           end
      body = Draw.tile(r.body, m) || EmptyTile.new
      bw = r.backward.try { |a| NoteTiles.wrap(BoxTile.new(a, m), a, m) }
      RepeatTile.new(d1, body, d2, bw, Shapes::INK, r.style == :empty_diamond ? cond.w : 0.0)
    end
  end
end
