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

    # 1.2026.8's return reuses the answered message's whole arrow (08
    # A5b, T154; `CommandReturn.java:109-135 @ 149874a`): its heads,
    # halves, circles and colour, made dotted, from the returner to the
    # caller. Java keeps the configuration and swaps the participants, so
    # the answered message's sender-end dressing goes to the return's
    # sender (the returner) and its receiver-end dressing to the caller.
    # A self-message keeps its own arrow, loop side included. `return #c`
    # replaces only the colour. Before 2026-10-15 this was drawn plain (a
    # wrong picture on be9ae61e) and then refused by name (5d62fef2).
    def self.arrow_for(r : Return, root : Message?) : Arrow
      colour = r.color
      return Arrow.new("-->", LineStyle::Dotted, Head::None, Head::Open, Direction::LeftToRight, colour) unless root
      a = root.arrow
      colour ||= a.color
      if root.self_message?
        return Arrow.new("-->", LineStyle::Dotted, a.left_head, a.right_head, a.direction, colour,
          a.left_circle?, a.right_circle?, left_part: a.left_part, right_part: a.right_part)
      end
      # ... and its slant (A5d, T176 s15): the whole configuration is reused.
      rtl = a.direction.right_to_left?
      Arrow.new("-->", LineStyle::Dotted,
        rtl ? a.right_head : a.left_head, rtl ? a.left_head : a.right_head,
        a.direction.bidirectional? ? Direction::Bidirectional : Direction::LeftToRight, colour,
        rtl ? a.right_circle? : a.left_circle?, rtl ? a.left_circle? : a.right_circle?,
        inclination: a.inclination, left_part: rtl ? a.right_part : a.left_part, right_part: rtl ? a.left_part : a.right_part)
    end

    def self.build(r : Return, index : Int32, ctx : Context) : Tile
      raise Refused.new("a parallel return", r.line_number) if r.parallel?
      MessageTile.label(r.label, r.line_number)
      returner, caller = ends(ctx, index)
      m = Message.new(r.line_number, r.source, returner, caller, arrow_for(r, root(ctx, index)), r.label)
      Render.message_tile(m, index)
    end
  end

  Tiles.register(Return) { |el, index, ctx| ReturnTiles.build(el.as(Return), index, ctx) }

  # A return is a message tile, so its label reads `ArrowFontSize` and
  # `defaultFontSize` as a message's does (`Label`; probes fs5, fs6).
  FontSizes.honours(Return)
end
