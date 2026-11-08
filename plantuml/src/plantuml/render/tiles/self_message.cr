module PlantUML::Render
  # A message from a column to itself (A8, §8.5). Measured on 1.2026.3 /
  # 208af3a, 2026-10-05, with C the lifeline's x and y the arrow's:
  #
  # - **left to right** (`A -> A`): legs from C to C+42 at y, down 13 at
  #   C+42, back from C+42 to C+1 at y+13, the head's tip at C+1
  #   pointing left; the label 7 right of C (T21);
  # - **right to left** (`B <- B`): legs from C-42 to C-1 at y, down 13 at
  #   C-42, back from C-42 to C-2 at y+13, the tip at C-2 pointing
  #   right; the label's left edge at C - W + 7 (`left loop`: 85.783 -
  #   64.31 + 7 = 28.473);
  # - the tile is lh + 27 tall, the arrow lh + 6 below its top, and the
  #   label's top 4 below it, as a message's; a dotted one dashes all
  #   three legs;
  # - W = max(label + 14, 50) holds the NEXT column right of this one
  #   (left to right) or this one right of the PREVIOUS (right to left);
  #   where there is no such column the canvas grows instead (T22-T24).
  class SelfMessageTile < Tile
    LOOP_WIDTH = 42.0 # the loop's far leg, from the lifeline
    LOOP_DROP  = 13.0 # the loop's height
    TILE_EXTRA = 27.0 # A8: lh + 2 + 4 + 13 + 8
    MIN_WIDTH  = 50.0 # A8: arrowWidth + 5
    LABEL_PAD  = 14.0 # A8: the label's padding, 7 each side

    # The loop's shifts, summed over the hooks a later slice registers
    # (slice 3: bars, §8.7), as {start, loop, reach, back}, each measured
    # away from the lifeline in the loop's direction: the outgoing leg's
    # start; the far leg and the label; the reach that holds the next
    # column (left to right) or this one off the previous (right to left),
    # or grows the canvas (§8.5's C2); and the return leg's end and the
    # head's tip.
    alias LoopHook = Context, SelfMessageTile -> {Float64, Float64, Float64, Float64}
    LOOP_HOOKS = [] of LoopHook

    # Called as the tile is placed (A2), its top set, for a later slice's
    # effect on a column (slice 3: a destroy on the message cuts the
    # lifeline at the tile's bottom).
    alias RowHook = Context, SelfMessageTile -> Nil
    ROW_HOOKS = [] of RowHook
    # `MessageTile#cut_floor`: the bottom of the row a note against this
    # self-message makes (A13c).
    property cut_floor : Float64? = nil

    def shifts(ctx : Context) : {Float64, Float64, Float64, Float64}
      start = loop = reach = back = 0.0
      LOOP_HOOKS.each do |hook|
        s, l, r, b = hook.call(ctx, self)
        start += s
        loop += l
        reach += r
        back += b
      end
      {start, loop, reach, back}
    end

    getter message : Message

    def initialize(@message, index)
      super(@message, index)
    end

    def leftward? : Bool
      @message.arrow.direction.right_to_left?
    end

    def label(ctx : Context) : MessageLabel?
      return @label if @label_read
      @label_read = true
      @label = MessageLabel.of(@message.label, @index, ctx, @message.line_number)
    end

    @label : MessageLabel? = nil
    @label_read = false

    def label_height(ctx : Context) : Float64
      label(ctx).try(&.height(ctx)) || 0.0
    end

    def height(ctx : Context) : Float64
      ROW_HOOKS.each(&.call(ctx, self))
      label_height(ctx) + TILE_EXTRA
    end

    def contact(ctx : Context) : Float64
      label_height(ctx) + MessageTile::CONTACT
    end

    def width(ctx : Context) : Float64
      {(label(ctx).try(&.width(ctx)) || 0.0) + LABEL_PAD, MIN_WIDTH}.max
    end

    def constrain(ctx : Context, x : XSolver) : Nil
      i = ctx.column(@message.from).index
      if leftward?
        x.at_least(i, XSolver::Anchor::Centre, i - 1, XSolver::Anchor::Centre, width(ctx) + shifts(ctx)[2]) if i > 0
      elsif i + 1 < ctx.columns.size
        x.at_least(i + 1, XSolver::Anchor::Centre, i, XSolver::Anchor::Centre, width(ctx) + shifts(ctx)[2])
      end
    end

    # The loop's reach, which grows the canvas where no column holds it.
    # Where a note against this self-message is placed from
    # (`CommunicationTileSelfNoteLeft`/`Right`, `:108-110` and
    # `CommunicationTileSelf.getMinX`/`getMaxX`, `:263-277 @ 149874a`): a
    # left note ends at getMinX, a right note starts at getMaxX. Left to
    # right, getMinX is the lifeline and getMaxX is posC2 (the lifeline
    # plus 5 a level of the column's deepest bar) plus the loop's width;
    # right to left, getMinX is the lifeline less the loop's width, less 5
    # when a bar is open before the message, and getMaxX is posC2.
    def note_min_x(ctx : Context) : Float64
      c = ctx.column(@message.from).centre
      leftward? ? c - width(ctx) - shifts(ctx)[1] : c
    end

    def note_max_x(ctx : Context) : Float64
      c = ctx.column(@message.from).centre
      c2 = c + ActivationGeometry::BAR_NESTING * ActivationGeometry.max_depth(ctx, @message.from)
      leftward? ? c2 : c2 + width(ctx)
    end

    def extent(ctx : Context) : {Float64, Float64}?
      c = ctx.column(@message.from).centre
      leftward? ? {c - width(ctx) - shifts(ctx)[1], c} : {c, c + shifts(ctx)[2] + width(ctx)}
    end

    # Any end other than a plain `->` / `<-`: 1.2026.8's own arithmetic,
    # ported at level 0 (A5a).
    def decorated? : Bool
      d1, d2 = ArrowEnd.sender_receiver(@message.arrow)
      !d1.plain? || !d2.full_normal? || d2.circle
    end

    # The depth at this message before its own activations: the Java's
    # `levelIgnore` (EventsHistoryMode.IGNORE_FUTURE_ACTIVATE).
    def level(ctx : Context) : Int32
      id = @message.from
      ActivationGeometry.depth(ctx, id, @index) - ActivationGeometry.own_activations(ctx, id, @index)
    end

    def drawn(layout : Layout) : SelfDraw
      ctx = layout.context
      c = ctx.column(@message.from).x
      top = layout.cy(@top)
      y = top + label_height(ctx) + MessageTile::CONTACT
      low = y + LOOP_DROP
      start, loop, _, ret = shifts(ctx)
      if leftward?
        far = c - LOOP_WIDTH - loop
        tip, back = c - 2 - ret, -1.0
        legs = [{far, y, c - 1 - start, y}, {far, y, far, low}, {far, low, tip, low}]
        label_x = c - width(ctx) + MessageTile::LABEL_X - loop
      else
        far = c + loop + LOOP_WIDTH
        tip, back = c + 1 + ret, 1.0
        legs = [{c + start, y, far, y}, {far, y, far, low}, {tip, low, far, low}]
        label_x = c + loop + MessageTile::LABEL_X
      end
      head = [{tip + 10 * back, low - 4}, {tip, low}, {tip + 10 * back, low + 4}, {tip + 6 * back, low}]
      head.pop if MessageTile.strict?(ctx)
      circles = [] of Mark
      marks = [Mark.new(MarkKind::Head, head)]
      d1, d2 = ArrowEnd.sender_receiver(@message.arrow)
      if decorated?
        # The Java's area, recovered from the loop the bar hooks place for
        # a plain arrow (each equal to 1.2026.8): its origin is the far
        # leg less 42, its outgoing leg starts `start - loop` from there and
        # its return leg ends `1 + ret - loop` from there, on either side;
        # the level is the depth before the message's own activations
        # (`CommunicationTileSelf.java:129-157`).
        origin = leftward? ? c - loop : c + loop
        legs, circles, marks = ArrowEnds.self_loop(origin, y, low, leftward?, d1, d2, MessageTile.strict?(ctx),
          x1: start - loop, x2: 1.0 + ret - loop, level: level(ctx))
      end
      runs = label(ctx).try(&.runs(ctx, label_x, top + MessageTile::LABEL_TOP, MessageTile.line_align(ctx))) || [] of TextRun | LabelRule
      box = label(ctx).try(&.box(ctx, label_x, top + MessageTile::LABEL_TOP))
      SelfDraw.new(@message, index, legs, circles, marks, @message.arrow.style.dotted?, runs, box)
    end

    # The three legs, the head, the label (T21's order).
    # Hidden: its space kept and nothing drawn (08 A5c;
    # `ComponentRoseSelfArrow.java:71-73`).
    def draw(layout : Layout, sink : DL::Sink) : Nil
      return if @message.arrow.hidden?
      Draw.self_message(sink.body, drawn(layout), layout.paints)
    end
  end

  # A self-message as drawn, on the canvas: its three legs as {x1, y1,
  # x2, y2}, its circles (drawn before the legs) and its heads (after),
  # the style, the label.
  class SelfDraw
    getter message : Message
    # The index of the element drawn, where its `ArrowColor` is read
    # (`Paints#arrow`).
    getter index : Int32
    getter legs : Array({Float64, Float64, Float64, Float64})
    getter circles : Array(Mark)
    getter marks : Array(Mark)
    getter? dotted : Bool
    getter labels : Array(TextRun | LabelRule)
    getter label_box : Rect?

    def initialize(@message, @index, @legs, @circles, @marks, @dotted, @labels, @label_box = nil)
    end

    # The label's texts, without its table's rules (11 S23).
    def texts : Array(TextRun)
      @labels.compact_map(&.as?(TextRun))
    end

    # The message's own arrow colour, or nil for the skin's (08 A5b).
    def colour : String?
      MessageTile.colour(@message)
    end
  end

  class Layout
    # Every self-message as drawn, in order.
    def self_messages : Array(SelfDraw)
      all_tiles.compact_map(&.as?(SelfMessageTile)).map(&.drawn(self))
    end
  end

  module Draw
    # A self-message's legs take the arrow's colour and thickness but
    # never `ArrowStyle`'s dash (measured 2026-10-11), nor a tag's (07 T146).
    def self.self_message(l : Prims, m : SelfDraw, p : Paints) : Nil
      tag = p.tag(m.message, m.index)
      ap = p.arrow(m.colour, m.index, tag)
      marks(l, m.circles, ap)
      m.legs.each { |x1, y1, x2, y2| l << DL::Line.new(x1, y1, x2, y2, m.dotted? ? ap.leg_dotted : ap.leg) }
      marks(l, m.marks, ap)
      m.label_box.try { |b| label_box(l, b) }
      m.labels.each { |label| label(l, label, p.arrow_font(tag), p) }
    end
  end
end
