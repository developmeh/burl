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
      ActivationFold::Result.new(events, fold.answers, fold.creations, fold.exo_creations, fold.refusal)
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
      stair_hold(ctx, raw, at, c.participant, c.raised) { refuse_close(els, c) }
    end

    # The element whose step the participant's last life event raised at
    # `upto` takes, walking `getStairs` (`:276-334 @ 149874a`) from the
    # message at `at` it is attached to; nil when it takes its own tile.
    # `held_close` (a close after a gap or a ref, T186) and `noted_open` (an
    # activate after a note, T187) both read their step off this one walk.
    # A line it does not model, or a life event it cannot place, yields to
    # the caller's refusal.
    def self.stair_hold(ctx : Context, raw : Array(ActivationFold::Event), at : Int32, p : String,
                        upto : Int32, & : -> NoReturn) : Int32?
      els = ctx.diagram.elements
      m = els[at].as?(Message)
      position = m && (m.from == p || m.to == p) ? at : nil
      last = at.as(Int32?)
      # Whether the message is a `return`, whose participants this walk does
      # not read: a life event before the first gap is then refused.
      unsure = m.nil?
      seen_act = seen_deact = false
      held = nil.as(Int32?)
      (at + 1..upto).each do |j|
        case el = els[j]
        when ParticipantDecl, Skinparam, Autonumber, Autoactivate, Pragma, Scale
          next
        when Spacer, Ref
          position = nil
          unsure = false
        when Note
          yield if el.parallel?
          kind = note_event(els, j)
          next if kind.nil?
          position = nil
          unsure = false
          next if kind == :row
          last = nil
          seen_act = seen_deact = false
        when Message
          yield if el.parallel?
          unsure = false
          position = el.from == p || el.to == p ? j : nil
          last = j
          seen_act = seen_deact = false
        when Lifeline, BareDeactivate
          raw.each do |e|
            next unless e.raised == j && e.participant == p
            yield if e.action.destroy? || unsure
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
          yield
        end
      end
      held
    end

    # The element whose step opens bar `b`, when an `activate` line opens it
    # after a note, on a message that already activates the participant
    # before that note (08 A12a, T187); nil otherwise. A note ends the
    # message's run in `getStairs`, so the line steps at its own tile, below
    # the note. The message's step counts the line all the same (`nextLife`
    # passes notes), and `drawOneLevel` opens a level only at a step of
    # exactly that indent, so nothing at the message opens this bar. When
    # nothing activates the participant before the note, the message's step
    # opens the top level itself. One `activate` after the note then keeps
    # its bar at the message (A12a). With two or more, the jar also draws
    # that level from the message to the note's bottom, which
    # `ActivationChecks` refuses (`noted_phantom?`).
    def self.noted_open(ctx : Context, b : ActivationFold::Bar) : Int32?
      o = b.opening
      els = ctx.diagram.elements
      at = o.attached_to
      return nil unless at && o.action.activate? && els[o.raised].is_a?(Lifeline)
      first = first_note(els, at, o.raised) || return nil
      return nil if activates_on(ctx, o.participant, at).none? { |e| e.raised < first }
      raw = ActivationFold.fold(els).events
      stair_hold(ctx, raw, at, o.participant, o.raised) {
        raise Refused.new("an activate after a note, past a line the walk to its step does not read", els[o.raised].line_number)
      } || o.raised
    end

    # Whether `activate` line `e` follows a note on a message that activates
    # its participant only after that note, twice or more. The jar then
    # draws the top level from the message to the note's bottom, a piece no
    # bar of the fold owns (probes p05, p06, p20; pop25013's g484), so it is
    # refused by name.
    def self.noted_phantom?(ctx : Context, e : ActivationFold::Event) : Bool
      at = e.attached_to || return false
      first = first_note(ctx.diagram.elements, at, e.raised) || return false
      ons = activates_on(ctx, e.participant, at)
      ons.none? { |x| x.raised < first } && ons.size >= 2
    end

    # The first note between the message at `at` and element `upto` that
    # `getStairs` sees as a `Note` (`note_event`), if any.
    private def self.first_note(els : Array(Element), at : Int32, upto : Int32) : Int32?
      (at + 1...upto).find { |j| els[j].is_a?(Note) && note_event(els, j) == :note }
    end

    # Whether a note `getStairs` sees as a `/` row (`note_event`) lies
    # between the message at `at` and element `upto`.
    def self.row_between?(els : Array(Element), at : Int32, upto : Int32) : Bool
      (at + 1...upto).any? { |j| els[j].is_a?(Note) && note_event(els, j) == :row }
    end

    private def self.activates_on(ctx : Context, p : String, at : Int32) : Array(ActivationFold::Event)
      ctx.activation.events.select { |e| e.participant == p && e.attached_to == at && e.action.activate? }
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
