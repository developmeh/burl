module PlantUML::Render
  # The lifeline commands a gap or a ref cuts from their message (08 A10,
  # T186), apart from `lifeline.cr` to keep it under burl-shape's 500 lines.
  module ActivationGeometry
    # The fold, with every `activate` or `deactivate` line that follows a
    # `|||` or `||N||` gap or a `ref` detached from the message before them
    # (08 A10, T186). 1.2026.8 attaches such an event to that message, but
    # the message's look-ahead stops at the gap or ref
    # (`LiveBoxes.nextLife`), so its level never counts the event, and the
    # event steps its bar at its own tile (`LiveBoxes.getStairs`): what a
    # detached event does here. A `destroy` stays anchored, since its cross
    # is 08 T143's rule. So does any event with a newpage, a group start or
    # an else in the span, so that `ActivationChecks` still refuses those
    # edges by name: they are unmeasured as a rule (T138, T144).
    def self.past_gaps(elements : Array(Element), fold : ActivationFold::Result) : ActivationFold::Result
      events = fold.events.map do |e|
        at = e.attached_to
        next e unless at && (e.action.activate? || e.action.deactivate?) &&
                      elements[e.raised].is_a?(Lifeline | BareDeactivate)
        span = (at + 1...e.raised).map { |j| elements[j] }
        next e if span.any? &.is_a?(Newpage | GroupStart | GroupElse)
        next e unless span.any? { |el| (s = el.as?(Spacer)) ? s.kind.gap? : el.is_a?(Ref) }
        e.copy_with(attachment: ActivationFold::Attachment::Detached, attached_to: nil)
      end
      ActivationFold::Result.new(events, fold.answers, fold.creations, fold.refusal)
    end

    # The element whose step a `deactivate` closing bar `b` after a gap or
    # a ref takes in place of its own, or nil when it takes its own (08 A10,
    # T186). 1.2026.8's `LiveBoxes.getStairs` (`:276-334 @ 149874a`) walks
    # the events with a position the gap or ref leaves null. The
    # participant's first life event past it steps at its own tile and,
    # taking that first branch, notes neither an activate nor a deactivate.
    # A later one attached to the same message moves the position only when
    # it turns the other way from one noted since the message: so a
    # `deactivate` with no `activate` noted before it keeps the step before
    # it, and does not land 5 lower as a close crowded at its own step does
    # (`crowded_close?`). After `|||` / `activate B` / `deactivate B` that
    # is B's activate's own step, and the bar has no height (support's p01).
    # A second `activate` first is noted, and both closes land 5 lower
    # (p06). Any span this walk does not model is refused by name.
    def self.held_close(ctx : Context, b : ActivationFold::Bar) : Int32?
      c = b.closing || return nil
      return nil unless c.action.deactivate? && c.attachment.detached?
      els = ctx.diagram.elements
      raw = ActivationFold.fold(els).events
      at = raw.find { |e| e.raised == c.raised && e.participant == c.participant && e.action.deactivate? }.try(&.attached_to)
      return nil unless at
      p = c.participant
      m = els[at].as?(Message)
      position = m && (m.from == p || m.to == p) ? at : nil
      last = at.as(Int32?)
      # Whether the message is a `return`, whose participants this walk does
      # not read: a life event before the first gap is then refused.
      unsure = m.nil?
      seen_act = seen_deact = false
      held = nil.as(Int32?)
      (at + 1..c.raised).each do |j|
        case el = els[j]
        when ParticipantDecl, Skinparam, Autonumber, Autoactivate, Pragma, Scale
          next
        when Spacer, Ref
          position = nil
          unsure = false
        when Note
          refuse_close(els, c) if el.parallel?
          kind = note_event(els, j)
          next if kind.nil?
          position = nil
          unsure = false
          next if kind == :row
          last = nil
          seen_act = seen_deact = false
        when Message
          refuse_close(els, c) if el.parallel?
          unsure = false
          position = el.from == p || el.to == p ? j : nil
          last = j
          seen_act = seen_deact = false
        when Lifeline, BareDeactivate
          raw.each do |e|
            next unless e.raised == j && e.participant == p
            refuse_close(els, c) if e.action.destroy? || unsure
            if position.nil? || last.nil?
              position, held = j, nil
              next
            end
            turns = (e.action.activate? && seen_deact) || (e.action.deactivate? && seen_act)
            if e.attached_to == last && !turns
              held = position
            else
              position, held = j, nil
            end
            seen_act ||= e.action.activate?
            seen_deact ||= e.action.deactivate?
          end
        else
          refuse_close(els, c)
        end
      end
      held
    end

    # Whether a `destroy` of the bar's participant follows its detached
    # `deactivate` in the same run of life-event lines, which lands the close
    # 5 lower as `crowded_close?` does (T186 d11: `A -> B ++ : m` / `ref
    # over A, B : r` / `deactivate B` / `destroy B`, 62.05 against 57.05).
    # Another participant's line between keeps it (r6); a message (r4), or
    # another participant's destroy in its place (r8), does not. It holds
    # when the fold leaves the destroy on no message, so that it draws its
    # own free-destroy row, because the message before does not involve the
    # participant (z22, z24, and z10, z12, z13 with a second bar closing
    # beside).
    def self.destroy_follows?(ctx : Context, b : ActivationFold::Bar) : Bool
      c = b.closing || return false
      return false unless c.action.deactivate? && c.attachment.detached?
      j = c.raised + 1
      while j < ctx.diagram.elements.size && life_line?(ctx.diagram.elements[j])
        return true if ctx.activation.events.any? { |e| e.raised == j && e.participant == c.participant && e.action.destroy? }
        break unless quiet_line?(ctx, j)
        j += 1
      end
      false
    end

    # The bar a close held at element `held` draws. It ends at that
    # element's step: its tile, and 5 lower when it is itself a `deactivate`
    # crowded at its own step (`crowded_close?`; h01, two closes after a gap,
    # the second ending with the first). When that is the bar's own start
    # the rect has no height, and `pieces` draws nothing of it, as
    # `LiveBoxesDrawer` draws nothing between two steps at one y (p01).
    def self.held_bar(layout : Layout, ctx : Context, tiles : Hash(Int32, Tile), b : ActivationFold::Bar,
                      x : Float64, y1 : Float64, held : Int32) : Rect
      y2 = step(layout, ctx, tiles, held)
      prior = ctx.activation.bars(b.participant).find { |o| o.closing.try(&.raised) == held }
      y2 += SAME_STEP_EXTRA if prior && prior.closing.try(&.action.deactivate?) && crowded_close?(ctx, prior)
      Rect.new(x, y1, BAR_WIDTH, y2 - y1)
    end

    # What note `j` is to `getStairs`: nil for a note on the message, which
    # is part of the message to 1.2026.8; `:row` for a `/` row, one `Notes`
    # event, which only clears the position (h09); `:note` for any other,
    # which also forgets the message and what was noted (h07, h10).
    private def self.note_event(els : Array(Element), j : Int32) : Symbol?
      el = els[j].as(Note)
      return nil if el.position.in?(NotePosition::Left, NotePosition::Right, NotePosition::Top, NotePosition::Bottom)
      el.vmerge? || els[j + 1]?.try { |x| x.is_a?(Note) && x.vmerge? } ? :row : :note
    end

    private def self.refuse_close(els : Array(Element), c : ActivationFold::Event) : NoReturn
      raise Refused.new("a deactivate after a gap or a ref, past a line the walk to its step does not read", els[c.raised].line_number)
    end
  end
end
