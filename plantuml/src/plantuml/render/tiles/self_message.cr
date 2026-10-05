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
        x.at_least(i, XSolver::Anchor::Centre, i - 1, XSolver::Anchor::Centre, width(ctx)) if i > 0
      elsif i + 1 < ctx.columns.size
        x.at_least(i + 1, XSolver::Anchor::Centre, i, XSolver::Anchor::Centre, width(ctx))
      end
    end

    # The loop's reach, which grows the canvas where no column holds it.
    def extent(ctx : Context) : {Float64, Float64}?
      c = ctx.column(@message.from).centre
      leftward? ? {c - width(ctx), c} : {c, c + width(ctx)}
    end

    def drawn(layout : Layout) : SelfDraw
      ctx = layout.context
      c = ctx.column(@message.from).x
      top = layout.cy(@top)
      y = top + label_height(ctx) + MessageTile::CONTACT
      low = y + LOOP_DROP
      if leftward?
        far = c - LOOP_WIDTH
        legs = [{far, y, c - 1, y}, {far, y, far, low}, {far, low, c - 2, low}]
        tip, back = c - 2, -1.0
        label_x = c - width(ctx) + MessageTile::LABEL_X
      else
        far = c + LOOP_WIDTH
        legs = [{c, y, far, y}, {far, y, far, low}, {c + 1, low, far, low}]
        tip, back = c + 1, 1.0
        label_x = c + MessageTile::LABEL_X
      end
      head = [{tip + 10 * back, low - 4}, {tip, low}, {tip + 10 * back, low + 4}, {tip + 6 * back, low}]
      runs = label(ctx).try(&.runs(ctx, label_x, top + MessageTile::LABEL_TOP, MessageTile.line_align(ctx))) || [] of TextRun
      SelfDraw.new(@message, legs, head, @message.arrow.style.dotted?, runs)
    end

    # The three legs, the head, the label (T21's order).
    def draw(layout : Layout, svg : SvgOut) : Nil
      Svg.self_message(svg.body, drawn(layout))
    end
  end

  # A self-message as drawn, on the canvas: its three legs as {x1, y1,
  # x2, y2}, the head's four points (tip second), the style, the label.
  class SelfDraw
    getter message : Message
    getter legs : Array({Float64, Float64, Float64, Float64})
    getter head : Array({Float64, Float64})
    getter? dotted : Bool
    getter labels : Array(TextRun)

    def initialize(@message, @legs, @head, @dotted, @labels)
    end
  end

  class Layout
    # Every self-message as drawn, in order.
    def self_messages : Array(SelfDraw)
      all_tiles.compact_map(&.as?(SelfMessageTile)).map(&.drawn(self))
    end
  end

  module Svg
    def self.self_message(io : IO, m : SelfDraw) : Nil
      dash = m.dotted? ? "stroke-dasharray:2,2;" : ""
      m.legs.each do |x1, y1, x2, y2|
        io << %(<line style="stroke:#181818;stroke-width:1;#{dash}" x1="#{num(x1)}" x2="#{num(x2)}" y1="#{num(y1)}" y2="#{num(y2)}"/>)
      end
      points = m.head.join(',') { |x, y| "#{num(x)},#{num(y)}" }
      io << %(<polygon fill="#181818" points="#{points}" style="stroke:#181818;stroke-width:1;"/>)
      m.labels.each { |label| text(io, label) }
    end
  end
end
