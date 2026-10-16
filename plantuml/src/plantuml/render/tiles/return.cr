module PlantUML::Render
  # `return` (plan 318 slice 3b, 08 A10 and T18): the reply to the message
  # whose bar it closes, drawn exactly as a dotted message from that
  # message's receiver back to its sender, with its row, label and arrow
  # ends a message's. Measured 2026-10-05 on 1.2026.3 and 1.2026.8 alike:
  # T18, and r2 reproducing T16's `C --> B -- : z` to the digit; a return
  # with no bar to close (r4) and one after `autoactivate on` (r6) draw
  # the same arrow, and an unlabelled one is an unlabelled message's row.
  module ReturnTiles
    DOTTED = Arrow.new("-->", LineStyle::Dotted, Head::None, Head::Open, Direction::LeftToRight, nil)
    # The reply to a leftward self-message loops on the left as the call
    # did (`A <- A ++ : left` / `return r`, both versions; probes r0, r1,
    # r3, r6, 2026-10-14; burl-ff's ng g145, g216), where a reply drawn
    # with `DOTTED` would loop on the right.
    DOTTED_LEFT = Arrow.new("<--", LineStyle::Dotted, Head::Open, Head::None, Direction::RightToLeft, nil)

    # The reply's {returner, caller}: the answered message's receiver and
    # sender, swapped once more for each return a return answers.
    def self.ends(ctx : Context, index : Int32) : {String, String}
      answered = ctx.activation.answers[index]? || raise Refused.new("a return with nothing to answer", ctx.diagram.elements[index].line_number)
      case el = ctx.diagram.elements[answered]
      when Message
        {el.receiver, el.sender}
      when Return
        caller, returner = ends(ctx, answered)
        {returner, caller}
      else
        raise Refused.new("a return answering element #{answered + 1}", ctx.diagram.elements[index].line_number)
      end
    end

    # The message a return's arrow is taken from: the one it answers, or,
    # for a return answering a return, the message that one answers.
    def self.root(ctx : Context, index : Int32) : Message?
      answered = ctx.activation.answers[index]?
      return nil unless answered
      case el = ctx.diagram.elements[answered]
      when Message then el
      when Return  then root(ctx, answered)
      end
    end

    # 1.2026.8's return reuses the answered message's whole arrow, its
    # heads, halves, circles and colour, made dotted and reversed
    # (`CommandReturn.java:120-135 @ 149874a`). Only the plain `->` is
    # drawn here; any other is refused at the return's line until the
    # return draws the answered arrow (burl-3a, 2026-10-15: drawn plain
    # on master be9ae61e, a wrong picture).
    def self.plain?(m : Message) : Bool
      a, b = ArrowEnd.sender_receiver(m.arrow)
      a.plain? && b.full_normal? && !b.circle
    end

    def self.build(r : Return, index : Int32, ctx : Context) : Tile
      raise Refused.new("an arrow colour", r.line_number) if r.color
      raise Refused.new("a parallel return", r.line_number) if r.parallel?
      MessageTile.label(r.label, r.line_number)
      if (answered_message = root(ctx, index)) && !plain?(answered_message)
        raise Refused.new("a return answering a message with an arrow head other than ->", r.line_number)
      end
      returner, caller = ends(ctx, index)
      answered = ctx.diagram.elements[ctx.activation.answers[index]].as?(Message)
      arrow = answered && answered.from == answered.to && answered.arrow.direction.right_to_left? ? DOTTED_LEFT : DOTTED
      m = Message.new(r.line_number, r.source, returner, caller, arrow, r.label)
      Render.message_tile(m, index)
    end
  end

  Tiles.register(Return) { |el, index, ctx| ReturnTiles.build(el.as(Return), index, ctx) }

  # A return is a message tile, so its label reads `ArrowFontSize` and
  # `defaultFontSize` as a message's does (`Label`; probes fs5, fs6).
  FontSizes.honours(Return)
end
