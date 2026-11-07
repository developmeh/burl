module PlantUML::Render
  # Where a self-message steps the bars attached to it. 1.2026.8 steps the
  # message at one of its legs (`CommunicationTileSelf.onGaugeResolved`),
  # and `--++` adds a second step for the bar it opens (08 T188).
  module ActivationGeometry
    # The leg a self-message steps its bars at, from what is attached to it
    # (`CommunicationTileSelf.java:120-125` at 1.2026.8, the same at
    # 1.2026.3): the return leg when it activates, else the first leg when
    # it deactivates, else the return leg when it destroys (A10, T17, T66,
    # T67, T109, T113). Legs are 0 (first) and 2 (return).
    def self.self_leg(ctx : Context, index : Int32) : Int32
      attached = ctx.activation.events.select(&.attached_to.==(index))
      return 2 if attached.any?(&.action.activate?)
      return 0 if attached.any?(&.action.deactivate?)
      2
    end

    # A self-message written with `--++` closes a bar, then opens one. Its
    # step is the return leg, because `onGaugeResolved` tests `isActivate`
    # first, and the bar it closes ends there. `LiveBoxes.getStairs` gives
    # the activate its own `LifeEventTile`'s step instead, because a
    # deactivate came first on the same message, and that tile comes after
    # the message's row.
    def self.close_then_open?(ctx : Context, index : Int32) : Bool
      el = ctx.diagram.elements[index]?
      el.is_a?(Message) && el.self_message? && el.activation == "--++"
    end

    # Where a bar a `--++` opens starts: the foot of the message's row, 8
    # below the return leg on a bare self tile, lower when a note written
    # against the message reaches further (t188a, t188g; pop25013's
    # r_05542). Nil for any other bar.
    def self.opened_below(layout : Layout, ctx : Context, tiles : Hash(Int32, Tile), b : ActivationFold::Bar) : Float64?
      return nil unless (from = b.from) && close_then_open?(ctx, from)
      row = row_of(layout, from) || tiles[from]
      layout.cy(row.top) + row.height(ctx)
    end

    # A bar closed at a `--++` ends at the return leg (`y2`), unless that
    # message opened it too: then a `deactivate` attached to it closes it
    # on its own step, 5 tall (`LiveBoxes.addStep`; t188h, pop25013's
    # r_05873).
    def self.closed_at_close_then_open(b : ActivationFold::Bar, x : Float64, y1 : Float64, y2 : Float64) : Rect
      y2 = y1 + SAME_STEP_EXTRA if b.from == b.to
      Rect.new(x, y1, BAR_WIDTH, y2 - y1)
    end
  end
end
