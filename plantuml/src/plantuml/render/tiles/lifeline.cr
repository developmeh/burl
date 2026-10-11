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

    # A `destroy` line cuts its participant's lifeline at its own tile's
    # top, under 1.2026.8: the bottom of the message it attaches to when it
    # follows that message directly (T49, T50, T69), and lower when another
    # tile comes between, such as another participant's free destroy (burl-ff's
    # fuzz, 2026-10-05: 18 lower). The first destroy only (T77).
    def place(ctx : Context, top : Float64) : Float64
      if (l = @element.as?(Lifeline)) && l.action.destroy? &&
         ActivationGeometry.first_destroy(ctx, l.target).try(&.raised) == @index
        ctx.column(l.target).lifeline_to = top
      end
      super
    end
  end

  # A `destroy` with no message to attach to (§8.11, `LifeEventTile.java:112-138`;
  # Paul, 2026-10-05: 1.2026.8's picture, which 1.2026.3 does not draw): a row
  # 18 tall with the cross centred 9 below its top on the lifeline at any
  # depth (fd3), the innermost bar closed and the lifeline stopped at its top
  # (d2a, d2b, fd1). Only a participant's first destroy cuts the lifeline.
  class FreeDestroyTile < LifeEventTile
    HEIGHT = 18.0

    getter participant : String

    def initialize(element : Element, index : Int32, @participant : String)
      super(element, index)
    end

    def height(ctx : Context) : Float64
      HEIGHT
    end

    # Its cross, in tile order: the oracle draws it with the tiles.
    def draw(layout : Layout, sink : DL::Sink) : Nil
      Draw.cross(sink.body, layout.context.column(@participant).x, layout.cy(@top) + ActivationGeometry::CROSS_HALF, layout.paints)
    end
  end

  # One bar as drawn, on the canvas: a whole bar, or one piece of a bar a
  # delay cuts (A10, T60), open at the end the delay cuts.
  # `colour` is the opening event's `#colour` as written (`++ #red`,
  # `activate B #red`), unresolved; nil when it has none.
  record DrawnBar, participant : String, column : Int32, rect : Rect, level : Int32,
    top_open : Bool = false, bottom_open : Bool = false, colour : String? = nil

  # One destroy cross as drawn: its centre on the canvas.
  # One destroy cross as drawn: its centre on the canvas; `free` for a
  # destroy with no message, which its own tile draws in tile order, as
  # 1.2026.8 does (after the last lifeline group, not after its own).
  record DrawnCross, participant : String, column : Int32, x : Float64, y : Float64, free : Bool = false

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
          # After a `deactivate` with nothing active standing alone, a
          # standalone `activate`'s bar starts at the next message involving
          # the participant, and there is none if none comes first (1.2026.8;
          # Paul, 2026-10-05; T76, probes u-a to u-f).
          start = nil.as(Int32?)
          if loose_start?(ctx, col.participant.id, b.opening)
            start = next_message(ctx, col.participant.id, b.opening.raised)
            next unless start && (b.to.nil? || b.to.not_nil! > start)
          end
          if r = bar_rect(layout, ctx, tiles, col, b, start)
            pieces(r, layout.lifeline_breaks).each do |piece, top_open, bottom_open|
              found << DrawnBar.new(col.participant.id, col.index, piece, b.level, top_open, bottom_open, b.opening.color)
            end
          end
        end
      end
      found
    end

    # A delay cuts a bar into pieces with open ends (A10, `LiveBoxesDrawer.java:105-121`;
    # T60): each lifeline break strictly inside the bar ends one piece at its
    # top and starts the next at its bottom.
    def self.pieces(r : Rect, breaks : Array({Float64, Float64})) : Array({Rect, Bool, Bool})
      eps = 0.0005
      top, bottom = r.y, r.bottom
      # A bar that starts at or inside a break starts after it, closed, as
      # an ordinary bar (D1 of burl-ff's delay review: `activate C` / `...`).
      breaks.each { |t, b| top = b if t <= top + eps && b > top + eps }
      cuts = breaks.select { |t, b| t > top + eps && b < bottom - eps }.sort_by!(&.[0])
      spans = [] of {Float64, Float64}
      cursor = top
      cuts.each do |t, b|
        spans << {cursor, t}
        cursor = b
      end
      spans << {cursor, bottom}
      # Two breaks in a row leave nothing between them to draw (D2).
      spans.select { |a, z| z - a > eps }.map do |a, z|
        {Rect.new(r.x, a, r.w, z - a), a > top + eps, z < bottom - eps}
      end
    end

    private def self.bar_rect(layout : Layout, ctx : Context, tiles : Hash(Int32, Tile), col : Column,
                              b : ActivationFold::Bar, start : Int32? = nil) : Rect?
      y1 = step(layout, tiles, start || b.from || b.opening.raised, opening: true)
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
        # ... and at least to the closing `deactivate` line's own tile, when
        # other tiles come between it and the message (1.2026.8, burl-ff's
        # fuzz, 2026-10-05: 26 tall past one free-destroy row, 44 past two).
        if (c = b.closing) && c.raised != to && (own = tiles[c.raised]?)
          y2 = {y2, layout.cy(own.top)}.max
        end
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
          next unless e.participant == id && e.action.destroy?
          next if dropped.includes?(e)
          if at = e.attached_to
            next unless seen.add?(at)
            x = col.x + BAR_NESTING * {depth(ctx, id, at) - 1, 0}.max
            # On a self-message the cross is on the return leg (probe s6b).
            y = case tile = tiles[at]?
                when MessageTile     then tile.drawn(layout).y
                when SelfMessageTile then tile.drawn(layout).legs[2][1]
                else                      raise Refused.new("a destroy on an element this slice does not draw (element #{at + 1})")
                end
            found << DrawnCross.new(id, col.index, x, y)
          elsif free = tiles[e.raised]?.as?(FreeDestroyTile)
            found << DrawnCross.new(id, col.index, col.x, layout.cy(free.top) + CROSS_HALF, free: true)
          end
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

    # The innermost bar's left edge, from the lifeline, at depth k: the
    # lifeline itself with no bar, then C - 5, C, C + 5 ... (§8.7).
    def self.left_edge(k : Int32) : Float64
      k == 0 ? 0.0 : 5.0 * (k - 2)
    end

    # The bars opened before element `index` that it closes: its
    # deactivations, less those that close a bar it opened itself (T66's
    # `++` then `deactivate` closes its own, and counts 0), and at most the
    # bars open before it: a `deactivate` with nothing active closes
    # nothing (T63; on a self-message, burl-ff's fuzz, 2026-10-05).
    def self.prior_closes(ctx : Context, id : String, index : Int32) : Int32
      own = own_activations(ctx, id, index)
      closes = ctx.activation.events.count { |e| e.participant == id && e.attached_to == index && e.action.deactivate? }
      (closes - own).clamp(0, depth(ctx, id, index) - own)
    end

    # A participant's activations less its deactivations, counted before
    # each of its events and never clamped: a `deactivate` with nothing
    # active takes the count below 0, and the next activation brings it back
    # to 0, not to 1 (both oracles; m5, m10 of burl-ff's fuzz). A destroy
    # closes a bar only when one is open.
    def self.unclamped_before(ctx : Context, id : String) : Hash(ActivationFold::Event, Int32)
      count = 0
      before = {} of ActivationFold::Event => Int32
      ctx.activation.events.each do |e|
        next unless e.participant == id
        before[e] = count
        if e.action.activate?
          count += 1
        elsif e.action.deactivate?
          count -= 1
        elsif e.action.destroy? && count > 0
          count -= 1
        end
      end
      before
    end

    # Whether `activate` is standalone and comes after a `deactivate` of the
    # same participant that had nothing to close and stood alone itself,
    # the count still below 0 (the case Paul ruled for 1.2026.8).
    def self.loose_start?(ctx : Context, id : String, activate : ActivationFold::Event) : Bool
      !loose_deactivate(ctx, id, activate).nil?
    end

    # The loose unmatched `deactivate` a standalone `activate` follows, if any.
    def self.loose_deactivate(ctx : Context, id : String, activate : ActivationFold::Event) : ActivationFold::Event?
      return nil if activate.attachment.anchored?
      loose = nil.as(ActivationFold::Event?)
      unclamped_before(ctx, id).each do |e, n|
        return n < 0 ? loose : nil if e == activate
        loose = e if e.action.deactivate? && n <= 0 && !e.attachment.anchored?
      end
      nil
    end

    # Whether the loose case is the measured one (u-a to u-h): no life event
    # of anyone between the loose `deactivate` and the `activate`, and none on
    # the next message involving the participant. burl-ff's review (dly2,
    # 2026-10-05) found both versions drawing otherwise when another bar
    # opens between, or when that message carries its own `++`.
    def self.loose_measured?(ctx : Context, id : String, activate : ActivationFold::Event) : Bool
      loose = loose_deactivate(ctx, id, activate) || return true
      events = ctx.activation.events
      return false if events.any? { |e| e.raised > loose.raised && e.raised < activate.raised }
      nxt = next_message(ctx, id, activate.raised) || return true
      events.none? { |e| e.attached_to == nxt || (e.participant != id && e.raised > activate.raised && e.raised < nxt) }
    end

    # The first message after element `index` with `id` at either end.
    def self.next_message(ctx : Context, id : String, index : Int32) : Int32?
      (index + 1...ctx.diagram.elements.size).find do |j|
        (m = ctx.diagram.elements[j].as?(Message)) && (m.from == id || m.to == id)
      end
    end

    # The deepest a participant reaches anywhere: §8.2's maxDepth, the
    # highest unclamped count. A bar T50 drops with its cross still counts
    # (T78: 123 wide, not 118); a bar opened after a `deactivate` with
    # nothing active adds nothing (Ffff stays at 75.778, not 80.778, in m5).
    def self.max_depth(ctx : Context, id : String) : Int32
      unclamped_before(ctx, id).max_of? { |e, n| e.action.activate? ? n + 1 : 0 } || 0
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
  # not measured -- with `**`, a two-part spec, two bars closed at once, or
  # a destroy at a bar, in either direction; a leftward create activated on
  # its own message (only the rightward one is measured, T68); and a created
  # head of any kind but a plain participant (slice 6 drew the glyphs and
  # stacks at the top only), refused as "a created <kind> participant".
  module ActivationChecks
    # The loop hook draws T17, T20, T66, T67, T71 and the 2026-10-05 probes
    # (a plain self-message at a bar; a self-message closing one bar opened
    # before it, by `deactivate`, `--` or `return`; a destroy at depth 0).
    # Refused, unmeasured: `**`, a two-part `--++`, closing two bars at once,
    # and a destroy on a self-message at a bar.
    private def self.self_message_check(ctx : Context, el : Message, i : Int32, attached : Array(ActivationFold::Event)) : Nil
      act = ctx.activation
      if el.creates? || attached.any?(&.action.create?) || (el.activates? && el.deactivates?) ||
         ActivationGeometry.prior_closes(ctx, el.from, i) > 1
        raise Refused.new("a self-message at an activation bar, a create or a destroy", el.line_number)
      elsif (el.destroys? || attached.any?(&.action.destroy?)) &&
            (act.depth(el.from, i) > 0 || attached.any? { |e| !e.action.destroy? })
        raise Refused.new("a destroy on a self-message at an activation bar", el.line_number)
      end
    end

    def self.check(ctx : Context) : Nil
      newpage_check(ctx)
      sweep_check(ctx)
      group_check(ctx)
      loose_check(ctx)
      event_checks(ctx)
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
        if e.action.destroy? && e.attachment.initial?
          raise Refused.new("a destroy before any message", line)
        end
        next unless e.action.deactivate?
        raise Refused.new("a deactivate before any message", line) if e.attachment.initial?
        if (at = e.attached_to) && act.events.any? { |x| x.participant == e.participant && x.action.destroy? && x.attached_to == at }
          raise Refused.new("a deactivate on the message a destroy attaches to", line)
        end
      end
    end

    # Pages (slice 5) draw each page from its own layout and only the tiles
    # on it; bars, crosses and created heads are drawn from every page's
    # layout, so one on another page lands at the wrong y. Refused by name
    # until measured across a `newpage` (todo 330).
    # A standalone `activate` after a loose unmatched `deactivate` is drawn
    # by Paul's ruling only in the measured shape (`loose_measured?`);
    # otherwise it is refused by name, the 1.2026.8 behaviour on plan 318's
    # backlog.
    private def self.loose_check(ctx : Context) : Nil
      ctx.activation.events.each do |e|
        next unless e.action.activate?
        next if ActivationGeometry.loose_measured?(ctx, e.participant, e)
        raise Refused.new("a standalone activate after a deactivate with nothing active", ctx.diagram.elements[e.raised].line_number)
      end
    end

    # Inside a group, a bar opened by a self-message or a lifeline command
    # pushes columns and the frame in ways that are not measured (burl-ff's
    # G1 and G3, 2026-10-05: columns 20-70 off, not the 5 a bar opened on a
    # message adds to the frame, which is drawn). Refused by name.
    private def self.group_check(ctx : Context) : Nil
      act = ctx.activation
      depth = 0
      ctx.diagram.elements.each_with_index do |el, i|
        case el
        when GroupStart then depth += 1
        when GroupEnd   then depth -= 1
        when Lifeline, BareDeactivate
          raise Refused.new("a lifeline command inside a group", el.line_number) if depth > 0
        when Message
          next unless depth > 0 && el.from == el.to
          if el.activation || act.depth(el.from, i) > 0 || act.events.any?(&.attached_to.==(i))
            raise Refused.new("a self-message at an activation bar inside a group", el.line_number)
          end
        end
      end
    end

    # Two shapes the delay sweep shrank to (2026-10-05), each drawn alike by
    # both versions and unlike burl, each one sample, so refused: two or more
    # activations of one participant attached to one message (`++` and an
    # `activate`, or two `activate`s), and an activation attached to a
    # message of an `&` pair.
    private def self.sweep_check(ctx : Context) : Nil
      act = ctx.activation
      act.events.each do |e|
        next unless e.action.activate? && (at = e.attached_to)
        el = ctx.diagram.elements[at]
        line = ctx.diagram.elements[e.raised].line_number
        if act.events.count { |x| x.participant == e.participant && x.attached_to == at && x.action.activate? } >= 2
          raise Refused.new("two or more activations of one participant on one message", line)
        end
        nxt = ctx.diagram.elements[at + 1]?
        if (el.is_a?(Message) && el.parallel?) || (nxt.is_a?(Message) && nxt.parallel?)
          raise Refused.new("an activation on a message of a parallel pair", line)
        end
      end
    end

    private def self.newpage_check(ctx : Context) : Nil
      act = ctx.activation
      return if act.events.empty? && act.creations.empty?
      if page = ctx.diagram.elements.find(&.is_a?(Newpage))
        raise Refused.new("an activation, create or destroy in a diagram with newpage", page.line_number)
      end
    end

    # A bar's `#colour` (`++ #red`, `activate B #red`) fills it (plan 318
    # slice 8; burl-3a's k8a-k8c and burl-fb, 2026-10-11: fill only, the
    # geometry an uncoloured bar's, a second `#line` colour ignored). One
    # the oracle does not draw as a colour is refused by name, not
    # dropped: a gradient (the oracle refuses it), `automatic` (it crashes).
    private def self.colour_check(ctx : Context) : Nil
      ctx.activation.events.each do |e|
        next unless (c = e.color) && Colour.parse?(c).nil?
        raise Refused.new("a coloured activation #{c}", ctx.diagram.elements[e.raised].line_number)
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

  # §8.5 with bars, left to right (T17, T20, T67, and a plain self-message
  # at depth 1 probed 2026-10-05; T66 too, its deactivate not counted):
  # the outgoing leg starts on the innermost bar's right edge before the
  # message, C + 5 d_before; the far leg and the label are drawn off
  # C + 5 d, with d the depth at the message, its own activations counted
  # (far leg + 42, label + 7); the return leg and tip end at C + 5 d + 1,
  # or, when the message closes c bars opened before it (T71, inline `--`,
  # a self-return; probes r5, r8, r9), at C + 5 (d - c), with no + 1; and
  # the loop reaches from C2 = C + 5 maxDepth (C pushed to 112.35 = 62.35
  # + 50 in the probe; the canvas in T17, T20, T66, T67).
  #
  # Right to left (l3a-l3e, ld1, ld2; measured 2026-10-05, both versions):
  # the outgoing leg starts 1 left of the innermost bar's left edge before
  # the message, and the return leg and tip end 2 left of it after any close,
  # that edge being C at depth 0 and C + 5 (k - 2) at depth k (C - 5 at 1, C
  # at 2, ld1); the far leg and the label sit 5 further left whenever the
  # participant is active before the message, at depth 1 and 2 alike; and
  # the previous column's C2 holds this one off (l3b: 55 = 5 + 50).
  SelfMessageTile::LOOP_HOOKS << ->(ctx : Context, tile : SelfMessageTile) do
    id, i = tile.message.from, tile.index
    d = ActivationGeometry.depth(ctx, id, i)
    before = d - ActivationGeometry.own_activations(ctx, id, i)
    closes = ActivationGeometry.prior_closes(ctx, id, i)
    if tile.leftward?
      prev = ctx.column(id).index - 1
      reach = prev >= 0 ? 5.0 * ActivationGeometry.max_depth(ctx, ctx.columns[prev].participant.id) : 0.0
      return {-ActivationGeometry.left_edge(before), before > 0 ? 5.0 : 0.0, reach, -ActivationGeometry.left_edge(d - closes)}
    end
    back = closes > 0 ? 5.0 * (d - closes) - 1.0 : 5.0 * d
    {5.0 * before, 5.0 * d, 5.0 * ActivationGeometry.max_depth(ctx, id), back}
  end

  # `!!` on a self-message stops the lifeline at the bottom of the
  # self-message's tile under 1.2026.8 (T93), the first destroy only; a
  # `destroy` line cuts at its own tile (LifeEventTile#place).
  SelfMessageTile::ROW_HOOKS << ->(ctx : Context, tile : SelfMessageTile) do
    bottom = tile.top + tile.label_height(ctx) + SelfMessageTile::TILE_EXTRA
    ctx.activation.events.each do |e|
      next unless e.action.destroy? && e.attached_to == tile.index && e.raised == tile.index && ActivationGeometry.first_destroy(ctx, e.participant) == e
      ctx.column(e.participant).lifeline_to = bottom
    end
    nil
  end

  # §8.11 on the message's own row, the one hook called while tiles are
  # placed (A2), with the tile's top set and x solved:
  # - a creating message's row is at least the created head's height
  #   (T48: 34.068), its head drawn at the row's top (5 left with an
  #   activation, T68) and its lifeline starting there;
  # - `!!` on the message stops the lifeline at the bottom of the
  #   message's tile under 1.2026.8 (T49 e04; ruling I); a `destroy` line
  #   cuts at its own tile (LifeEventTile#place).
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
      next unless e.action.destroy? && e.attached_to == i && e.raised == i && ActivationGeometry.first_destroy(ctx, e.participant) == e
      ctx.column(e.participant).lifeline_to = bottom
    end
    least
  end

  MessageTile.accepts_activation = true

  module Draw
    # A bar in its own untitled group, after its column's lifeline, as the
    # oracle draws it (measured 2026-10-05).
    def self.bar(l : Prims, b : DrawnBar, p : Paints) : Nil
      r = b.rect
      l << DL::Group.new([DL::Rect.new(r.x, r.y, r.w, r.h, p.bar(b.colour))] of DL::Prim, title: "")
    end

    # A piece of a bar a delay cuts (T60): a rect stroked in its own fill,
    # then its left and right edges, then whichever of its top and bottom
    # is not open.
    def self.bar_piece(l : Prims, b : DrawnBar, p : Paints) : Nil
      r = b.rect
      g = [DL::Rect.new(r.x, r.y, r.w, r.h, p.bar_piece(b.colour))] of DL::Prim
      edge = ->(x1 : Float64, x2 : Float64, y1 : Float64, y2 : Float64) { g << DL::Line.new(x1, y1, x2, y2, p.bar_edge) }
      edge.call(r.x, r.x, r.y, r.bottom)
      edge.call(r.right, r.right, r.y, r.bottom)
      edge.call(r.x, r.right, r.y, r.y) unless b.top_open
      edge.call(r.x, r.right, r.bottom, r.bottom) unless b.bottom_open
      l << DL::Group.new(g, title: "")
    end

    # A destroy cross: two width-2 strokes (`#A80036`, or the lifeline's
    # colour), falling then rising (T49, T69's order).
    def self.cross(l : Prims, x : Float64, y : Float64, p : Paints) : Nil
      h = ActivationGeometry::CROSS_HALF
      l << DL::Line.new(x - h, y - h, x + h, y + h, p.cross)
      l << DL::Line.new(x - h, y + h, x + h, y - h, p.cross)
    end
  end

  # After each column's lifeline: its bars, then its crosses.
  Page::DRAWERS << ->(layout : Layout, sink : DL::Sink) do
    ActivationGeometry.bars(layout).each do |b|
      b.top_open || b.bottom_open ? Draw.bar_piece(sink.after_lifeline(b.column), b, layout.paints) : Draw.bar(sink.after_lifeline(b.column), b, layout.paints)
    end
    ActivationGeometry.crosses(layout).each { |c| Draw.cross(sink.after_lifeline(c.column), c.x, c.y, layout.paints) unless c.free }
    nil
  end

  Tiles.register(Lifeline) do |el, index, ctx|
    l = el.as(Lifeline)
    if l.action.destroy? && ctx.activation.events.any? { |e| e.raised == index && e.action.destroy? && e.attached_to.nil? }
      FreeDestroyTile.new(l, index, l.target)
    else
      LifeEventTile.new(el, index)
    end
  end

  Tiles.register(BareDeactivate) do |el, index, _ctx|
    LifeEventTile.new(el, index)
  end

  # `autoactivate on|off` draws nothing; the fold turns it into events.
  Tiles.register(Autoactivate) { |_el, _index, _ctx| nil }
end
