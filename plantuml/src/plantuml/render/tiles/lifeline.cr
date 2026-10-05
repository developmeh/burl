module PlantUML::Render
  # Plan 318 slice 3: activation bars, create and destroy, over the
  # activation fold (04) and through the hooks slice 2 left in
  # `MessageTile`, `Column` and `Svg`.

  # The activation fold over the diagram, once per layout: which message
  # every life event attaches to, and every bar.
  class Context
    @activation : ActivationFold::Result?

    def activation : ActivationFold::Result
      @activation ||= ActivationFold.fold(diagram.elements)
    end
  end

  # An `activate`/`deactivate`/`create`/`destroy` line, or a bare
  # `deactivate` (A10, `LifeEventTile.java:64-72`): no height of its own,
  # so a bar it opens or closes while detached from a message steps at its
  # tile's top, and a free `activate` before any message opens its bar at
  # the top of the first tile (T19: 52.068). What a `create` or `destroy`
  # does is the hooks' business, on the message it attaches to.
  class LifeEventTile < Tile
    def height(ctx : Context) : Float64
      0.0
    end
  end

  # One bar as drawn, on the canvas.
  record DrawnBar, participant : String, column : Int32, rect : Rect, level : Int32

  # One destroy cross as drawn: its centre on the canvas.
  record DrawnCross, participant : String, column : Int32, x : Float64, y : Float64

  module ActivationGeometry
    BAR_WIDTH   = 10.0 # §8.15 bar_width (`ComponentRoseActiveLine.java:113-116`)
    BAR_NESTING =  5.0 # §8.15 bar_nesting: each level 5 right (T17, T20)
    # A bar closed by a `deactivate` attached to the message that opened
    # it ends 5 below that message's tile (T64, T65: 13 below the arrow).
    SAME_STEP_EXTRA = 5.0
    CROSS_HALF      = 9.0 # §8.15 destroy_size 18 (`ComponentRoseDestroy.java:57`)

    def self.tiles(layout : Layout) : Hash(Int32, Tile)
      map = {} of Int32 => Tile
      layout.all_tiles.each { |t| map[t.index] = t }
      map
    end

    # Every participant's bars, in column order and, within a column, in
    # the order they open, which is the order the oracle draws them
    # (measured 2026-10-05: the outer bar's `<g>` before the inner's).
    def self.bars(layout : Layout) : Array(DrawnBar)
      ctx = layout.context
      tiles = tiles(layout)
      found = [] of DrawnBar
      layout.columns.each do |col|
        ctx.activation.bars(col.participant.id).each do |b|
          if r = bar_rect(layout, ctx, tiles, col, b)
            found << DrawnBar.new(col.participant.id, col.index, r, b.level)
          end
        end
      end
      found
    end

    private def self.bar_rect(layout : Layout, ctx : Context, tiles : Hash(Int32, Tile), col : Column,
                              b : ActivationFold::Bar) : Rect?
      y1 = step(layout, tiles, b.from || b.opening.raised, opening: true)
      # A bar still open runs to the body's bottom, past a destroy's cut of
      # the lifeline (both oracles; burl-ff's fuzz, 2026-10-05).
      y2 = (to = b.to) ? step(layout, tiles, to, opening: false) : col.body_bottom
      if to && y2 < y1 + 0.0005
        # A close at or above the open: a destroy draws neither bar nor
        # cross (T50); a deactivate draws the bar 13 tall, to the closing
        # tile's bottom + 5 (T64, T65; and T66, where the close is a
        # self-message's first leg, above the return leg it opened at).
        return nil if b.closing.try(&.action.destroy?)
        tile = tiles[to]
        y2 = layout.cy(tile.top) + tile.height(ctx) + SAME_STEP_EXTRA
      end
      x = col.x + BAR_NESTING * (b.level - 1) - BAR_WIDTH / 2
      Rect.new(x, y1, BAR_WIDTH, y2 - y1)
    end

    # A step's y on the canvas: a message's arrow; a self-message's return
    # leg for a bar it opens and its first leg for one it closes (A10,
    # T17, T66, T67); or a detached life event's tile top.
    private def self.step(layout : Layout, tiles : Hash(Int32, Tile), index : Int32, *, opening : Bool) : Float64
      tile = tiles[index]? || raise Refused.new("an activation step with no tile (element #{index + 1})")
      case tile
      when MessageTile     then tile.drawn(layout).y
      when SelfMessageTile then tile.drawn(layout).legs[opening ? 2 : 0][1]
      else                      layout.cy(tile.top)
      end
    end

    # Every destroy cross: at the arrow of the message the destroy
    # attaches to (§8.11, T49, T69), except one that
    # closes a bar opened on that same message, which the oracle drops
    # with its bar (T50; Paul, 2026-10-04: "Match PlantUML, as a rule").
    # One cross per message destroys attach to: two on one message draw one
    # (T75), on two messages two (T77, 1.2026.8; 1.2026.3 draws only the
    # second). Each is centred on the innermost bar at its message:
    # C + 5 (d - 1) at depth d, the lifeline at depth 0 or 1 (T49, T69)
    # and 5 right at depth 2, where the outer bar runs on (T72).
    def self.crosses(layout : Layout) : Array(DrawnCross)
      ctx = layout.context
      tiles = tiles(layout)
      found = [] of DrawnCross
      layout.columns.each do |col|
        id = col.participant.id
        dropped = ctx.activation.bars(id).compact_map do |b|
          b.closing if b.from && b.from == b.to && b.closing.try(&.action.destroy?)
        end
        seen = Set(Int32).new
        ctx.activation.events.each do |e|
          next unless e.participant == id && e.action.destroy? && (at = e.attached_to)
          next if dropped.includes?(e) || !seen.add?(at)
          tile = tiles[at]?.as?(MessageTile) || raise Refused.new("a destroy on an element this slice does not draw (element #{at + 1})")
          x = col.x + BAR_NESTING * {depth(ctx, id, at) - 1, 0}.max
          found << DrawnCross.new(id, col.index, x, tile.drawn(layout).y)
        end
      end
      found
    end

    def self.first_destroy(ctx : Context, id : String) : ActivationFold::Event?
      ctx.activation.events.find { |e| e.participant == id && e.action.destroy? }
    end

    def self.depth(ctx : Context, id : String, index : Int32) : Int32
      ctx.activation.depth(id, index)
    end

    # The activations attached to element `index` itself: its `++`, and an
    # `activate` straight after it, both of which 04's depth counts at it.
    def self.own_activations(ctx : Context, id : String, index : Int32) : Int32
      ctx.activation.events.count { |e| e.participant == id && e.attached_to == index && e.action.activate? }
    end

    # The deepest bar a participant reaches anywhere: §8.2's maxDepth. A bar
    # T50 drops with its cross still counts (T78: 123 wide, not 118).
    def self.max_depth(ctx : Context, id : String) : Int32
      ctx.activation.bars(id).max_of?(&.level) || 0
    end

    # Whether this message creates `id` (§8.11: `create X` then a message
    # to X, or `**`).
    def self.creates?(ctx : Context, tile : MessageTile, id : String) : Bool
      ctx.activation.creations[tile.index]? == id
    end
  end

  # What slice 3 does not lay out, refused by name before any tile is
  # built: a bar met by a found or lost message (their arrows take no end
  # hook, and nothing is measured); a self-message at a bar in any shape
  # not measured -- right to left, or with `--`, `**` or `!!`, or with a
  # `deactivate` it did not open the bar for (that loop's return leg is
  # at C, not the T17 rule's C + 6; measured 2026-10-05), or a create or
  # destroy attached; a destroy with no message to attach to (an 18-tall
  # tile, unmeasured under teoz); and a leftward create activated on its
  # own message (only the rightward one is measured, T68). A created head
  # of any kind but a plain participant is unmeasured too (slice 6 drew
  # the glyphs and stacks at the top only), refused as "a created <kind>
  # participant".
  module ActivationChecks
    # T17, T20, T66, T67 and the 2026-10-05 probe of a plain self-message
    # at a bar are what the loop hook draws; anything else is refused.
    private def self.self_message_check(ctx : Context, el : Message, i : Int32, attached : Array(ActivationFold::Event)) : Nil
      act = ctx.activation
      involved = el.activation || act.depth(el.from, i) > 0 || !attached.empty?
      if el.arrow.direction.right_to_left?
        prev = ctx.column(el.from).index - 1
        near = prev >= 0 && ActivationGeometry.max_depth(ctx, ctx.columns[prev].participant.id) > 0
        raise Refused.new("a leftward self-message at an activation bar", el.line_number) if involved || near
      elsif el.deactivates? || el.creates? || el.destroys? ||
            attached.any? { |e| e.action.create? || e.action.destroy? || (e.action.deactivate? && !el.activates?) }
        raise Refused.new("a self-message at an activation bar, a create or a destroy", el.line_number)
      end
    end

    def self.check(ctx : Context) : Nil
      newpage_check(ctx)
      event_checks(ctx)
      unmatched_check(ctx)
      colour_check(ctx)
      element_checks(ctx)
    end

    # Refused by name, where the oracles draw what no rule here explains
    # (burl-ff's fuzz, 2026-10-05): an activation of a participant after
    # its destroy (its reach is 0 in T74 and 5 in another shape), a
    # `deactivate` before any message (the bar after it starts at the first
    # arrow), and a `deactivate` on the message a `destroy` of the same
    # participant attaches to (no cross in either oracle).
    private def self.event_checks(ctx : Context) : Nil
      act = ctx.activation
      act.events.each do |e|
        line = ctx.diagram.elements[e.raised].line_number
        step = e.attached_to || e.raised
        if e.action.activate? && (d = ActivationGeometry.first_destroy(ctx, e.participant)) && step > (d.attached_to || d.raised)
          raise Refused.new("an activation after a destroy", line)
        end
        next unless e.action.deactivate?
        raise Refused.new("a deactivate before any message", line) if e.attachment.initial?
        if (at = e.attached_to) && act.events.any? { |x| x.participant == e.participant && x.action.destroy? && x.attached_to == at }
          raise Refused.new("a deactivate on the message a destroy attaches to", line)
        end
      end
    end

    # A `deactivate` (or `--`) of a participant with nothing active draws
    # nothing (T63), but an activation of that participant after it is
    # refused: the two oracles disagree on its bar (1.2026.8 drops one that
    # 1.2026.3 draws), and a self `++` bar after it adds nothing to its
    # column's reach in either (burl-ff's fuzz, 2026-10-05).
    private def self.unmatched_check(ctx : Context) : Nil
      open = Hash(String, Int32).new(0)
      unmatched = Set(String).new
      ctx.activation.events.each do |e|
        if e.action.activate?
          if unmatched.includes?(e.participant)
            raise Refused.new("an activation after a deactivate with nothing active", ctx.diagram.elements[e.raised].line_number)
          end
          open[e.participant] += 1
        elsif e.action.deactivate?
          if open[e.participant] == 0
            unmatched << e.participant
          else
            open[e.participant] -= 1
          end
        elsif e.action.destroy? && open[e.participant] > 0
          open[e.participant] -= 1
        end
      end
    end

    # Pages (slice 5) draw each page from its own layout and only the tiles
    # on it; bars, crosses and created heads are drawn from every page's
    # layout, so one on another page lands at the wrong y. Refused by name
    # until measured across a `newpage` (todo 330).
    private def self.newpage_check(ctx : Context) : Nil
      act = ctx.activation
      return if act.events.empty? && act.creations.empty?
      if page = ctx.diagram.elements.find(&.is_a?(Newpage))
        raise Refused.new("an activation, create or destroy in a diagram with newpage", page.line_number)
      end
    end

    # A bar's `#colour` (`++ #red`, `activate B #red`) is not drawn yet:
    # refused by name, not dropped.
    private def self.colour_check(ctx : Context) : Nil
      if coloured = ctx.activation.events.find(&.color)
        raise Refused.new("a coloured activation", ctx.diagram.elements[coloured.raised].line_number)
      end
    end

    private def self.element_checks(ctx : Context) : Nil
      act = ctx.activation
      ctx.diagram.elements.each_with_index do |el, i|
        case el
        when Message
          if (id = act.creations[i]?) && !(kind = ctx.column(id).participant.kind).participant?
            raise Refused.new("a created #{kind.to_s.downcase} participant", el.line_number)
          end
          edge = {el.from, el.to}.any? { |e| e.starts_with?('[') || e.starts_with?(']') }
          attached = act.events.select(&.attached_to.==(i))
          if edge
            ids = {el.from, el.to}.reject { |e| e.starts_with?('[') || e.starts_with?(']') }
            if el.activation || ids.any? { |p| act.depth(p, i) > 0 } || !attached.empty?
              raise Refused.new("a found or lost message at an activation bar, a create or a destroy", el.line_number)
            end
          elsif el.from == el.to
            self_message_check(ctx, el, i, attached)
          elsif act.creations[i]? == el.receiver && act.depth(el.receiver, i) > 0 &&
                ctx.column(el.receiver).index < ctx.column(el.receiver == el.to ? el.from : el.to).index
            raise Refused.new("a leftward create activated on its own message", el.line_number)
          end
        when Lifeline
          if el.action.destroy? && act.events.any? { |e| e.raised == i && e.action.destroy? && e.attached_to.nil? }
            raise Refused.new("a destroy with no message to attach to", el.line_number)
          end
        end
      end
    end
  end

  DiagramChecks::CONTEXT_CHECKS << ->(ctx : Context) { ActivationChecks.check(ctx) }

  # §8.7's table: an arrow's end at an active participant sits on the
  # edge of its innermost bar. With d that participant's depth at the
  # message (04's depth fold: the message's own activations counted, its
  # deactivations not): left to right, the source end at C + 5d and the
  # target end at C + 5(d - 2) when d > 0; right to left, the source end
  # at C - 5 (d = 1) or C + 5(d - 2) (d >= 2), the target end at C + 5d.
  # A created participant's arrow ends at its head's near edge instead of
  # its lifeline, half its head's width away (§8.11, T48), and its head
  # moves 5 left with an activation on the creating message (T68), which
  # the bar term above already gives.
  MessageTile::END_HOOKS << ->(ctx : Context, tile : MessageTile, id : String, left : Bool) do
    return 0.0 if tile.is_a?(ExoMessageTile)
    sender, target = tile.ends
    d = ActivationGeometry.depth(ctx, id, tile.index)
    rightward = (id == sender) == left
    dx = 0.0
    if id == target
      dx += rightward ? (d > 0 ? 5.0 * (d - 2) : 0.0) : 5.0 * d
      if ActivationGeometry.creates?(ctx, tile, id)
        half = ctx.column(id).width / 2
        dx += rightward ? -half : half
      end
    else
      dx += rightward ? 5.0 * d : (d == 1 ? -5.0 : (d >= 2 ? 5.0 * (d - 2) : 0.0))
    end
    dx
  end

  # A5's x constraint with bars: left to right, an active target takes 5
  # more; right to left, an active source takes 5 more and the target's
  # depth 5 a level. A create holds the head's near edge, half its width
  # off the lifeline, W from the source (T68: 21.473 + 49.584 + 11.424 +
  # 5 = 87.481, C's lifeline to the digit).
  MessageTile::GAP_HOOKS << ->(ctx : Context, tile : MessageTile) do
    return 0.0 if tile.is_a?(ExoMessageTile)
    sender, target = tile.ends
    i = tile.index
    ds = ActivationGeometry.depth(ctx, sender, i)
    dt = ActivationGeometry.depth(ctx, target, i)
    # On the page, not as written: `B -> A` runs right to left (T20).
    rightward = ctx.column(sender).index < ctx.column(target).index
    extra = rightward ? (dt > 0 ? 5.0 : 0.0) : (ds > 0 ? 5.0 : 0.0) + 5.0 * dt
    extra += ctx.column(target).width / 2 if ActivationGeometry.creates?(ctx, tile, target)
    extra
  end

  # §8.11 on the message's own row, the one hook called while tiles are
  # placed (A2), with the tile's top set and x solved:
  # - a creating message's row is at least the created head's height
  #   (T48: 34.068), its head drawn at the row's top (5 left with an
  #   activation, T68) and its lifeline starting there;
  # - a destroy attached to the message stops the lifeline at the bottom
  #   of the message's tile under 1.2026.8 (T49, T69, T50's cut; ruling I).
  # §8.5 with bars, left to right (T17, T20, T67, and a plain self-message
  # at depth 1 probed 2026-10-05; T66 too, its deactivate not counted):
  # the outgoing leg starts on the innermost bar's right edge before the
  # message, C + 5 d_before; the rest of the loop is drawn off C + 5 d,
  # with d the depth at the message, its own activations counted (far leg
  # + 42, return leg and tip + 1, label + 7); and the loop reaches from
  # C2 = C + 5 maxDepth (C pushed to 112.35 = 62.35 + 50 in the probe;
  # the canvas in T17, T20, T66, T67).
  SelfMessageTile::LOOP_HOOKS << ->(ctx : Context, tile : SelfMessageTile) do
    return {0.0, 0.0, 0.0} if tile.leftward?
    id, i = tile.message.from, tile.index
    d = ActivationGeometry.depth(ctx, id, i)
    before = d - ActivationGeometry.own_activations(ctx, id, i)
    {5.0 * before, 5.0 * d, 5.0 * ActivationGeometry.max_depth(ctx, id)}
  end

  MessageTile::ROW_HOOKS << ->(ctx : Context, tile : MessageTile) do
    return nil if tile.is_a?(ExoMessageTile)
    i = tile.index
    _, target = tile.ends
    least = nil.as(Float64?)
    base = tile.label_height(ctx) + MessageTile::TILE_EXTRA
    if ActivationGeometry.creates?(ctx, tile, target)
      col = ctx.column(target)
      least = col.head_pref
      shift = ActivationGeometry.depth(ctx, target, i) > 0 ? ActivationGeometry::BAR_NESTING : 0.0
      col.created_at = {col.left - shift, tile.top}
      col.lifeline_from = tile.top
    end
    bottom = tile.top + {base, least || 0.0}.max
    ctx.activation.events.each do |e|
      next unless e.action.destroy? && e.attached_to == i && ActivationGeometry.first_destroy(ctx, e.participant) == e
      ctx.column(e.participant).lifeline_to = bottom
    end
    least
  end

  MessageTile.accepts_activation = true

  module Svg
    # A bar in its own untitled `<g>`, after its column's lifeline, as the
    # oracle draws it (measured 2026-10-05).
    def self.bar(io : IO, r : Rect) : Nil
      io << %(<g><title/><rect fill="#FFFFFF" height="#{num(r.h)}" style="stroke:#181818;stroke-width:1;" )
      io << %(width="#{num(r.w)}" x="#{num(r.x)}" y="#{num(r.y)}"/></g>)
    end

    # A destroy cross: two width-2 `#A80036` strokes, falling then rising
    # (T49, T69's order).
    def self.cross(io : IO, x : Float64, y : Float64) : Nil
      h = ActivationGeometry::CROSS_HALF
      {% for pts in [{-1, -1, 1, 1}, {-1, 1, 1, -1}] %}
        io << %(<line style="stroke:#A80036;stroke-width:2;" x1="#{num(x + {{ pts[0] }} * h)}" x2="#{num(x + {{ pts[2] }} * h)}" )
        io << %(y1="#{num(y + {{ pts[1] }} * h)}" y2="#{num(y + {{ pts[3] }} * h)}"/>)
      {% end %}
    end

    # After each column's lifeline: its bars, then its crosses.
    DRAWERS << ->(layout : Layout, svg : SvgOut) do
      ActivationGeometry.bars(layout).each { |b| bar(svg.after_lifeline(b.column), b.rect) }
      ActivationGeometry.crosses(layout).each { |c| cross(svg.after_lifeline(c.column), c.x, c.y) }
      nil
    end
  end

  Tiles.register(Lifeline) do |el, index, _ctx|
    LifeEventTile.new(el, index)
  end

  Tiles.register(BareDeactivate) do |el, index, _ctx|
    LifeEventTile.new(el, index)
  end

  # `autoactivate on|off` draws nothing; the fold turns it into events.
  Tiles.register(Autoactivate) { |_el, _index, _ctx| nil }
end
