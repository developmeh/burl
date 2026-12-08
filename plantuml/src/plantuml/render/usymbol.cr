module PlantUML::Render
  # The jar's leaf-keyword symbols (`USymbol*`), measured on 1.2026.10 (formal-spec
  # 12 S55-S58): their text margins, their outlines as a leaf and as a `{ }` body,
  # the three figures drawn over their label, and where each reaches. Geometry only:
  # the description path reads the lines and places the nodes; the class path's
  # shaped packages draw the same bodies.
  module USymbol
    alias Box = {Float64, Float64, Float64, Float64}
    alias Segs = Array(DL::Segment)

    FILL = "#F1F1F1"
    LINE = "#181818"
    # A leaf's outline is stroked 0.5, a body's 1 and unfilled (12 S55, S57).
    LEAF_STROKE = 0.5
    BODY_STROKE = 1.0
    CORNER      = 2.5

    # The kinds drawn as a box round their text, a leaf and a body alike (12 S55, S57).
    BODIES = %w(rectangle artifact stack hexagon process action queue)
    # The kinds drawn only as a leaf: a box, the text alone, or a figure over the
    # label (12 S55, S56); the jar errors on a body of any of them (12 S57).
    LEAVES = %w(agent label collections boundary control entity)
    # The figures, drawn over their label as an actor is (12 S56).
    FIGURES = %w(boundary control entity)

    # The text block's margins, left, right, top and bottom (12 S55). A hexagon's
    # are half its text's width each side, so that it is twice as wide (dot's
    # `shape=hexagon`), and 5 above and below. A collections' text is centered in
    # its front box, 4 short each way. Any other kind is no symbol of these.
    def self.margins(kind : String, block : Float64) : {Float64, Float64, Float64, Float64}
      case kind
      when "queue"       then {5.0, 15.0, 5.0, 5.0}
      when "artifact"    then {10.0, 20.0, 13.0, 10.0}
      when "stack"       then {25.0, 25.0, 10.0, 10.0}
      when "process"     then {20.0, 20.0, 10.0, 10.0}
      when "action"      then {10.0, 20.0, 10.0, 10.0}
      when "hexagon"     then {block / 2, block / 2, 5.0, 5.0}
      when "collections" then {8.0, 12.0, 8.0, 12.0}
      when "rectangle", "agent", "label", "boundary", "control", "entity"
        {10.0, 10.0, 10.0, 10.0}
      else
        raise ArgumentError.new("no symbol #{kind}")
      end
    end

    # The front box of a `collections`, 4 short of the node each way, which its
    # text is centered in (12 S55).
    COLLECTIONS_STEP = 4.0

    def self.leaf_paint : DL::Paint
      DL::Paint.new(fill: FILL, stroke: DL::Stroke.new(LINE, LEAF_STROKE))
    end

    def self.body_paint : DL::Paint
      DL::Paint.new(fill: "none", stroke: DL::Stroke.new(LINE, BODY_STROKE))
    end

    # A box kind's leaf, filling the node dot placed at `x`, `y`, `w` by `h` (12
    # S55). A hexagon's outline is dot's own polygon, `hexagon`, read back.
    def self.leaf(items : Array(DL::Prim), kind : String, x : Float64, y : Float64, w : Float64, h : Float64,
                  hexagon : Array(DL::Point)? = nil) : Nil
      paint = leaf_paint
      case kind
      when "label"
      when "collections"
        s = COLLECTIONS_STEP
        items << DL::Rect.new(x + s, y + s, w - s, h - s, paint, CORNER, CORNER)
        items << DL::Rect.new(x, y, w - s, h - s, paint, CORNER, CORNER)
      when "hexagon"
        items << DL::Poly.new(hexagon || raise(Refused.new("a hexagon dot drew no polygon for")), paint)
      else
        outline(items, kind, x, y, w, h, paint)
      end
    end

    # A box kind's body, on the cluster box dot placed (12 S57): the same outline,
    # unfilled and stroked 1. A hexagon body is a path, its points at its box's
    # corners less 10 and its middle height.
    def self.body(items : Array(DL::Prim), kind : String, x : Float64, y : Float64, w : Float64, h : Float64) : Nil
      paint = body_paint
      return items << DL::Path.new(hexagon_body(x, y, w, h), paint) if kind == "hexagon"
      outline(items, kind, x, y, w, h, paint)
    end

    private def self.outline(items : Array(DL::Prim), kind : String, x : Float64, y : Float64, w : Float64, h : Float64,
                             paint : DL::Paint) : Nil
      case kind
      when "artifact"
        items << DL::Rect.new(x, y, w, h, paint, CORNER, CORNER)
        artifact_tab(items, x + w - TAB_IN, y + TAB_DOWN, paint)
      when "stack"
        # The fill without a line, then the open-topped sides over it.
        items << DL::Rect.new(x + STACK_WING, y, w - 2 * STACK_WING, h, DL::Paint.new(fill: paint.fill, stroke: DL::Stroke.new(DL::NONE, 0.0, widthless: true)), CORNER, CORNER)
        items << DL::Path.new(stack(x, y, w, h), DL::Paint.new(fill: "none", stroke: paint.stroke))
      when "process"
        items << DL::Poly.new(process(x, y, w, h), paint)
      when "action"
        items << DL::Poly.new(action(x, y, w, h), paint)
      when "queue"
        body, rim = queue(x, y, w, h)
        items << DL::Path.new(body, paint)
        items << DL::Path.new(rim, DL::Paint.new(fill: "none", stroke: paint.stroke))
      when "rectangle", "agent"
        items << DL::Rect.new(x, y, w, h, paint, CORNER, CORNER)
      else
        raise ArgumentError.new("no symbol #{kind}")
      end
    end

    # An artifact's tab (12 S55; `USymbolArtifact`): 12 wide and 14 high, its
    # corner folded 6, 17 in from the box's right edge and 5 down.
    TAB_IN   = 17.0
    TAB_DOWN =  5.0
    TAB_W    = 12.0
    TAB_H    = 14.0
    TAB_FOLD =  6.0

    private def self.artifact_tab(items : Array(DL::Prim), tx : Float64, ty : Float64, paint : DL::Paint) : Nil
      w, h, f = TAB_W, TAB_H, TAB_FOLD
      items << DL::Poly.new([{tx, ty}, {tx, ty + h}, {tx + w, ty + h}, {tx + w, ty + f}, {tx + w - f, ty}, {tx, ty}], paint)
      items << DL::Line.new(tx + w - f, ty, tx + w - f, ty + f, DL::Paint.new(stroke: paint.stroke))
      items << DL::Line.new(tx + w, ty + f, tx + w - f, ty + f, DL::Paint.new(stroke: paint.stroke))
    end

    # A stack's sides (12 S55; `USymbolStack`): a 15 wing each side, then down
    # and along the bottom with corners of 2.5, open at the top.
    STACK_WING = 15.0

    private def self.stack(x : Float64, y : Float64, w : Float64, h : Float64) : Segs
      c, l, r, b = CORNER, x + STACK_WING, x + w - STACK_WING, y + h
      arc = ->(sweep : Float64, ex : Float64, ey : Float64) { DL::Segment.new('A', [c, c, 0.0, 0.0, sweep, ex, ey]) }
      [seg('M', x, y), seg('L', l - c, y), arc.call(1.0, l, y + c), seg('L', l, b - c), arc.call(0.0, l + c, b),
       seg('L', r - c, b), arc.call(0.0, r, b - c), seg('L', r, y + c), arc.call(1.0, r + c, y), seg('L', x + w, y)]
    end

    # A process's and an action's points (12 S55): a point 10 out at the right's
    # middle; a process's left comes in 10 at its middle too.
    POINT = 10.0

    private def self.process(x : Float64, y : Float64, w : Float64, h : Float64) : Array(DL::Point)
      action(x, y, w, h) << {x + POINT, y + h / 2}
    end

    private def self.action(x : Float64, y : Float64, w : Float64, h : Float64) : Array(DL::Point)
      [{x, y}, {x + w - POINT, y}, {x + w, y + h / 2}, {x + w - POINT, y + h}, {x, y + h}]
    end

    # A queue's drum on its side (12 S55, C4's 12 S17): the body, its ends
    # curving 5 in, and the rim, its right end's near edge.
    QUEUE_END = 5.0

    def self.queue(x : Float64, y : Float64, w : Float64, h : Float64) : {Segs, Segs}
      e, my, r, b = QUEUE_END, y + h / 2, x + w, y + h
      body = [seg('M', x + e, y), seg('L', r - e, y), seg('C', r, y, r, my, r, my),
              seg('C', r, my, r, b, r - e, b), seg('L', x + e, b), seg('C', x, b, x, my, x, my),
              seg('C', x, my, x, y, x + e, y)]
      rim = [seg('M', r - e, y), seg('C', r - 2 * e, y, r - 2 * e, my, r - 2 * e, my), seg('C', r - 2 * e, b, r - e, b, r - e, b)]
      {body, rim}
    end

    # A hexagon body's path (12 S57): from the left's middle, up to an eighth of
    # its width in along the top, round to the left's middle again.
    HEXAGON_BODY_IN = 8.0

    private def self.hexagon_body(x : Float64, y : Float64, w : Float64, h : Float64) : Segs
      d, my, r, b = w / HEXAGON_BODY_IN, y + h / 2, x + w, y + h
      [seg('M', x, my), seg('L', x + d, y), seg('L', r - d, y), seg('L', r, my), seg('L', r - d, b),
       seg('L', x + d, b), seg('L', x, my)]
    end

    private def self.seg(op : Char, *args : Float64) : DL::Segment
      DL::Segment.new(op, args.to_a)
    end

    # A leaf's extent (`LimitFinder`, 12 S55): a box's from 1 above and left
    # of its corner to 1 short of its far one, an artifact's 6 further right; a
    # process's, an action's and a hexagon's their points' and 10 more each
    # side; a queue's its box, and a stack's 1 higher, its fill being a box.
    POLYGON_REACH  = 10.0
    ARTIFACT_REACH =  6.0

    def self.leaf_extent(kind : String, x : Float64, y : Float64, w : Float64, h : Float64, hexagon : Array(DL::Point)? = nil) : Array(Box)
      case kind
      when "label"             then [] of Box
      when "process", "action" then [reach({x, y, x + w, y + h})]
      when "hexagon"           then [reach(bounds(hexagon || [] of DL::Point))]
      when "queue"             then [{x, y, x + w, y + h}]
      when "stack"             then [{x, y - 1, x + w, y + h}]
      else                          body_extent(kind, x, y, w, h)
      end
    end

    # A body's extent (12 S57), on its cluster box: a box's from 1 above and
    # left, an artifact's 6 further right; a process's and an action's 10 past
    # each side; a hexagon's and a queue's their box, a stack's 1 higher.
    def self.body_extent(kind : String, x : Float64, y : Float64, w : Float64, h : Float64) : Array(Box)
      case kind
      when "process", "action" then [reach({x, y, x + w, y + h})]
      when "hexagon", "queue"  then [{x, y, x + w, y + h}]
      when "stack"             then [{x, y - 1, x + w, y + h}]
      when "artifact"          then [{x - 1, y - 1, x + w - 1 + ARTIFACT_REACH, y + h - 1}]
      else                          [{x - 1, y - 1, x + w - 1, y + h - 1}]
      end
    end

    private def self.reach(b : Box) : Box
      {b[0] - POLYGON_REACH, b[1], b[2] + POLYGON_REACH, b[3]}
    end

    private def self.bounds(ps : Array(DL::Point)) : Box
      xs, ys = ps.map(&.[0]), ps.map(&.[1])
      {xs.min? || 0.0, ys.min? || 0.0, xs.max? || 0.0, ys.max? || 0.0}
    end

    # A figure (12 S56; `USymbolSimpleAbstract.asSmall`): its size, then its
    # label below it, centered. A boundary is a bar and a line out to a circle of
    # radius 12; a control a circle under an arrowhead; an entity a circle over a
    # line.
    module Figure
      RADIUS = 12.0
      HEIGHT = 32.0

      def self.width(kind : String) : Float64
        kind == "boundary" ? 49.0 : 32.0
      end

      def self.height(kind : String) : Float64
        HEIGHT
      end

      # The figure whose middle is `cx` and whose top is `y`.
      def self.draw(items : Array(DL::Prim), kind : String, cx : Float64, y : Float64) : Nil
        paint = USymbol.leaf_paint
        stroke = paint.stroke
        cy = y + HEIGHT / 2
        case kind
        when "boundary"
          bx = cx - width(kind) / 2 + 4
          items << DL::Path.new([DL::Segment.new('M', [bx, y + 4]), DL::Segment.new('L', [bx, y + 28]),
                                 DL::Segment.new('M', [bx, cy]), DL::Segment.new('L', [bx + 17, cy])],
            DL::Paint.new(fill: "none", stroke: stroke))
          items << DL::Ellipse.new(bx + 29, cy, RADIUS, RADIUS, paint)
        when "control"
          items << DL::Ellipse.new(cx, cy, RADIUS, RADIUS, paint)
          ay = y + 4
          items << DL::Poly.new([{cx - 4, ay}, {cx + 2, ay - 5}, {cx, ay}, {cx + 2, ay + 5}, {cx - 4, ay}],
            DL::Paint.new(fill: LINE, stroke: DL::Stroke.new(LINE, 1.0)))
        else
          items << DL::Ellipse.new(cx, cy, RADIUS, RADIUS, paint)
          items << DL::Line.new(cx - RADIUS, y + 30, cx + RADIUS, y + 30, DL::Paint.new(stroke: stroke))
        end
      end

      # Its extent: its circle's box, less 1 at the far side, as an actor's head's
      # is, and a boundary's bar, a control's arrowhead and an entity's line by
      # their points.
      def self.extent(kind : String, cx : Float64, y : Float64) : Array(Box)
        cy = y + HEIGHT / 2
        ox = kind == "boundary" ? cx - width(kind) / 2 + 33 : cx
        boxes = [{ox - RADIUS, cy - RADIUS, ox + RADIUS - 1, cy + RADIUS - 1}]
        case kind
        when "boundary"
          bx = cx - width(kind) / 2 + 4
          boxes.concat([{bx, y + 4, bx, y + 4}, {bx, y + 28, bx, y + 28}, {bx, cy, bx, cy}, {bx + 17, cy, bx + 17, cy}])
        when "control"
          boxes.concat([{cx - 4, y + 4, cx - 4, y + 4}, {cx + 2, y - 1, cx + 2, y - 1}, {cx + 2, y + 9, cx + 2, y + 9}])
        else
          boxes.concat([{cx - RADIUS, y + 30, cx + RADIUS, y + 30}])
        end
        boxes
      end
    end
  end
end
