module PlantUML::Render
  # A message between two different columns (A5, A6): plan 318 slice 1
  # draws it either way, solid or dotted, with a plain head and a label
  # of any lines (`MessageLabel`). Anything else about a message is refused here, by
  # name, until the slice that draws it lifts the refusal.
  class MessageTile < Tile
    # Hooks for what slice 3 adds to a message (plan 318: bars, create
    # and destroy). Each is empty or off by default, which is slice 2's
    # drawing, so a later slice registers rather than edits this file.
    #
    # - END_HOOKS: the x shift of the arrow's end at a participant (to a
    #   bar's edge, A5's arrow x), given whether that end is the arrow's
    #   left one; the shifts are summed.
    # - GAP_HOOKS: added to A5's W (the 5 an active end takes).
    # - ROW_HOOKS: a least tile height (a create row: max(lh + 14, the
    #   created head's height)); the largest wins.
    # - accepts_activation: whether `++ -- ** !!` on a message is drawn;
    #   false refuses it by name.
    alias EndHook = Context, MessageTile, String, Bool -> Float64
    alias GapHook = Context, MessageTile -> Float64
    alias RowHook = Context, MessageTile -> Float64?
    END_HOOKS = [] of EndHook
    GAP_HOOKS = [] of GapHook
    ROW_HOOKS = [] of RowHook
    class_property? accepts_activation = false
    # The bottom of the row a note against this message makes, on the
    # body, when that row is taller than the message (A13c): a `!!` on the
    # message cuts the lifeline there. Set by the row before it places
    # the message.
    property cut_floor : Float64? = nil

    ARROW_PADDING_X = 24.0 # A5: label padding 7 + 7, plus arrowDeltaX 10
    TILE_EXTRA      = 14.0 # A5: a message tile is lh + 14 (T5, T6)
    CONTACT         =  6.0 # A5: the arrow is lh + 6 below the tile's top (T3)
    LABEL_TOP       =  4.0 # A5: the label's first line starts 4 below the tile's top
    LABEL_X         =  7.0 # A6: the label's left edge, from the arrow's left end
    LABEL_LEFTWARD  = 10.0 # A6: and 10 more when the arrow points left
    BELOW_CONTACT   =  4.0 # T54: a below-arrow label's arrow, from the tile's top
    BELOW_GAP       =  1.0 # T54: from that arrow to the label's top

    getter message : Message

    def initialize(@message, index)
      super(@message, index)
    end

    # The sender and the target. The parser's `from` and `to` are the
    # names written left and right of the arrow, whichever way it points,
    # so `A <- B` is sent by B (measured 2026-10-04: drawn exactly as
    # `B -> A`).
    def ends : {String, String}
      @message.arrow.direction.right_to_left? ? {@message.to, @message.from} : {@message.from, @message.to}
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
      base = label_height(ctx) + TILE_EXTRA + drops(ctx).sum
      ([base] + ROW_HOOKS.compact_map(&.call(ctx, self))).max
    end

    # A5d: how far a slanted arrow's left and right ends drop on the picture
    # (`ArrowEnds.drops`); none for a level arrow, or an edge message (whose
    # grammar takes no `(N)`).
    def drops(ctx : Context) : {Float64, Float64}
      n = @message.arrow.inclination
      return {0.0, 0.0} if n == 0 || is_a?(ExoMessageTile)
      sender, target = ends
      d1, d2 = drawn_ends(ctx.column(sender).index.to_f, ctx.column(target).index.to_f)
      ArrowEnds.drops(d1, d2, n)
    end

    def contact(ctx : Context) : Float64
      below?(ctx) ? BELOW_CONTACT : label_height(ctx) + CONTACT
    end

    # The columns the arrow spans, as indices, low first.
    def span(ctx : Context) : {Int32, Int32}
      a, b = ends.map { |id| ctx.column(id).index }
      { {a, b}.min, {a, b}.max }
    end

    # The arrow's preferred width, the label's plus 24: A5's W before any
    # bar adds to it (1.2026.8's `getPreferredDimension().getWidth()`).
    def component_width(ctx : Context) : Float64
      (label(ctx).try(&.width(ctx)) || 0.0) + ARROW_PADDING_X
    end

    # A5's W, the label's width plus 24, holds the two lifelines apart.
    def constrain(ctx : Context, x : XSolver) : Nil
      a, b = ends.map { |id| ctx.column(id).index }
      w = component_width(ctx) + GAP_HOOKS.sum(&.call(ctx, self))
      lo, hi = {a, b}.min, {a, b}.max
      x.at_least(hi, XSolver::Anchor::Centre, lo, XSolver::Anchor::Centre, w)
    end

    # The arrow as drawn, on the canvas: its y, the shaft's x span, what
    # is drawn at its ends, and the label. A5a: the ends are ported from
    # 1.2026.8's `ComponentRoseArrow` (`ArrowEnds.between`), with the
    # arrow's left end as its origin and the distance to its right end as
    # its width. For a plain `->` that is T3: the shaft from the source
    # lifeline to 6 short of the target's, the tip 2 short; right to left
    # (`B -> A : back`, 2026-10-04), the tip 1 past the target and the
    # shaft from 5 past it to 1 short of the source.
    def drawn(layout : Layout) : MessageDraw
      ctx = layout.context
      sender, target = ends
      s0, t0 = end_x(layout, sender), end_x(layout, target)
      s = s0 + END_HOOKS.sum(&.call(ctx, self, sender, s0 < t0))
      t = t0 + END_HOOKS.sum(&.call(ctx, self, target, t0 < s0))
      top = layout.cy(@top)
      below = below?(ctx)
      y = top + contact(ctx)
      d1, d2 = drawn_ends(s, t)
      x0, x1 = {s, t}.min, {s, t}.max
      left, right = s <= t ? {sender, target} : {target, sender}
      x0 += edge_circle_inset(left, d1)
      x1 -= edge_circle_inset(right, d2)
      drops = drops(ctx)
      shaft, marks = ArrowEnds.between(x0, x1 - x0, y, d1, d2, MessageTile.strict?(ctx), drops)
      label_top = below ? y + BELOW_GAP : top + LABEL_TOP
      runs, box = label_runs(ctx, label_top, label_ends(layout, s, t), ArrowEnds.direction(d1, d2))
      MessageDraw.new(@message, index, y, shaft, marks, @message.arrow.style.dotted?, runs, box, MessageTile.line(shaft, x0, x1, y, drops), y + drops[1])
    end

    # A5d's shaft: from the level end to the dropped one, the left drop
    # first (`ComponentRoseArrow.java:157-162`): to the left end itself, or
    # to the right head's tip.
    def self.line(shaft : {Float64, Float64}, x0 : Float64, x1 : Float64, y : Float64, drops : {Float64, Float64}) : {Float64, Float64, Float64, Float64}
      inc1, inc2 = drops
      if inc1 != 0.0
        {shaft[1], y, x0, y + inc1}
      elsif inc2 != 0.0
        {shaft[0], y, x1 - 2, y + inc2}
      else
        {shaft[0], y, shaft[1], y}
      end
    end

    # A5e: the k-th extra receiver of a multicast gets the arrow again, with
    # no label, this far below the message's own for each k
    # (`CommunicationTile.drawMulticast`).
    MULTICAST_STEP = 2.0

    # A5e: one more arrow for each `& X` receiver, in the order written,
    # from the sender's lifeline to the receiver's. Neither end moves to a
    # bar's edge: the Java reads both lifelines' `getPosC` with no level.
    def multicast_drawn(layout : Layout) : Array(MessageDraw)
      return [] of MessageDraw if @message.multicast.empty?
      y = drawn(layout).y
      s = end_x(layout, ends[0])
      @message.multicast.map_with_index(1) do |id, k|
        extra(layout.context, s, end_x(layout, id), y + MULTICAST_STEP * k)
      end
    end

    # The message's arrow between `s` and `t` at `y`, with no label: its
    # ends turned round when the receiver is left of the sender, and its
    # drops read off those ends (A5d). `turn` false leaves each end's
    # dressing unturned at its dropped tip, for `ink_bottom`.
    private def extra(ctx : Context, s : Float64, t : Float64, y : Float64, turn = true) : MessageDraw
      d1, d2 = drawn_ends(s, t)
      x0, x1 = {s, t}.min, {s, t}.max
      n = @message.arrow.inclination
      drops = n == 0 ? {0.0, 0.0} : ArrowEnds.drops(d1, d2, n)
      shaft, marks = ArrowEnds.between(x0, x1 - x0, y, d1, d2, MessageTile.strict?(ctx), drops, turn)
      MessageDraw.new(@message, index, y, shaft, marks, @message.arrow.style.dotted?, [] of TextRun | LabelRule, nil, MessageTile.line(shaft, x0, x1, y, drops), y + drops[1])
    end

    # A5e: the lowest body y the extra arrows draw at, as 1.2026.8's
    # `LimitFinder` reads each shape when `PlayingSpace` sizes the body: a
    # line's ends as drawn, and a filled head's points before they are
    # turned, since `UPolygon.rotate` keeps the bounds the polygon had.
    # Java also counts a circle, at its centre + 3, which is always above
    # the head beside it. Nil when nothing is drawn.
    def ink_bottom(ctx : Context) : Float64?
      return nil if @message.multicast.empty? || @message.arrow.hidden?
      y = @top + contact(ctx)
      s = ctx.column(ends[0]).centre
      @message.multicast.each_with_index(1).max_of do |id, k|
        t = ctx.column(id).centre
        yk = y + MULTICAST_STEP * k
        drawn, level = extra(ctx, s, t, yk), extra(ctx, s, t, yk, turn: false)
        lows = drawn.marks.zip(level.marks).compact_map do |mk, flat|
          case mk.kind
          when .head?          then flat.points.max_of(&.[1])
          when .barb?, .cross? then mk.points.max_of(&.[1])
          end
        end
        (lows + [drawn.line[1], drawn.line[3]]).max
      end
    end

    # The ends as drawn, left then right: the sender's and the receiver's,
    # swapped when the sender is right of the receiver
    # (`CommunicationTile.java:153-160`).
    def drawn_ends(s : Float64, t : Float64) : {ArrowEnd, ArrowEnd}
      a, b = ArrowEnd.sender_receiver(@message.arrow)
      s <= t ? {a, b} : {b, a}
    end

    # How far the end at participant `id` moves in for a circle there;
    # only an edge message's edge end does (`ExoMessageTile`).
    def edge_circle_inset(id : String, d : ArrowEnd) : Float64
      0.0
    end

    # The two x a label is aligned between (A6): the arrow's ends, for a
    # message between two lifelines.
    def label_ends(layout : Layout, s : Float64, t : Float64) : {Float64, Float64}
      {s, t}
    end

    # Where an end of the arrow is on the canvas: a column's lifeline.
    def end_x(layout : Layout, id : String) : Float64
      layout.context.column(id).x
    end

    # `skinparam responseMessageBelowArrow true` puts the label under
    # the arrow, only for an arrow WRITTEN right to left (`A <-- B`, not
    # `B --> A`): the arrow 4 below the tile's top and the label's top 1
    # below the arrow; the tile keeps its height (T54; measured
    # 2026-10-05: arrow 87.7739 in a tile from 83.7739, baseline 102.6709).
    def below?(ctx : Context) : Bool
      ctx.skinparam("responsemessagebelowarrow").try(&.strip.downcase) == "true" && @message.arrow.direction.right_to_left?
    end

    # A6: where the label starts, by `skinparam sequenceMessageAlign`, x1
    # and x2 being the two ends' lifelines (or borders), lw the label's
    # width. Measured 2026-10-05 on `A -> C : x` and `C -> A : y`:
    # - left (the default): x1 + 7, and 10 more when the arrow's left end
    #   has any head, a cross included (A5a: `x->` is labelled as `<->`);
    # - right: x2 - 7 - lw, and 10 less when only its right end has one;
    # - center: (x1 + x2 - lw) / 2;
    # - direction: left for a rightward arrow, right for a leftward one,
    #   center for both ways (`Rose.java:321-336`); reversedirection the
    #   mirror, "rightward" being `ArrowEnds.direction`, read off the
    #   heads. Either places the BLOCK by the side it resolves to and
    #   keeps its lines left-aligned inside it, where an
    #   explicit right or center aligns the lines too (burl-ff S2-2,
    #   measured 2026-10-05: `direction`, `C -> A : two\nlonger line`,
    #   `two` at 38.473 with the block's left edge, not right-aligned).
    private def label_runs(ctx : Context, top : Float64, ends : {Float64, Float64}, dir : Symbol) : {Array(TextRun | LabelRule), Rect?}
      return {[] of TextRun | LabelRule, nil} unless l = label(ctx)
      x1, x2 = ends.min, ends.max
      lw = l.width(ctx)
      x = case align(ctx, dir)
          when "right"  then x2 - LABEL_X - lw - (dir == :right ? LABEL_LEFTWARD : 0.0)
          when "center" then (x1 + x2 - lw) / 2
          else               x1 + LABEL_X + (dir == :right ? 0.0 : LABEL_LEFTWARD)
          end
      {l.runs(ctx, x, top, MessageTile.line_align(ctx)), l.box(ctx, x, top)}
    end

    # How the lines sit in the label's block: right or center only when
    # asked for by name. A self-message, whose block does not move,
    # aligns its lines by this too (`A -> A : two\nlines` under center:
    # `two` 2.7625 right of `lines`, measured 2026-10-05).
    def self.line_align(ctx : Context) : String
      v = (ctx.skinparam("sequencemessagealignment") || TextAlignment.default(ctx) || "left").strip.downcase
      v.in?("right", "center") ? v : "left"
    end

    private def align(ctx : Context, dir : Symbol) : String
      v = (ctx.skinparam("sequencemessagealignment") || TextAlignment.default(ctx) || "left").strip.downcase
      case v
      when "left", "right", "center" then v
      when "direction"               then {right: "left", left: "right", both: "center"}[dir]? || "center"
      when "reversedirection"        then {right: "right", left: "left", both: "center"}[dir]? || "center"
      else
        raise Refused.new("skinparam sequenceMessageAlign #{v}", @message.line_number)
      end
    end

    # In the body, after the heads and footboxes: the head polygon, the
    # shaft, the label (T1 p02's order).
    # A hidden message is laid out as any other and draws nothing, label
    # included (08 A5c, T155; `ComponentRoseArrow.java:86-87`).
    # A multicast's extra arrows go first, as `drawU` draws them (A5e).
    def draw(layout : Layout, sink : DL::Sink) : Nil
      return if @message.arrow.hidden?
      multicast_drawn(layout).each { |m| Draw.message(sink.body, m, layout.paints) }
      Draw.message(sink.body, drawn(layout), layout.paints)
    end

    # What no slice draws yet of any message, self and edge ones included.
    def self.check(m : Message) : Nil
      line = m.line_number
      raise Refused.new("an activation on a message", line) if (m.activation || m.activates? || m.deactivates? || m.creates? || m.destroys?) && !accepts_activation?
      raise Refused.new("a message's link", line) if m.url
      label(m.label, line)
    end

    # A message's own colour (08 A5b): the last `#` token of its bracket
    # (`withColor` per token, `CommandArrow.java:482-499`), parsed as the
    # skin parses a colour; nil when it has none. `dashed`, `dotted` and
    # `bold` are not colours: the parser reads the first two into the line
    # style, and the third changes nothing. A return's own `#c` beats the
    # colour of the arrow it reuses (`CommandReturn.java:121-123`).
    def self.colour(m : Message) : String?
      token = (m.arrow.color || "").split(',').reverse!.find(&.strip.starts_with?('#'))
      token.try { |t| Colour.parse(t, "an arrow colour", m.line_number) }
    end

    def self.label(label : String?, line : Int32) : Nil
      return unless label
      # Each `\n` line on its own, so `//` either side of one is not a pair:
      # the subset of formal-spec 11 is drawn, and the rest is refused by
      # the names `Creole.pieces` gives it.
      Creole.label_lines(label).each do |l|
        next LabelTable.cells(l, MessageLabel::SIZE, line) if LabelTable.row?(l)
        Creole.pieces(l, MessageLabel::SIZE, "label", line, icons: true, underline: true, tilde: true, stars: true, unicode: true, links: true, plain_chars: true, backslashes: true)
      end
      raise Refused.new("creole strike-through, a heading or a separator in a label", line) if DiagramChecks.creole_marks?(label, DiagramChecks::LineMarks::Block)
    end
  end

  # One message as drawn, on the canvas.
  class MessageDraw
    getter message : Message
    # The index of the element drawn (the message, or the return it was
    # made from), where its `ArrowColor` is read (`Paints#arrow`).
    getter index : Int32
    getter y : Float64
    getter shaft : {Float64, Float64}
    # What is drawn at the ends, in the oracle's order (A5a).
    getter marks : Array(Mark)
    getter? dotted : Bool
    getter labels : Array(TextRun | LabelRule)
    # The invisible rect a padded label draws (`MessageLabel#box`).
    getter label_box : Rect?
    # The shaft as drawn, {x1, y1, x2, y2}: level at `y` along `shaft`,
    # unless the arrow is slanted (A5d).
    getter line : {Float64, Float64, Float64, Float64}
    # Where both lifelines step their bars: `y`, or a slanted arrow's
    # `y + inc2` (A5d, `CommunicationTile.onGaugeResolved`).
    getter step_y : Float64

    def initialize(@message, @index, @y, @shaft, @marks, @dotted, @labels, @label_box = nil,
                   line : {Float64, Float64, Float64, Float64}? = nil, step_y : Float64? = nil)
      @line = line || {@shaft[0], @y, @shaft[1], @y}
      @step_y = step_y || @y
    end

    # The label's texts, without its table's rules (11 S23).
    def texts : Array(TextRun)
      @labels.compact_map(&.as?(TextRun))
    end

    # The receiver's filled head's points, tip second, if it has one.
    def head : Array({Float64, Float64})
      @marks.reverse_each.find!(&.kind.head?).points
    end

    def tip_x : Float64
      head[1][0]
    end

    # The message's own arrow colour, or nil for the skin's (08 A5b).
    def colour : String?
      MessageTile.colour(@message)
    end
  end

  class Layout
    # Every message between two columns as drawn, in order.
    def messages : Array(MessageDraw)
      all_tiles.compact_map(&.as?(MessageTile)).map(&.drawn(self))
    end
  end

  # A message is one of three tiles: to itself (`self_message.cr`), to a
  # diagram edge (`exo_message.cr`), or between two columns (this file).
  Tiles.register(Message) do |el, index, ctx|
    m = el.as(Message)
    MessageTile.check(m)
    MessageTile.check_tag(m, index, ctx)
    tile = message_tile(m, index)
    MessageTile.check_receivers(m, ctx) if tile.is_a?(MessageTile)
    m.parallel? ? ParallelRow.join(ctx, tile, m.line_number) : tile
  end

  class MessageTile
    # A message's `<<S>>` draws no text of its own, and with no
    # `arrow<<S>>Color` key it draws as without it, byte for byte; with one
    # it is drawn by `ArrowTag` (07 T146). (On a message to the diagram's
    # edge the jar rejects it as a syntax error, and so does the parser.)
    # A tag is measured on `->`, `-->`, `->>`, `->x`, `<->`, self,
    # multicast, parallel and slanted messages; on a circle end, a half
    # head, or a cross under `line.bold` it is refused by name.
    def self.check_tag(m : Message, index : Int32, ctx : Context) : Nil
      return unless st = m.stereotype
      line = m.line_number
      return unless tag = ArrowTag.for(ctx.diagram, st, index)
      a = m.arrow
      heads = {a.left_head, a.right_head}
      raise Refused.new("a message tag on an arrow with a circle end", line) if a.left_circle? || a.right_circle? || heads.any?(&.circle?)
      raise Refused.new("a message tag on a half arrowhead", line) if heads.any? { |h| h.half_top? || h.half_bottom? || h.thin_half_top? || h.thin_half_bottom? }
      raise Refused.new("a message tag's line.bold on an arrow with a cross end", line) if tag.bold && heads.any?(&.cross?)
    end

    # Under `hide unlinked`, a multicast receiver that no other event names
    # has no column, and 1.2026.8 throws a NullPointerException in
    # `drawMulticast` (`LivingSpaces.get` returns null; 08 A5e). A
    # self-message's tile never reads its receivers, so it is not checked.
    def self.check_receivers(m : Message, ctx : Context) : Nil
      return if m.multicast.all? { |id| ctx.columns.any?(&.participant.id.==(id)) }
      raise Refused.new("a multicast to a participant that hide unlinked leaves out, which crashes the reference implementation", m.line_number)
    end
  end

  def self.message_tile(m : Message, index : Int32) : Tile
    if m.from == m.to
      SelfMessageTile.new(m, index)
    elsif {m.from, m.to}.any? { |e| e.starts_with?('[') || e.starts_with?(']') }
      ExoMessageTile.new(m, index)
    else
      MessageTile.new(m, index)
    end
  end
end
