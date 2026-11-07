module PlantUML::Render
  # Plan 318 slice 3: activation bars, create and destroy, over the
  # activation fold (04) and through the hooks slice 2 left in
  # `MessageTile`, `Column` and `Svg`.

  # The activation fold over the diagram, once per layout: which message
  # every life event attaches to, and every bar.
  class Context
    @activation : ActivationFold::Result?

    def activation : ActivationFold::Result
      @activation ||= ActivationGeometry.past_gaps(diagram.elements, ActivationFold.fold(diagram.elements))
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
    #
    # `whole` gives every piece of every bar unclipped, on any page: what
    # 1.2026.8 draws before its page clip trims it (`Draw.clipped_bar`).
    def self.bars(layout : Layout, whole : Bool = false) : Array(DrawnBar)
      ctx = layout.context
      tiles = tiles(layout)
      found = [] of DrawnBar
      layout.columns.each do |col|
        bars = ctx.activation.bars(col.participant.id)
        reopenings = bars.compact_map { |x| reopening(ctx, x) }
        bars.each do |b|
          id = col.participant.id
          # A bar reopened straight after its `deactivate` draws nothing
          # (`reopening`), when that is what was measured.
          if reopenings.includes?(b.opening)
            next if reopening_vanishes?(ctx, b)
            raise Refused.new("a bar reopened straight after its deactivate, then met by a message before a deactivate closes it", ctx.diagram.elements[b.opening.raised].line_number)
          end
          restart = initial_restart?(ctx, id, b.opening)
          r = nil.as(Rect?)
          if (closing = b.closing) && b.to.nil?
            # A bar closed before any message (the fold gives such a close no
            # element) opens and closes at one step. A destroy draws no bar,
            # as T50 (T114); a deactivate draws it 5 tall from the first
            # tile's top, the deactivate's step pushed 5 below the open
            # (`LiveBoxes.addStep`; T115), unless the bar is a restart, whose
            # start at the next message comes after its close (T116).
            next if closing.action.destroy? || restart
            y1 = step(layout, ctx, tiles, b.opening.raised)
            r = Rect.new(col.x + BAR_NESTING * (b.level - 1) - BAR_WIDTH / 2, y1, BAR_WIDTH, SAME_STEP_EXTRA)
          else
            # After a `deactivate` with nothing active standing alone, a
            # standalone `activate`'s bar starts at the next message involving
            # the participant, and there is none if none comes first (1.2026.8;
            # Paul, 2026-10-05; T76, probes u-a to u-f). So does an `activate`
            # before any message after a `deactivate` before any message, in
            # both versions (T116).
            start = nil.as(Int32?)
            if restart || loose_start?(ctx, id, b.opening)
              start = next_message(ctx, id, b.opening.raised)
              next unless start && (b.to.nil? || b.to.not_nil! > start)
              # An activation of the participant on the start message, or on
              # a self-message of its before it, draws only the bar it opens:
              # the loose bar's level is passed over (both versions; probes
              # l2, lj3, lj5, i7k, 2026-10-11).
              next if (b.opening.raised + 1..start).any? { |j| own_activations(ctx, id, j) > 0 }
            end
            r = bar_rect(layout, ctx, tiles, col, b, start, whole)
          end
          # A created participant's bars start no higher than its head: one
          # opened by `++` on a message sent to it before the create starts
          # at the creating row in 1.2026.8 (lane-puml-createbars, probes
          # pp2 and rlpp3, 2026-10-15), and one closed before it is not drawn.
          if r && col.created_at && r.y < col.head.y
            r = r.bottom > col.head.y + 0.0005 ? Rect.new(r.x, col.head.y, r.w, r.bottom - col.head.y) : nil
          end
          if r
            pieces(r, layout.lifeline_breaks).each do |piece, top_open, bottom_open|
              if whole
                found << DrawnBar.new(col.participant.id, col.index, piece, b.level, top_open, bottom_open, b.opening.color)
                next
              end
              next unless clipped = page_clip(layout, col, piece)
              # A piece is drawn edge by edge, so an end the page clips is
              # not drawn (n12); a whole bar is a rect the clip shortens (n1).
              if top_open || bottom_open
                top_open ||= clipped.y > piece.y + 0.0005
                bottom_open ||= clipped.bottom < piece.bottom - 0.0005
              end
              piece = clipped
              found << DrawnBar.new(col.participant.id, col.index, piece, b.level, top_open, bottom_open, b.opening.color)
            end
          end
        end
      end
      found
    end

    # A page of a `newpage` diagram shows every bar clipped to its span: from
    # the page's lifeline top to 1 past its end (§8.10, T46's clip; T123);
    # nil for a bar wholly on another page.
    def self.page_clip(layout : Layout, col : Column, r : Rect) : Rect?
      return r if layout.page_count == 1
      top, bottom = {r.y, layout.cy(layout.page_span[0])}.max, {r.bottom, col.body_bottom}.min
      bottom - top > 0.0005 ? Rect.new(r.x, top, r.w, bottom - top) : nil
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
                              b : ActivationFold::Bar, start : Int32? = nil, whole : Bool = false) : Rect?
      y1 = (opened_below(layout, ctx, tiles, b) unless start) ||
           step(layout, ctx, tiles, start || noted_open(ctx, b) || b.from || b.opening.raised)
      # A bar still open runs to the body's bottom, past a destroy's cut of
      # the lifeline (both oracles; burl-ff's fuzz, 2026-10-05).
      y2 = (to = b.to) ? step(layout, ctx, tiles, to) : (whole ? col.full_bottom : col.body_bottom)
      x = col.x + BAR_NESTING * (b.level - 1) - BAR_WIDTH / 2
      # A `deactivate` past a gap or a ref may keep an earlier step (T186).
      held = held_close(ctx, b) if to
      return held_bar(layout, ctx, tiles, b, x, y1, held) if held
      return closed_at_close_then_open(b, x, y1, y2) if to && close_then_open?(ctx, to)
      # Closed by a `deactivate` in a run of life-event lines that carries
      # another of the participant's, or a `destroy` of it after the close
      # (`destroy_follows?`), the bar ends 5 below the close, as a close at
      # its own step does (`crowded_close?`).
      y2 += SAME_STEP_EXTRA if to && b.closing.try(&.attachment.detached?) && (crowded_close?(ctx, b) || destroy_follows?(ctx, b))
      # A bar closed on a message that also opens one for the participant ends
      # with that one, 13 tall past the step (both versions: `Bob -> C ++` /
      # `C -> C ++` / `deactivate C` / `deactivate C`, and the same with a
      # plain message; probes k1, k2, k8, k11, k13, 2026-10-11, burl-ff's
      # delay d376).
      opened_here = to && b.from != to && b.closing.try(&.action.deactivate?) && own_activations(ctx, b.participant, to) > 0
      if to && (y2 < y1 + 0.0005 || opened_here)
        # A close at or above the open: a destroy draws neither bar nor
        # cross (T50); a deactivate draws the bar 13 tall, to the closing
        # tile's bottom + 5 (T64, T65; and T66, where a self-message opens
        # and closes the bar at its one step, the return leg).
        return nil if b.closing.try(&.action.destroy?)
        # The closing tile is the message's whole row when notes are written
        # against it (`AttachedRow`): 1.2026.8 wraps a message and its note
        # in one tile (`CommunicationTileNoteLeft` and kin), and a bar closed
        # by a later `deactivate` ends 5 below that, not below the arrow's
        # own tile (`A -> B ++ : m` / `note left : n` / `deactivate B`: 19
        # tall against 14; burl-3a's k01m, k06m; lane-puml-barnote).
        tile = row_of(layout, to) || tiles[to]
        y2 = layout.cy(tile.top) + tile.height(ctx) + SAME_STEP_EXTRA
        # ... and at least to the closing `deactivate` line's own tile, when
        # other tiles come between it and the message (1.2026.8, burl-ff's
        # fuzz, 2026-10-05: 26 tall past one free-destroy row, 44 past two).
        if (c = b.closing) && c.raised != to && (own = tiles[c.raised]?)
          y2 = {y2, layout.cy(own.top) + (crowded_close?(ctx, b) ? SAME_STEP_EXTRA : 0.0)}.max
        end
      end
      Rect.new(x, y1, BAR_WIDTH, y2 - y1)
    end

    # Whether bar `b` is closed by a `deactivate` line in a run of
    # consecutive life-event lines that carries another `activate`
    # or `deactivate` of the same participant. 1.2026.8 lands every such
    # close 5 below its step, as a close at its own step does: two
    # `deactivate`s in a row end both bars they close 5 lower (both at one y),
    # and so does one bar and a second `deactivate` that closes nothing; so
    # does a `deactivate` and an `activate` (`reopening`). Another
    # participant's events in the run count for nothing (`deactivate B` /
    # `activate C` / `deactivate B`: B's bar 5 lower), and a message between
    # breaks the run. Measured 2026-10-16, lane-puml-barnote: burl-ff's
    # n_pp_o_deact2 and nest_*_o (`note over B` on the opening message, then
    # two `deactivate`s: 50.706 against 45.706; one matched), t1-t8 (t3, no
    # note at all, was wrong on master too; t6, t7, t8 and t4 are the
    # controls: one close, a message between, the other event another
    # participant's), r2, r2b-r2k. The close lands 5 lower whether the line
    # is detached (at its own tile) or anchored to the opening message past
    # other tiles (at least to its own tile, + 5). An anchored close at a
    # later message's arrow is left as it was, and `destroy` is not counted:
    # both unmeasured.
    def self.crowded_close?(ctx : Context, b : ActivationFold::Bar) : Bool
      c = b.closing || return false
      return false unless c.action.deactivate?
      return false unless life_line?(ctx.diagram.elements[c.raised])
      els = ctx.diagram.elements
      lo, hi = c.raised, c.raised
      while lo > 0 && quiet_line?(ctx, lo - 1)
        lo -= 1
      end
      while hi + 1 < els.size && quiet_line?(ctx, hi + 1)
        hi += 1
      end
      ctx.activation.events.count { |e|
        e.participant == b.participant && (lo..hi).includes?(e.raised) &&
          (e.action.activate? || e.action.deactivate?)
      } > 1
    end

    # A line that raises life events.
    private def self.life_line?(el : Element) : Bool
      el.is_a?(Lifeline) || el.is_a?(BareDeactivate)
    end

    # A life-event line that keeps a run together: any but one that raises a
    # detached `destroy`, which draws its own free-destroy row between the
    # two and parts them. 1.2026.8 then draws the first bar with no + 5 and
    # the reopening's bar, as the shard did before (burl-ff's barnote
    # re-check, 2026-10-16: `B -> B : x` / `deactivate A` / `destroy C` /
    # `activate A`, 24 sources). After `B -> C`, the destroy is anchored and
    # draws no row, and the rule holds.
    private def self.quiet_line?(ctx : Context, j : Int32) : Bool
      return false unless life_line?(ctx.diagram.elements[j])
      ctx.activation.events.none? { |e| e.raised == j && e.action.destroy? && e.attachment.detached? }
    end

    # Whether a bar reopened straight after its `deactivate` (`b`, the
    # reopening's) draws nothing, which is what 1.2026.8 was measured to do
    # (burl-ff's re-checks, 2026-10-16): closed by a `deactivate` line, by a
    # `--` on a message, or by a return (`B -> C ++ : q` / `return r` closing
    # it: 10 of the 216, drawn right on ff7a1284), or left open, with no
    # message meeting it first (`meets?`). When one does (left open after
    # `A -> B : y`, or `C -> A ++` / `return`, or `A -> A ++` / `return`),
    # 1.2026.8 draws it 18 or 31 tall, unmeasured as a rule, so `bars`
    # refuses it.
    private def self.reopening_vanishes?(ctx : Context, b : ActivationFold::Bar) : Bool
      els = ctx.diagram.elements
      if c = b.closing
        return true if c.action.deactivate? && life_line?(els[c.raised])
        return false unless c.action.deactivate? && (els[c.raised].is_a?(Message) || els[c.raised].is_a?(Return))
        return (b.opening.raised + 1...c.raised).none? { |j| meets?(ctx, j, b.participant) }
      end
      (b.opening.raised + 1...els.size).none? { |j| meets?(ctx, j, b.participant) }
    end

    # Whether element `j` meets a reopening of `participant`'s bar, as
    # 1.2026.8 was measured to (burl-ff's boundary re-checks, 2026-10-16):
    # - a message between `participant` and another does; a self-message of
    #   `participant` does not (`A -> A : y` left open, and `A -> A ++` left
    #   open, draw no bar: 42 of the 960);
    # - a return does when the message it answers directly is
    #   `participant`'s, a self-message included (`A -> A ++ : s` /
    #   `return r` draws the reopening, 31 tall: 10 of the 216); it does not
    #   when that message is others' (`B -> C ++` / `return r`: 30 of the
    #   960), or when its answer is no message (a return of a return, or one
    #   the fold cannot follow: 10 of the 216, drawn right on ff7a1284).
    private def self.meets?(ctx : Context, j : Int32, participant : String) : Bool
      els = ctx.diagram.elements
      case el = els[j]
      when Message
        el.from != el.to && (el.from == participant || el.to == participant)
      when Return
        m = ctx.activation.answers[j]?.try { |k| els[k].as?(Message) }
        !m.nil? && (m.from == participant || m.to == participant)
      else
        false
      end
    end

    # The `activate` that reopens bar `b` straight after the detached
    # `deactivate` that closed it, if any: a detached `activate` of the same
    # participant with nothing but life-event lines between the two.
    # 1.2026.8 draws no bar for the reopening at all, whatever closes it
    # later or if nothing does, and ends `b` 5 below the close
    # (`crowded_close?`): `activate A` / `B -> B : x` / `deactivate A` /
    # `activate A` / `A -> A -- : m3` draws one bar 49.706 tall where the
    # shard drew 44.706 and a second 23.706. Measured 2026-10-16,
    # lane-puml-barnote: probes r2, r2b-r2g, r2k (an `activate B` between
    # still counts as straight after), against r2d, r2h and r2i (a message, a
    # note or a divider between draws both bars, as before). burl-3a's
    # u6f/u10p f369 without its note (d1) is this shape. The pair after a
    # message that involves the participant is an error in 1.2026.8
    # ("Activate/Deactivate already done").
    def self.reopening(ctx : Context, b : ActivationFold::Bar) : ActivationFold::Event?
      c = b.closing || return nil
      return nil unless c.action.deactivate? && c.attachment.detached?
      ctx.activation.events.find do |e|
        e.participant == b.participant && e.action.activate? && e.attachment.detached? && e.raised > c.raised &&
          (c.raised + 1...e.raised).all? { |j| quiet_line?(ctx, j) }
      end
    end

    # The row a message shares with the notes written against it, if any.
    private def self.row_of(layout : Layout, index : Int32) : Tile?
      layout.all_tiles.each do |t|
        return t if t.is_a?(AttachedRow) && t.message.index == index
        # A note below the message makes the row a stacked one, and a bar
        # closed under it ends 5 below that row: 60.706 tall under a 37.706
        # note in 1.2026.8 (A13f, probes b01-b04).
        return t if t.is_a?(StackedRow) && t.message.index == index
      end
      nil
    end

    # A step's y on the canvas: a message's arrow; a self-message's leg
    # (`self_leg`); or a detached life event's tile top. Every bar opened or
    # closed at a message, and its cross, step at that one y.
    private def self.step(layout : Layout, ctx : Context, tiles : Hash(Int32, Tile), index : Int32) : Float64
      tile = tiles[index]? || raise Refused.new("an activation step with no tile (element #{index + 1})")
      case tile
      when MessageTile     then tile.drawn(layout).step_y
      when SelfMessageTile then tile.drawn(layout).legs[self_leg(ctx, index)][1]
      else                      layout.cy(tile.top)
      end
    end

    # Every destroy cross: at the arrow of the message the destroy
    # attaches to (§8.11, T49, T69), except on a message that also opens a
    # bar for the participant, where the oracle draws none: the destroy
    # closing that bar (T50; Paul, 2026-10-04: "Match PlantUML, as a
    # rule"), or a `deactivate` closing it first (T110).
    # Destroys on two messages draw a cross at each (T77, 1.2026.8; 1.2026.3
    # draws only the second). On one message, with d its depth and c the
    # deactivates and destroys attached, k = d - c bars stay open: with none
    # left one cross on the lifeline, however many destroys (T49, T69, T75,
    # T111); otherwise a cross on each level closed there, at C + 5 (L - 1)
    # for L from k + 1 to d (`LiveBoxes.drawOneLevel` at 1.2026.8; T72: one
    # at C + 5; T112: two, at C + 5 and C + 10, where 1.2026.3 draws none).
    def self.all_crosses(layout : Layout) : Array(DrawnCross)
      ctx = layout.context
      tiles = tiles(layout)
      found = [] of DrawnCross
      layout.columns.each do |col|
        id = col.participant.id
        seen = Set(Int32).new
        ctx.activation.events.each do |e|
          next unless e.participant == id && e.action.destroy?
          if at = e.attached_to
            # A found or lost message draws no cross, though its destroy
            # still ends the lifeline: `isNextEventADestroy` answers false
            # for anything but a `Message`, and a `MessageExo` is not one
            # (`LiveBoxes.java:218`; T192 t192e-t192j).
            next if tiles[at]?.is_a?(ExoMessageTile)
            next if walk_stopped?(ctx, layout.all_tiles, at, e.raised)
            next if own_activations(ctx, id, at) > 0
            next unless seen.add?(at)
            d = depth(ctx, id, at)
            closes = ctx.activation.events.count { |x| x.participant == id && x.attached_to == at && (x.action.deactivate? || x.action.destroy?) }
            # On a self-message the cross is on the leg its bars step at (s6b, T113).
            y = case tiles[at]?
                when MessageTile, SelfMessageTile then step(layout, ctx, tiles, at)
                else                                   raise Refused.new("a destroy on an element this slice does not draw (element #{at + 1})")
                end
            if (k = d - closes) > 0
              (k + 1..d).each { |level| found << DrawnCross.new(id, col.index, col.x + BAR_NESTING * (level - 1), y) }
            else
              found << DrawnCross.new(id, col.index, col.x, y)
            end
          elsif free = tiles[e.raised]?.as?(FreeDestroyTile)
            found << DrawnCross.new(id, col.index, col.x, layout.cy(free.top) + CROSS_HALF, free: true)
          end
        end
      end
      found
    end

    # Whether something between message `at` and the `destroy` line at
    # `raised` hides the destroy from 1.2026.8, which then draws no cross
    # at the message. `LiveBoxes.isNextEventADestroy` walks forward from the
    # message over notes and life events and gives up at anything else: a
    # `|||` gap (T143), a ref, or a `/ note` merged into the note before it,
    # because Java holds the two as one `Notes`, which is not a `Note`
    # (T183). A group edge, a divider, a delay or a newpage between never
    # reaches here: the fold detaches the destroy, or the diagram is refused.
    def self.walk_stopped?(ctx : Context, tiles : Array(Tile), at : Int32, raised : Int32) : Bool
      between = (at + 1...raised)
      between.any? { |j| (el = ctx.diagram.elements[j]).is_a?(Ref) || (el.is_a?(Spacer) && el.kind.gap?) } ||
        tiles.any? { |t| (t.is_a?(ParallelRow) ? t.children : [t]).any? { |u| u.is_a?(NotesRow) && between.includes?(u.index) } }
    end

    # The crosses a page shows: those centred within its clip (n5, n6; T124).
    # One page shows them all.
    def self.crosses(layout : Layout) : Array(DrawnCross)
      all = all_crosses(layout)
      return all if layout.page_count == 1
      top = layout.cy(layout.page_span[0])
      all.select { |c| c.y >= top - 0.0005 && c.y <= layout.columns[c.column].body_bottom + 0.0005 }
    end

    def self.first_destroy(ctx : Context, id : String) : ActivationFold::Event?
      ctx.activation.events.find { |e| e.participant == id && e.action.destroy? }
    end

    def self.depth(ctx : Context, id : String, index : Int32) : Int32
      ctx.activation.depth(id, index)
    end

    # The depth an arrow meets: `depth`, plus the activations attached to a
    # later message of its `&` pair (`LiveBoxes.getLevelAt` counts a life
    # event of a message parallel with this one; line 15, probe a1:
    # `A -> Bob : p` / `& Bob -> C : q` / `activate Bob` ends p on the bar).
    def self.arrow_depth(ctx : Context, id : String, index : Int32) : Int32
      d = depth(ctx, id, index)
      j = index + 1
      while (m = ctx.diagram.elements[j]?.as?(Message)) && m.parallel?
        d += ctx.activation.events.count { |e| e.participant == id && e.attached_to == j && e.action.activate? }
        j += 1
      end
      d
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
    # deactivations and destroys (`CONSIDER_FUTURE_DEACTIVATE` counts
    # both), less those that close a bar it opened itself (T66's `++` then
    # `deactivate` closes its own, and counts 0), and at most the
    # bars open before it: a `deactivate` with nothing active closes
    # nothing (T63; on a self-message, burl-ff's fuzz, 2026-10-05).
    def self.prior_closes(ctx : Context, id : String, index : Int32) : Int32
      own = own_activations(ctx, id, index)
      closes = ctx.activation.events.count { |e| e.participant == id && e.attached_to == index && (e.action.deactivate? || e.action.destroy?) }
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
    # What lies between the loose `deactivate` and the `activate` decides
    # (1.2026.8; probes l1, l3, v4, v6-v11 and burl-ff's R1 repros f337, g21,
    # 2026-10-11): only life-event lines, and the bar starts at the next
    # message (`:loose`); a message, return, note, divider or gap, and the
    # `activate` is an ordinary one, opening at its own line (`:ordinary`);
    # anything else is `:unmeasured` (a group edge; an `activate` straight
    # after a delay is refused by both oracles and the parser, v10).
    def self.loose_kind(ctx : Context, id : String, activate : ActivationFold::Event) : Symbol
      loose = loose_deactivate(ctx, id, activate) || return :ordinary
      kind = :loose
      (loose.raised + 1...activate.raised).each do |j|
        case el = ctx.diagram.elements[j]
        when Lifeline, BareDeactivate       then next
        when Message, Return, Note, Divider then kind = :ordinary
        when Spacer                         then el.kind.delay? ? (return :unmeasured) : (kind = :ordinary)
        else                                     return :unmeasured
        end
      end
      kind
    end

    def self.loose_start?(ctx : Context, id : String, activate : ActivationFold::Event) : Bool
      loose_kind(ctx, id, activate) == :loose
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

    # Whether a loose start is one the rules cover: all but a self `++` of
    # the participant before its start (`quiet_start?`).
    def self.loose_measured?(ctx : Context, id : String, activate : ActivationFold::Event) : Bool
      case loose_kind(ctx, id, activate)
      when :ordinary   then true
      when :unmeasured then false
      else                  quiet_start?(ctx, id, activate)
      end
    end

    # Whether a loose or restarted `activate` is the only activation of the
    # participant before its bar starts: a second `activate` line there draws
    # only one bar, at another level (probe v2, 2026-10-11), not explained.
    # An activation on the start message or on a self-message before it
    # drops the loose bar instead (`bars`; l2, lj3, lj5), and another
    # participant's events there change nothing (l4).
    def self.quiet_start?(ctx : Context, id : String, activate : ActivationFold::Event) : Bool
      stop = next_message(ctx, id, activate.raised) || ctx.diagram.elements.size
      ctx.activation.events.none? do |e|
        e.participant == id && e.action.activate? && !e.attachment.anchored? && e.raised > activate.raised && e.raised < stop
      end
    end

    # Whether `activate` comes before any message and after a `deactivate` of
    # the same participant that also comes before any message (T116).
    def self.initial_restart?(ctx : Context, id : String, activate : ActivationFold::Event) : Bool
      activate.attachment.initial? &&
        ctx.activation.events.any? { |e| e.participant == id && e.action.deactivate? && e.attachment.initial? && e.raised < activate.raised }
    end

    # The first message after element `index` with `id` at one end and not
    # both: 1.2026.8 starts a loose or restarted bar past a self-message of
    # the participant, though it draws that loop off the bar's edge (probes
    # lj1, lj2, i7j, 2026-10-11).
    def self.next_message(ctx : Context, id : String, index : Int32) : Int32?
      (index + 1...ctx.diagram.elements.size).find do |j|
        (m = ctx.diagram.elements[j].as?(Message)) && (m.from == id || m.to == id) && m.from != m.to
      end
    end

    # The deepest a participant reaches anywhere: §8.2's maxDepth, the
    # highest unclamped count. A bar T50 drops with its cross still counts
    # (T78: 123 wide, not 118); a bar opened after a `deactivate` with
    # nothing active adds nothing (Ffff stays at 75.778, not 80.778, in m5).
    #
    # Every destroy counts down here, open bar or not (`LiveBoxes.getMaxValue`,
    # 1.2026.3 and .8 alike), so a bar opened after a destroy with nothing
    # to close adds nothing (T74: reach 0), and one opened past a second
    # activation does (`D -> C !!` / `D -> C ++` / `C --> C ++`: reach 5).
    def self.max_depth(ctx : Context, id : String) : Int32
      count = 0
      max = 0
      ctx.activation.events.each do |e|
        next unless e.participant == id
        count += 1 if e.action.activate?
        max = {max, count}.max
        count -= 1 if e.action.deactivate? || e.action.destroy?
      end
      max
    end

    # Whether this message creates `id` (§8.11: `create X` then a message
    # to X, or `**`).
    def self.creates?(ctx : Context, tile : MessageTile, id : String) : Bool
      ctx.activation.creations[tile.index]? == id
    end
  end

  DiagramChecks::CONTEXT_CHECKS << ->(ctx : Context) { ActivationChecks.check(ctx) }

  # §8.7's table: an arrow's end at an active participant sits on the
  # edge of its innermost bar. With d that participant's depth at the
  # message (04's depth fold: the message's own activations counted, its
  # deactivations not): left to right, the source end at C + 5d and the
  # target end at C + 5(d - 2) when d > 0; right to left, the source end
  # at C - 5 (d = 1) or C + 5(d - 2) (d >= 2), the target end at C + 5d.
  # A found or lost message's participant end takes the same shift, its
  # edge end none (§8.6, T119-T121).
  # A created participant's arrow ends at its head's near edge instead of
  # its lifeline, half its head's width away (§8.11, T48), and its head
  # moves 5 left with an activation on the creating message (T68), which
  # the bar term above already gives.
  MessageTile::END_HOOKS << ->(ctx : Context, tile : MessageTile, id : String, left : Bool) do
    return 0.0 if id.starts_with?('[') || id.starts_with?(']')
    sender, target = tile.ends
    d = ActivationGeometry.arrow_depth(ctx, id, tile.index)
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
    ds = ActivationGeometry.arrow_depth(ctx, sender, i)
    dt = ActivationGeometry.arrow_depth(ctx, target, i)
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
  # Right to left, both legs are `ComponentRoseSelfArrow.drawLeftSide`'s
  # (`:176-230` at 149874a): its x1 and x2 come from L, the bars open
  # before the message, and from whether the message opens a bar, closes
  # one or neither, never from how many (08 T185: 89 probes on 1.2026.8,
  # 2026-11-06, each one the shard draws equal). The far leg and the label
  # sit 5 further left whenever L > 0 (`getMinX`'s
  # `liveDeltaWidthAdjustment`, T99), and the previous column's C2 holds
  # this one off (l3b: 55 = 5 + 50).
  SelfMessageTile::LOOP_HOOKS << ->(ctx : Context, tile : SelfMessageTile) do
    id, i = tile.message.from, tile.index
    d = ActivationGeometry.depth(ctx, id, i)
    own = ActivationGeometry.own_activations(ctx, id, i)
    before = d - own
    # A loop that opens a bar draws as if the outer bars it also closes were
    # still open: they end with its own bar (`bar_rect`; k11, k13).
    closes = own > 0 ? 0 : ActivationGeometry.prior_closes(ctx, id, i)
    # `--++` draws the loop its `--` alone would: the bar it opens is not
    # counted and the one it closes is, because `LiveBoxes.getLevelAt`
    # counts the deactivate and stops at the activate (T188).
    d, own, closes = before, 0, {before, 1}.min if ActivationGeometry.close_then_open?(ctx, i)
    if tile.leftward?
      prev = ctx.column(id).index - 1
      reach = prev >= 0 ? 5.0 * ActivationGeometry.max_depth(ctx, ctx.columns[prev].participant.id) : 0.0
      # The Java's `deltaX1` is negative when the message opens a bar and
      # positive when it closes one; `level` is `before`.
      x1 = x2 = 1.0
      if own > 0
        x2 += before > 0 ? -5.0 * before : 5.0
      elsif closes > 0
        x1 += before > 1 ? 5.0 - 5.0 * before : 0.0
        x2 += before == 1 ? -5.0 : 0.0
      elsif before > 1
        x1 = x2 = 6.0 - 5.0 * before
      end
      shift = before > 0 ? 5.0 : 0.0
      return {shift + x1 - 1.0, shift, reach, shift + x2 - 1.0}
    end
    back = closes > 0 ? 5.0 * (d - closes) - 1.0 : 5.0 * d
    {5.0 * before, 5.0 * d, 5.0 * ActivationGeometry.max_depth(ctx, id), back}
  end

  # `!!` on a self-message stops the lifeline at the bottom of the
  # self-message's tile under 1.2026.8 (T93), or of the row a note against
  # it makes (`cut_floor`, A13c), the first destroy only; a
  # `destroy` line cuts at its own tile (LifeEventTile#place).
  SelfMessageTile::ROW_HOOKS << ->(ctx : Context, tile : SelfMessageTile) do
    bottom = {tile.top + tile.label_height(ctx) + SelfMessageTile::TILE_EXTRA, tile.cut_floor || 0.0}.max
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
  #   message's tile under 1.2026.8 (T49 e04; ruling I), or of the row a
  #   note against it makes (`cut_floor`, A13c); a `destroy` line cuts at
  #   its own tile (LifeEventTile#place).
  # A found or lost message cuts too, 8 below its arrow as any message
  # does, and creates nothing, so `creates?` is never true for it (T192).
  MessageTile::ROW_HOOKS << ->(ctx : Context, tile : MessageTile) do
    i = tile.index
    sender, target = tile.ends
    least = nil.as(Float64?)
    # A slanted arrow's tile is both its drops taller (08 A5d), and `!!`
    # cuts at that tile's bottom: `A ->(10) B !!` 10 lower, `A (10)<- B !!`
    # 20 lower (T179 k01, k02; lane-puml-slantdeco, 2026-10-16).
    base = tile.label_height(ctx) + MessageTile::TILE_EXTRA + tile.drops(ctx).sum
    if ActivationGeometry.creates?(ctx, tile, target)
      col = ctx.column(target)
      least = col.head_pref
      # The head is drawn at the arrow's end, which the target's bars move
      # (`CommunicationTile.drawU`, CommunicationTile.java:341-366 at
      # 149874a: each end takes `level * 5` before `drawHead`): the same
      # shift as END_HOOKS gives the target end. Rightward, 5(d - 2) at
      # depth d > 0, so 5 left at one bar (T68) and 5 right at three;
      # leftward, 5d (T118 at one bar).
      d = ActivationGeometry.arrow_depth(ctx, target, i)
      rightward = col.index > ctx.column(sender).index
      shift = rightward ? (d > 0 ? ActivationGeometry::BAR_NESTING * (d - 2) : 0.0) : ActivationGeometry::BAR_NESTING * d
      col.created_at = {col.left + shift, tile.top}
      col.lifeline_from = tile.top
    end
    bottom = {tile.top + {base, least || 0.0}.max, tile.cut_floor || 0.0}.max
    ctx.activation.events.each do |e|
      next unless e.action.destroy? && e.attached_to == i && e.raised == i && ActivationGeometry.first_destroy(ctx, e.participant) == e
      ctx.column(e.participant).lifeline_to = bottom
    end
    least
  end

  MessageTile.accepts_activation = true

  # `defaultFontSize` (slice 6): a life event draws no text, so the size
  # moves nothing it draws; bars, crosses and created heads follow the
  # rows the sized labels set (probes fs1-fs8, 2026-10-11).
  FontSizes.honours(Lifeline)
  FontSizes.honours(BareDeactivate)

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

    # A primitive as a page's clip leaves it (`Pages.line`, `Pages.rect`); a
    # group keeps its title whatever is left inside.
    def self.clipped(prim : DL::Prim, clip : {Float64, Float64}) : DL::Prim?
      case prim
      when DL::Group
        DL::Group.new(prim.children.compact_map { |c| clipped(c, clip) }, title: prim.title, klass: prim.klass, source_line: prim.source_line)
      when DL::Rect
        Pages.rect(prim.y, prim.h, clip).try { |(y, h)| DL::Rect.new(prim.x, y, prim.w, h, prim.paint) }
      when DL::Line
        Pages.line(prim.x1, prim.y1, prim.x2, prim.y2, clip).try { |(x1, y1, x2, y2)| DL::Line.new(x1, y1, x2, y2, prim.paint) }
      else
        prim
      end
    end

    # A destroy cross: two width-2 strokes (`#A80036`, or the lifeline's
    # colour), falling then rising (T49, T69's order).
    def self.cross(l : Prims, x : Float64, y : Float64, p : Paints) : Nil
      h = ActivationGeometry::CROSS_HALF
      l << DL::Line.new(x - h, y - h, x + h, y + h, p.cross)
      l << DL::Line.new(x - h, y + h, x + h, y - h, p.cross)
    end
  end

  # After each column's lifeline: its bars, then its crosses. On a page of
  # a `newpage` diagram 1.2026.8 draws every bar of the whole diagram and
  # its `UClip` trims each primitive (`LiveBoxesDrawer`, `UClip`, v1.2026.8):
  # a piece on another page leaves its empty group, and a piece's edge is
  # kept, clamped or dropped by its own ends (np123, np216, np513,
  # burl-ff's np109, 2026-10-11).
  Page::DRAWERS << ->(layout : Layout, sink : DL::Sink) do
    clip = Pages.clip(layout)
    ActivationGeometry.bars(layout, whole: !clip.nil?).each do |b|
      drawn = [] of DL::Prim
      b.top_open || b.bottom_open ? Draw.bar_piece(drawn, b, layout.paints) : Draw.bar(drawn, b, layout.paints)
      drawn = drawn.compact_map { |g| Draw.clipped(g, clip) } if clip
      sink.after_lifeline(b.column).concat(drawn)
    end
    ActivationGeometry.crosses(layout).each { |c| Draw.cross(sink.after_lifeline(c.column), c.x, c.y, layout.paints) unless c.free }
    nil
  end

  Tiles.register(Lifeline) do |el, index, ctx|
    l = el.as(Lifeline)
    # A destroy that `walk_stopped?` hides from 1.2026.8 is refused when a
    # bar is still open at the `destroy` line. The jar runs that bar on past
    # it to the foot of the body, which no rule here places: measured
    # 2026-11-06, 80.756 tall from an `activate` before the message and
    # 57.05 from a `++` on it (probes b1 and b2, T183). The depth is read at
    # the line, not at the message: a `deactivate` between them closes the
    # bar, and the picture is then drawn (probes r02 and r03, T183). A gap
    # is refused before layout, as T143 says (`ActivationChecks`). A merged
    # note shows only once its tiles are built, so the check runs here.
    if l.action.destroy? && (ev = ctx.activation.events.find { |x| x.raised == index && x.action.destroy? }) && (at = ev.attached_to) &&
       ActivationGeometry.depth(ctx, ev.participant, index) > 0 && ActivationGeometry.walk_stopped?(ctx, ctx.current_tiles, at, index)
      raise Refused.new("a destroy after a ref or a merged note, at an activation bar", l.line_number)
    end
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
