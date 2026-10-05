module PlantUML::Render
  # A message between two different columns (A5, A6): plan 318 slice 1
  # draws it either way, solid or dotted, with a plain head and at most
  # a one-line label. Anything else about a message is refused here, by
  # name, until the slice that draws it lifts the refusal.
  class MessageTile < Tile
    MESSAGE_SIZE    = 13.0 # a message's label, in points
    ARROW_PADDING_X = 24.0 # A5: label padding 7 + 7, plus arrowDeltaX 10
    TILE_EXTRA      = 14.0 # A5: a message tile is lh + 14 (T5, T6)
    CONTACT         =  6.0 # A5: the arrow is lh + 6 below the tile's top (T3)
    LABEL_TOP       =  4.0 # A5: the label's first line starts 4 below the tile's top
    LABEL_X         =  7.0 # A6: the label's left edge, from the arrow's left end
    LABEL_LEFTWARD  = 10.0 # A6: and 10 more when the arrow points left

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

    def label_height(ctx : Context) : Float64
      @message.label ? ctx.measure.line_height(MESSAGE_SIZE) : 0.0
    end

    def height(ctx : Context) : Float64
      label_height(ctx) + TILE_EXTRA
    end

    # A5's W, the label's width plus 24, holds the two lifelines apart.
    def constrain(ctx : Context, x : XSolver) : Nil
      a, b = ends.map { |id| ctx.column(id).index }
      w = (label = @message.label) ? ctx.measure.width(label, MESSAGE_SIZE) + ARROW_PADDING_X : ARROW_PADDING_X
      lo, hi = {a, b}.min, {a, b}.max
      x.at_least(hi, XSolver::Anchor::Centre, lo, XSolver::Anchor::Centre, w)
    end

    # The arrow as drawn, on the canvas: its y, the shaft's x span, the
    # head's four points (tip second) and the label. Left to right, the
    # shaft runs from the source lifeline to 6 short of the target's and
    # the tip stops 2 short (T3). Right to left, the shaft runs from 5
    # past the target's lifeline to 1 short of the source's and the tip
    # stops 1 past the target (measured 2026-10-04, `B -> A : back`: tip
    # 22.473, shaft 26.473..72.943, lifelines 21.473 and 73.943). The
    # head is 10 long and 8 tall, its notch 6 back from the tip.
    def drawn(layout : Layout) : MessageDraw
      ctx = layout.context
      sender, target = ends
      s, t = ctx.column(sender).x, ctx.column(target).x
      top = layout.cy(@top)
      y = top + label_height(ctx) + CONTACT
      rightward = t > s
      tip, shaft, back = rightward ? {t - 2, {s, t - 6}, -1.0} : {t + 1, {t + 5, s - 1}, 1.0}
      head = [{tip + 10 * back, y - 4}, {tip, y}, {tip + 10 * back, y + 4}, {tip + 6 * back, y}]
      MessageDraw.new(@message, y, shaft, head, @message.arrow.style.dotted?, label(ctx, top, {s, t}.min, rightward))
    end

    # A6, default alignment: the label starts 7 right of the arrow's
    # left end, 10 more when it points left, and its baseline is the
    # tile's top + 4 + ascent (T1 p02: 52.068 + 4 + 13.897 = 69.965).
    private def label(ctx : Context, top : Float64, left : Float64, rightward : Bool) : TextRun?
      return nil unless text = @message.label
      x = left + LABEL_X + (rightward ? 0.0 : LABEL_LEFTWARD)
      y = top + LABEL_TOP + ctx.measure.ascent(MESSAGE_SIZE)
      TextRun.new(text, x, y, ctx.measure.width(text, MESSAGE_SIZE), MESSAGE_SIZE)
    end

    # In the body, after the heads and footboxes: the head polygon, the
    # shaft, the label (T1 p02's order).
    def draw(layout : Layout, svg : SvgOut) : Nil
      Svg.message(svg.body, drawn(layout))
    end

    # What slice 1 refuses of a message.
    def self.check(m : Message) : Nil
      a = m.arrow
      line = m.line_number
      raise Refused.new("a self-message", line) if m.from == m.to
      raise Refused.new("a found or lost message", line) if {m.from, m.to}.any? { |e| e.starts_with?('[') || e.starts_with?(']') }
      raise Refused.new("a both-ways arrow", line) if a.direction.bidirectional?
      pointed, other = a.direction.left_to_right? ? {a.right_head, a.left_head} : {a.left_head, a.right_head}
      raise Refused.new("an arrow head other than ->", line) unless pointed.open? && other.none?
      raise Refused.new("an arrow decoration", line) if a.left_circle? || a.right_circle?
      raise Refused.new("an arrow colour", line) if a.color
      raise Refused.new("a hidden arrow", line) if a.hidden?
      raise Refused.new("a slanted arrow", line) unless a.inclination == 0
      raise Refused.new("an activation on a message", line) if m.activation || m.activates? || m.deactivates? || m.creates? || m.destroys?
      raise Refused.new("a short or parallel message", line) if m.short? || m.parallel?
      raise Refused.new("a multicast message", line) unless m.multicast.empty?
      raise Refused.new("a message's stereotype or link", line) if m.stereotype || m.url
      label(m.label, line)
    end

    private def self.label(label : String?, line : Int32) : Nil
      return unless label
      raise Refused.new("a multi-line label", line) if label.includes?("\\n") || label.includes?('\n')
      raise Refused.new("creole or an escape in a label", line) if label.matches?(DiagramChecks::CREOLE)
    end
  end

  # One message as drawn, on the canvas.
  class MessageDraw
    getter message : Message
    getter y : Float64
    getter shaft : {Float64, Float64}
    getter head : Array({Float64, Float64})
    getter? dotted : Bool
    getter label : TextRun?

    def initialize(@message, @y, @shaft, @head, @dotted, @label)
    end

    def tip_x : Float64
      @head[1][0]
    end
  end

  class Layout
    # Every message as drawn, in order.
    def messages : Array(MessageDraw)
      all = [] of Tile
      @tiles.each { |t| t.each_tile { |u| all << u } }
      all.compact_map(&.as?(MessageTile)).map(&.drawn(self))
    end
  end

  Tiles.register(Message) do |el, index, _ctx|
    m = el.as(Message)
    MessageTile.check(m)
    MessageTile.new(m, index)
  end
end
