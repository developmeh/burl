module PlantUML::Render
  # A5a (08-layout.md, quirks 12 and 13): an arrow's two ends as 1.2026.8
  # draws them, ported from `ComponentRoseArrow` and
  # `ComponentRoseSelfArrow` at 149874a. An end has a head, a part and a
  # circle, `ArrowDressing` and `ArrowDecoration` in the Java.
  enum EndHead
    None
    Normal
    Async
    Cross
  end

  enum EndPart
    Full
    Top
    Bottom
  end

  record ArrowEnd, head : EndHead, part : EndPart, circle : Bool do
    # An end of `Arrow`, written end for end (03 S3's table). A `Circle`
    # head is an end whose one glyph is its circle.
    # A cross keeps the part `withPart` gave its end before the `x`
    # replaced the head (`CommandArrow.java:361-386`): `part` is
    # `Arrow#left_part` / `#right_part`.
    def self.of(h : Head, circle : Bool, part : Symbol? = nil) : ArrowEnd
      head, p = case h
                in .none?, .circle?   then {EndHead::None, EndPart::Full}
                in .open?             then {EndHead::Normal, EndPart::Full}
                in .thin?             then {EndHead::Async, EndPart::Full}
                in .half_top?         then {EndHead::Normal, EndPart::Top}
                in .half_bottom?      then {EndHead::Normal, EndPart::Bottom}
                in .thin_half_top?    then {EndHead::Async, EndPart::Top}
                in .thin_half_bottom? then {EndHead::Async, EndPart::Bottom}
                in .cross?            then {EndHead::Cross, cross_part(part)}
                end
      new(head, p, circle)
    end

    private def self.cross_part(part : Symbol?) : EndPart
      case part
      when :top    then EndPart::Top
      when :bottom then EndPart::Bottom
      else              EndPart::Full
      end
    end

    # The sender's end and the receiver's, `dressing1` and `dressing2`
    # before a tile reverses them (`CommandArrow.java:316-389`).
    def self.sender_receiver(a : Arrow) : {ArrowEnd, ArrowEnd}
      l = of(a.left_head, a.left_circle?, a.left_part)
      r = of(a.right_head, a.right_circle?, a.right_part)
      a.direction.right_to_left? ? {r, l} : {l, r}
    end

    def plain? : Bool
      !circle && head.none?
    end

    def full_normal? : Bool
      head.normal? && part.full?
    end
  end

  # What is drawn at an end, besides the shaft: a filled head polygon,
  # an async barb (a stroked line), a cross's stroke (width 2), or a
  # circle (one point, its centre).
  enum MarkKind
    Head
    Barb
    Cross
    Circle
  end

  record Mark, kind : MarkKind, points : Array({Float64, Float64})

  module ArrowEnds
    DELTA_X = 10.0 # arrowDeltaX
    DELTA_Y =  4.0 # arrowDeltaY
    CROSS   =  6.0 # spaceCrossX
    DIAM    =  8.0 # diamCircle
    THIN    =  1.5 # thinCircle
    # The circle sits this far above the arrow: half its stroke
    # (`ComponentRoseArrow.java:204, 241`).
    CIRCLE_RISE = THIN / 2

    # `ArrowConfiguration.getArrowDirection` (`:184-194`) on the ends as
    # drawn: :right for LEFT_TO_RIGHT_NORMAL, :left for
    # RIGHT_TO_LEFT_REVERSE, :both otherwise.
    def self.direction(d1 : ArrowEnd, d2 : ArrowEnd) : Symbol
      return :right if d1.head.none? && !d2.head.none?
      return :left if !d1.head.none? && d2.head.none?
      :both
    end

    # A5d: how far a slanted arrow's left and right ends drop, for an
    # inclination `n` (both `(N)`s added). The left end drops when the right
    # has no head (or a cross), the right end when the left has none, a cross
    # or a filled head (`ArrowConfiguration.getInclination1/2` at 149874a).
    # Both can be `n`: then only the left end is drawn dropped, and the tile
    # is `2n` taller (T176 s05).
    def self.drops(d1 : ArrowEnd, d2 : ArrowEnd, n : Int32) : {Float64, Float64}
      inc1 = d2.head.none? || d2.head.cross? ? n : 0
      inc2 = d1.head.none? || d1.head.cross? || d1.head.normal? ? n : 0
      {inc1.to_f, inc2.to_f}
    end

    # An arrow between two x on one row (`ComponentRoseArrow.drawInternalU`,
    # `:84-140`, and `drawDressing1`/`drawDressing2`, `:199-311`): `x0` its
    # left end, `w` the distance to its right end, `d1` the left end's
    # dressing and `d2` the right's. Returns the shaft and the marks, in
    # the order the oracle writes them: the left end's, the right's.
    # `drops`, the left and right ends' (A5d): each end's dressing is drawn
    # at its tip moved down by its drop and rotated about the tip, the left
    # by atan2(-inc1, w) and the right by atan2(inc2, w)
    # (`ComponentRoseArrow.java:152-154, 212-265`). `turn` false leaves the
    # dressings at their dropped tips unturned, the shape a `LimitFinder`
    # bounds a filled head by (08 A5e).
    def self.between(x0 : Float64, w : Float64, y : Float64, d1 : ArrowEnd, d2 : ArrowEnd, strict : Bool,
                     drops : {Float64, Float64} = {0.0, 0.0}, turn : Bool = true) : { {Float64, Float64}, Array(Mark) }
      start = 0.0
      len = w - 1
      pos1 = x0 + 1
      pos2 = x0 + w - 2
      if d2.circle
        len -= d2.head.none? ? DIAM / 2 : DIAM / 2 + THIN
      end
      if d1.circle
        case d1.head
        when .none?
          start += DIAM / 2
          len -= DIAM / 2
        when .async?, .normal?
          start += DIAM / 2 + THIN
          len -= DIAM / 2 + THIN
        end
      end
      len -= DELTA_X / 2 if d2.full_normal?
      if d1.full_normal?
        start += DELTA_X / 2
        len -= DELTA_X / 2
      end
      len -= 2 * CROSS if d2.head.cross?
      if d1.head.cross?
        start += 2 * CROSS
        len -= 2 * CROSS
      end

      inc1, inc2 = drops
      marks = [] of Mark
      # drawDressing1 (`:199-233`): the left end, pointing left.
      x = pos1
      y1 = y + inc1
      if d1.circle
        marks << Mark.new(MarkKind::Circle, [{x - THIN, y1 - CIRCLE_RISE}])
        x += DIAM / 2 + THIN unless d1.head.cross?
      end
      left = [] of Mark
      dressing(left, d1, x, y1, 1.0, strict)
      marks.concat(rotated(left, x, y1, turn ? Math.atan2(-inc1, w) : 0.0))
      # drawDressing2 (`:235-270`): the right end, pointing right.
      x = pos2
      y2 = y + inc2
      if d2.circle
        marks << Mark.new(MarkKind::Circle, [{x + THIN, y2 - CIRCLE_RISE}])
        x -= DIAM / 2 + THIN
      end
      right = [] of Mark
      dressing(right, d2, x, y2, -1.0, strict)
      marks.concat(rotated(right, x, y2, turn ? Math.atan2(inc2, w) : 0.0))
      { {x0 + start, x0 + start + len}, marks }
    end

    # Marks rotated by `theta` about (`cx`, `cy`), as `UPolygon.rotate` and
    # `ULine.rotate` turn a dressing about its origin, the tip: x' = x cos -
    # y sin, y' = x sin + y cos, y pointing down. A cross is not turned: its
    # two strokes are drawn fixed at the dropped tip (`drawDressing1/2`, T179
    # d04). A level arrow's marks come back as they were.
    private def self.rotated(marks : Array(Mark), cx : Float64, cy : Float64, theta : Float64) : Array(Mark)
      return marks if theta == 0.0
      c, s = Math.cos(theta), Math.sin(theta)
      marks.map do |mk|
        next mk if mk.kind.cross?
        Mark.new(mk.kind, mk.points.map { |(px, py)| {cx + (px - cx) * c - (py - cy) * s, cy + (px - cx) * s + (py - cy) * c} })
      end
    end

    # One end's head at its tip `x`; `back` is +1 when the head's body
    # lies right of its tip (the left end), -1 when left (the right end).
    private def self.dressing(marks, d : ArrowEnd, x, y, back, strict) : Nil
      case d.head
      when .async?
        marks << Mark.new(MarkKind::Barb, [{x, y}, {x + back * DELTA_X, y - DELTA_Y}]) unless d.part.bottom?
        marks << Mark.new(MarkKind::Barb, [{x, y}, {x + back * DELTA_X, y + DELTA_Y}]) unless d.part.top?
      when .cross?
        a, b = x + back * CROSS, x + back * (CROSS + DELTA_X)
        lo, hi = {a, b}.min, {a, b}.max
        marks << Mark.new(MarkKind::Cross, [{lo, y - DELTA_X / 2}, {hi, y + DELTA_X / 2}])
        marks << Mark.new(MarkKind::Cross, [{lo, y + DELTA_X / 2}, {hi, y - DELTA_X / 2}])
      when .normal?
        marks << Mark.new(MarkKind::Head, polygon(d.part, x, y, back, strict))
      end
    end

    # `getPolygonNormal` / `getPolygonReverse` (`:272-311`).
    private def self.polygon(part : EndPart, x, y, back, strict) : Array({Float64, Float64})
      b = x + back * DELTA_X
      case part
      in .top?    then [{b, y - DELTA_Y}, {x, y}, {b, y}]
      in .bottom? then [{b, y}, {x, y}, {b, y + DELTA_Y}]
      in .full?
        pts = [{b, y - DELTA_Y}, {x, y}, {b, y + DELTA_Y}]
        pts << {x + back * (DELTA_X - 4), y} unless strict
        pts
      end
    end

    # The loop's far leg, from the lifeline (`arrowWidth - 3`).
    LOOP_FAR = 42.0

    # A self-message's loop (`ComponentRoseSelfArrow.drawRightSide`,
    # `:91-174`, and `drawLeftSide`, `:176-273`). `c` is the area's origin
    # on the page: right to left, the point the Java calls
    # `prefTextWidth`. `x1` and `x2` are the outgoing and return legs'
    # starting offsets after the Java's area deltas (`getDeltaX1`, and on
    # the left `getLevel` and `getLiveDeltaSize`), and `level` is the
    # area's level; at no bar they are 0, 1 and 0. `d1` is the outgoing
    # leg's end, `d2` the return leg's; `y` the outgoing leg, `low` the
    # return. Returns the three legs and the marks: the circles, then the
    # outgoing end's head, then the return's.
    def self.self_loop(c : Float64, y : Float64, low : Float64, leftward : Bool, d1 : ArrowEnd, d2 : ArrowEnd, strict : Bool,
                       x1 : Float64 = 0.0, x2 : Float64 = 1.0, level : Int32 = 0) : {Array({Float64, Float64, Float64, Float64}), Array(Mark), Array(Mark)}
      part = d2.head.none? ? d1.part : d2.part # ArrowConfiguration.getPart
      circles = [] of Mark
      heads = [] of Mark
      legs = if leftward
               self_loop_left(c, y, low, part, d1, d2, strict, circles, heads, x1, x2, level)
             else
               self_loop_right(c, y, low, part, d1, d2, strict, circles, heads, x1, x2)
             end
      {legs, circles, heads}
    end

    # `drawLeftSide` (`:176-273`): a loop written right to left.
    private def self.self_loop_left(c, y, low, part, d1, d2, strict, circles, heads, x1, x2, level) : Array({Float64, Float64, Float64, Float64})
      if d1.circle
        circles << Mark.new(MarkKind::Circle, [{c - x1 + 1 - THIN, y - CIRCLE_RISE}])
        x1 += DIAM / 2 - THIN
        x1 += THIN if d1.head.none?
      end
      if d2.circle
        circles << Mark.new(MarkKind::Circle, [{c - x2 + 2 - THIN, low - CIRCLE_RISE}])
        x2 += DIAM / 2 + THIN
      end
      # spaceCrossX + (level > 0 ? level * deltaSize : spaceCrossX) (`:214-219`).
      indent = level > 0 ? 5.0 * level : CROSS
      x1 += CROSS + indent if d1.head.cross?
      x2 += CROSS + indent if d2.head.cross?
      extra = d2.full_normal? ? 1.0 : 0.0
      x1 += 1
      far = c - LOOP_FAR
      legs = [{far, y, c - x1, y}, {far, y, far, low}, {far, low, c - x2 - extra, low}]
      x2 += 1 if d2.full_normal?
      x2 += 1 if d2.head.async?
      if d1.head.cross?
        cross(heads, c - x1 - CROSS / 2, y)
      elsif d1.head.normal?
        heads << Mark.new(MarkKind::Head, self_polygon(part, c, y, -1.0, strict))
      end
      if d2.head.cross?
        cross(heads, c - x2 - CROSS / 2, low)
      elsif d2.head.async?
        barbs(heads, part, c - x2, low, -1.0)
      elsif d2.head.normal?
        heads << Mark.new(MarkKind::Head, self_polygon(part, c - x2, low, -1.0, strict))
      end
      legs
    end

    # `drawRightSide` (`:91-174`): a loop written left to right.
    private def self.self_loop_right(c, y, low, part, d1, d2, strict, circles, heads, x1, x2) : Array({Float64, Float64, Float64, Float64})
      if d1.circle
        circles << Mark.new(MarkKind::Circle, [{c + x1 + 1 - THIN, y - CIRCLE_RISE}])
        x1 += DIAM / 2 + THIN + 1
        x1 -= THIN + 1 if d1.head.none?
      end
      if d2.circle
        circles << Mark.new(MarkKind::Circle, [{c + x2 - THIN, low - CIRCLE_RISE}])
        x2 += DIAM / 2 + THIN
      end
      x1 += 2 * CROSS if d1.head.cross?
      x2 += 2 * CROSS if d2.head.cross?
      back = d2.head.async? ? 1.0 : 0.0
      far = c + LOOP_FAR
      legs = [{c + x1, y, far, y}, {far, y, far, low}, {c + x2 - back, low, far, low}]
      if d1.head.cross?
        cross(heads, c + CROSS, y)
      elsif d1.head.async?
        barbs(heads, part, c + x1, y, 1.0, flip: true)
      elsif d1.head.normal?
        heads << Mark.new(MarkKind::Head, self_polygon(part, c + x1, y, 1.0, strict))
      end
      if d2.head.cross?
        cross(heads, c + CROSS, low)
      elsif d2.head.async?
        barbs(heads, part, c + x2, low, 1.0)
      elsif d2.head.normal?
        heads << Mark.new(MarkKind::Head, self_polygon(part, c + x2, low, 1.0, strict))
      end
      legs
    end

    # A cross whose left strokes start at `x` (`:131-137, 152-160, 238-259`).
    private def self.cross(marks, x, y) : Nil
      marks << Mark.new(MarkKind::Cross, [{x, y - DELTA_X / 2}, {x + DELTA_X, y + DELTA_X / 2}])
      marks << Mark.new(MarkKind::Cross, [{x, y + DELTA_X / 2}, {x + DELTA_X, y - DELTA_X / 2}])
    end

    # Async barbs from `x`. The return leg's: up unless BOTTOM_PART, down
    # unless TOP_PART. The outgoing leg's (`flip`, `:138-146`): the Java
    # draws the down barb unless BOTTOM_PART and the up barb unless
    # TOP_PART, so the half is mirrored there.
    private def self.barbs(marks, part : EndPart, x, y, dir, flip = false) : Nil
      up, down = flip ? {DELTA_Y, -DELTA_Y} : {-DELTA_Y, DELTA_Y}
      marks << Mark.new(MarkKind::Barb, [{x, y}, {x + dir * DELTA_X, y + up}]) unless part.bottom?
      marks << Mark.new(MarkKind::Barb, [{x, y}, {x + dir * DELTA_X, y + down}]) unless part.top?
    end

    # `ComponentRoseSelfArrow.getPolygon` (`:275-296`), translated to the
    # tip `x`: a half is drawn one pixel further out than a full head.
    private def self.self_polygon(part : EndPart, x, y, dir, strict) : Array({Float64, Float64})
      d = dir * DELTA_X
      case part
      in .top?    then [{x + d - 1, y - DELTA_Y}, {x - 1, y}, {x + d - 1, y}]
      in .bottom? then [{x + d - 1, y}, {x - 1, y}, {x + d - 1, y + DELTA_Y}]
      in .full?
        pts = [{x + d, y - DELTA_Y}, {x, y}, {x + d, y + DELTA_Y}]
        pts << {x + d - dir * 4, y} unless strict
        pts
      end
    end
  end
end
