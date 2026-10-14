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

    def self.build(r : Return, index : Int32, ctx : Context) : Tile
      raise Refused.new("an arrow colour", r.line_number) if r.color
      raise Refused.new("a parallel return", r.line_number) if r.parallel?
      MessageTile.label(r.label, r.line_number)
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
