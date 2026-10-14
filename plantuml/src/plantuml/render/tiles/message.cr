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
      base = label_height(ctx) + TILE_EXTRA
      ([base] + ROW_HOOKS.compact_map(&.call(ctx, self))).max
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
      s0, t0 = end_x(layout, sender), end_x(layout, target)
      s = s0 + END_HOOKS.sum(&.call(ctx, self, sender, s0 < t0))
      t = t0 + END_HOOKS.sum(&.call(ctx, self, target, t0 < s0))
      top = layout.cy(@top)
      rightward = t > s
      below = below?(ctx)
      y = top + contact(ctx)
      tip, shaft, back = rightward ? {t - 2, {s, t - 6}, -1.0} : {t + 1, {t + 5, s - 1}, 1.0}
      head = [{tip + 10 * back, y - 4}, {tip, y}, {tip + 10 * back, y + 4}, {tip + 6 * back, y}]
      head.pop if MessageTile.strict?(ctx)
      label_top = below ? y + BELOW_GAP : top + LABEL_TOP
      runs, box = label_runs(ctx, label_top, label_ends(layout, s, t), rightward)
      MessageDraw.new(@message, y, shaft, head, @message.arrow.style.dotted?, runs, box)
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
    # - left (the default): x1 + 7, and 10 more when the arrow points left;
    # - right: x2 - 7 - lw, and 10 less when it points right;
    # - center: (x1 + x2 - lw) / 2;
    # - direction: left for a rightward arrow, right for a leftward one;
    #   reversedirection the mirror. Either places the BLOCK by the side it
    #   resolves to and keeps its lines left-aligned inside it, where an
    #   explicit right or center aligns the lines too (burl-ff S2-2,
    #   measured 2026-10-05: `direction`, `C -> A : two\nlonger line`,
    #   `two` at 38.473 with the block's left edge, not right-aligned).
    private def label_runs(ctx : Context, top : Float64, ends : {Float64, Float64}, rightward : Bool) : {Array(TextRun), Rect?}
      return {[] of TextRun, nil} unless l = label(ctx)
      x1, x2 = ends.min, ends.max
      lw = l.width(ctx)
      x = case align(ctx, rightward)
          when "right"  then x2 - LABEL_X - lw - (rightward ? LABEL_LEFTWARD : 0.0)
          when "center" then (x1 + x2 - lw) / 2
          else               x1 + LABEL_X + (rightward ? 0.0 : LABEL_LEFTWARD)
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

    private def align(ctx : Context, rightward : Bool) : String
      v = (ctx.skinparam("sequencemessagealignment") || TextAlignment.default(ctx) || "left").strip.downcase
      case v
      when "left", "right", "center" then v
      when "direction"               then rightward ? "left" : "right"
      when "reversedirection"        then rightward ? "right" : "left"
      else
        raise Refused.new("skinparam sequenceMessageAlign #{v}", @message.line_number)
      end
    end

    # In the body, after the heads and footboxes: the head polygon, the
    # shaft, the label (T1 p02's order).
    def draw(layout : Layout, sink : DL::Sink) : Nil
      Draw.message(sink.body, drawn(layout), layout.paints)
    end

    # What no slice draws yet of any message, self and edge ones included.
    def self.check(m : Message) : Nil
      a = m.arrow
      line = m.line_number
      raise Refused.new("a both-ways arrow", line) if a.direction.bidirectional?
      pointed, other = a.direction.left_to_right? ? {a.right_head, a.left_head} : {a.left_head, a.right_head}
      raise Refused.new("an arrow head other than ->", line) unless pointed.open? && other.none?
      raise Refused.new("an arrow decoration", line) if a.left_circle? || a.right_circle?
      raise Refused.new("an arrow colour", line) if a.color
      raise Refused.new("a hidden arrow", line) if a.hidden?
      raise Refused.new("a slanted arrow", line) unless a.inclination == 0
      raise Refused.new("an activation on a message", line) if (m.activation || m.activates? || m.deactivates? || m.creates? || m.destroys?) && !accepts_activation?
      raise Refused.new("a short message", line) if m.short?
      raise Refused.new("a multicast message", line) unless m.multicast.empty?
      raise Refused.new("a message's stereotype or link", line) if m.stereotype || m.url
      label(m.label, line)
    end

    def self.label(label : String?, line : Int32) : Nil
      return unless label
      raise Refused.new("creole or an escape in a label", line) if label.gsub("\\n", "").matches?(DiagramChecks::CREOLE)
      raise Refused.new("creole strike-through, a heading or a separator in a label", line) if DiagramChecks.creole_marks?(label, DiagramChecks::LineMarks::Block)
    end
  end

  # One message as drawn, on the canvas.
  class MessageDraw
    getter message : Message
    getter y : Float64
    getter shaft : {Float64, Float64}
    getter head : Array({Float64, Float64})
    getter? dotted : Bool
    getter labels : Array(TextRun)
    # The invisible rect a padded label draws (`MessageLabel#box`).
    getter label_box : Rect?

    def initialize(@message, @y, @shaft, @head, @dotted, @labels, @label_box = nil)
    end

    def tip_x : Float64
      @head[1][0]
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
    tile = message_tile(m, index)
    m.parallel? ? ParallelRow.join(ctx, tile, m.line_number) : tile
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
