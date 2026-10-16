require "./message"

module PlantUML::Render
  # A message to or from a diagram edge, `[` on the left and `]` on the
  # right (§8.6, `CommunicationExoTile`). It is drawn exactly as a
  # message between two lifelines, with the edge standing in for one of
  # them, so the tip and shaft offsets are `MessageTile`'s. Measured on
  # 1.2026.3 / 208af3a, 2026-10-05:
  #
  # - the edge end is the diagram's border, whatever set it (`[-> A :
  #   in`: the shaft from 10, the canvas margin; `[<- A : back`: the tip
  #   at 11, the shaft from 15);
  # - a left edge holds the participant's lifeline W = label + 24 right
  #   of body x 0, so a found message pushes the whole diagram right
  #   (T51: 35.388 = 11.388 + 24);
  # - a right edge adds no constraint; its far end is C + W, which grows
  #   the canvas when it passes the last head (`A ->] : out`: the tip at
  #   64.065 = 21.473 + 44.592 - 2).
  class ExoMessageTile < MessageTile
    def left_edge? : Bool
      {@message.from, @message.to}.any?(&.starts_with?('['))
    end

    def participant : String
      {@message.from, @message.to}.find { |e| !e.starts_with?('[') && !e.starts_with?(']') } ||
        raise Refused.new("a message between two edges", @message.line_number)
    end

    def width(ctx : Context) : Float64
      (label(ctx).try(&.width(ctx)) || 0.0) + ARROW_PADDING_X
    end

    def constrain(ctx : Context, x : XSolver) : Nil
      x.at_least_origin(ctx.column(participant).index, XSolver::Anchor::Centre, width(ctx)) if left_edge?
    end

    def extent(ctx : Context) : {Float64, Float64}?
      return nil if left_edge?
      c = ctx.column(participant).centre
      {c, c + width(ctx)}
    end

    # `CommunicationExoTile.java:138-148`: a circle at the edge's end
    # takes `diamCircle / 2 + 2` off the arrow there; a circle beside the
    # participant takes nothing (A5a, T151 e01, e02, e05).
    def edge_circle_inset(id : String, d : ArrowEnd) : Float64
      d.circle && (id.starts_with?('[') || id.starts_with?(']')) ? ArrowEnds::DIAM / 2 + 2 : 0.0
    end

    def end_x(layout : Layout, id : String) : Float64
      return edge_x(layout, true) if id.starts_with?('[')
      return edge_x(layout, false) if id.starts_with?(']')
      super
    end

    # A short message, `?` for the bracket, ends W from the lifeline: the
    # arrow is the width its constraint reserves, not stretched to the
    # border (08 §8.6, T175; `CommunicationExoTile.java:255-261`).
    private def edge_x(layout : Layout, left : Bool) : Float64
      return left ? layout.left_border : layout.right_border unless @message.short?
      c = layout.context.column(participant).x
      left ? c - width(layout.context) : c + width(layout.context)
    end

    # The label is aligned as if the edge end were W from the lifeline,
    # clamped to the border: C - W for a found message, C + W for a lost
    # one, though the arrow is drawn to the border (burl-ff S2-1; measured
    # 2026-10-05 with B at 54.4959: `[-> B : f` starts `f` at 33.0239 =
    # 54.4959 - 28.472 + 7, `foun` and longer at the border's 17;
    # `A ->] : x` under `right` at 28.473 = 21.473 + 30.877 - 7 - 6.877 -
    # 10, whatever the canvas's width).
    def label_ends(layout : Layout, s : Float64, t : Float64) : {Float64, Float64}
      return short_label_ends(s, t) if @message.short?
      w = width(layout.context)
      edge = ->(id : String) { id.starts_with?('[') || id.starts_with?(']') }
      sender, target = ends
      c = edge.call(sender) ? t : s
      # At a bar, a left edge's label stays aligned off the lifeline, not
      # the bar edge its arrow ends on; a right edge's moves with the arrow
      # (both versions, probes x5a-x5e, e0-e3, f0-f3, 2026-10-11).
      c = layout.context.column(participant).x if left_edge?
      at = left_edge? ? {layout.left_border, c - w}.max : {layout.right_border, c + w}.min
      # A circle at the edge's end moves the area's origin in, and the
      # label with it (`CommunicationExoTile.java:122-152`: textDeltaX is
      # taken before the inset; T151 e02, 2026-10-15).
      d1, d2 = drawn_ends(s, t)
      at += left_edge? ? edge_circle_inset("[", d1) : -edge_circle_inset("]", d2)
      {edge.call(sender) ? at : s, edge.call(target) ? at : t}
    end

    # A short message's label is aligned between the arrow's own ends, as
    # a message between two lifelines is (textDeltaX 0), and a circle at
    # its edge end moves that end in with the arrow (08 §8.6; T175 s11,
    # s25, s36).
    private def short_label_ends(s : Float64, t : Float64) : {Float64, Float64}
      d1, d2 = drawn_ends(s, t)
      lo = {s, t}.min + (left_edge? ? edge_circle_inset("[", d1) : 0.0)
      hi = {s, t}.max - (left_edge? ? 0.0 : edge_circle_inset("]", d2))
      {lo, hi}
    end
  end
end
