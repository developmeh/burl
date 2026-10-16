module PlantUML::Render
  # What slice 3 does not lay out, refused by name before any tile is
  # built: a create or a destroy on a found or lost message (§8.6); a
  # self-message at a bar in any shape not measured -- with `**`, a
  # two-part spec, or two bars closed at once, in either direction. A
  # created head of every kind is drawn at its row (T68 for its x; probes
  # k-* and kp-*, 2026-10-11, equal to 1.2026.8).
  module ActivationChecks
    # The loop hook draws T17, T20, T66, T67, T71 and the 2026-10-05 probes
    # (a plain self-message at a bar; a self-message closing one bar opened
    # before it, by `deactivate`, `--`, `return` or a destroy, at any depth
    # and in either direction, 2026-10-11 probes s3a-s3m). `++--` is drawn
    # as `++` then a `deactivate`, which is what both versions draw (T139;
    # 25 of 25 of burl-ff's delay `++--` diagrams byte-equal in 1.2026.8,
    # probes s0-s19).
    # Refused, unmeasured: `**`, a two-part `--++` (1.2026.8 starts its bar 8
    # below the return leg and draws the loop unshifted, s18), and closing
    # two bars at once.
    private def self.self_message_check(ctx : Context, el : Message, i : Int32, attached : Array(ActivationFold::Event)) : Nil
      if el.creates? || attached.any?(&.action.create?) || el.activation == "--++" ||
         ActivationGeometry.prior_closes(ctx, el.from, i) > 1
        raise Refused.new("a self-message at an activation bar, a create or a destroy", el.line_number)
      end
      # A leftward self-message that opens or closes a bar three deep or
      # more. Opening one: both versions end an earlier arrow at that
      # participant on the first bar's edge, however deep it is there
      # (`activate Bob` / `A -> Bob : x` / `activate Bob` / `Bob <- Bob ++`:
      # 65.473, where the shard ends it 5 further; probes c5, d2-d5,
      # 2026-10-14; burl-ff's u6f f452). Closing one: the loop's line ends 5
      # short of the shard's for each level past two (`activate B` /
      # `B -> B ++ : in1` / `activate B` / `B <- B : left` / `deactivate B`:
      # 64.473 against 69.473; burl-ff's A1, ng g297, g405 and five more).
      # Drawn: rightward (c4), two deep (d1, and A1 at depth 2), and three
      # deep with no bar opened or closed. And opening two bars at once,
      # at any depth: `A <- A : left` / `activate A` / `activate A` ends
      # the loop at 53 in 1.2026.8, 58 on the shard (burl-ff's A2, b6 x1-x3
      # and bb b266, 2026-10-14). One activation (x4) and rightward (x5)
      # are drawn. Unmeasured as a rule, so refused.
      if el.arrow.direction.right_to_left? &&
         (ActivationGeometry.own_activations(ctx, el.from, i) >= 2 ||
         (ActivationGeometry.depth(ctx, el.from, i) >= 3 &&
         (ActivationGeometry.own_activations(ctx, el.from, i) > 0 || ActivationGeometry.prior_closes(ctx, el.from, i) > 0)))
        raise Refused.new("a leftward self-message opening two bars, or opening or closing a bar three deep", el.line_number)
      end
    end

    def self.check(ctx : Context) : Nil
      create_twice_check(ctx)
      parallel_destroy_check(ctx)
      newpage_check(ctx)
      sweep_check(ctx)
      loose_check(ctx)
      event_checks(ctx)
      colour_check(ctx)
      element_checks(ctx)
    end

    # Refused by name, where the oracles draw what no rule here explains: a
    # `deactivate` and a `destroy` on a message that opens a bar while
    # another of the participant's bars is open (1.2026.8 ends the open bar
    # with the one the message opened and closed, 13 below the arrow; probe
    # d4h). Without the other bar it is drawn (T110-T113, `crosses`). Drawn
    # too: a destroy before any message (T114) and a `deactivate` before any
    # message (T115, T116). An activation after a destroy is refused
    # permanently (Paul, 2026-10-12, quirk 56: its reach is 0 in T74 and 5
    # in another shape, and no rule explains it), though `max_depth` would
    # count it.
    private def self.event_checks(ctx : Context) : Nil
      early_checks(ctx)
      anchor_checks(ctx)
      act = ctx.activation
      act.events.each do |e|
        line = ctx.diagram.elements[e.raised].line_number
        step = e.attached_to || e.raised
        if e.action.activate? && (d = ActivationGeometry.first_destroy(ctx, e.participant)) && step > (d.attached_to || d.raised)
          raise Refused.new("an activation after a destroy", line)
        end
        next unless e.action.deactivate?
        if (at = e.attached_to) && act.events.any? { |x| x.participant == e.participant && x.action.destroy? && x.attached_to == at } &&
           (own = ActivationGeometry.own_activations(ctx, e.participant, at)) > 0 && act.depth(e.participant, at) > own
          raise Refused.new("a deactivate and a destroy on a message that opens a bar while another is open", line)
        end
      end
    end

    # Life events at the edges of what is measured: a destroy after a gap,
    # and a destroy, a deactivate or an activate before any message or
    # straight after a destroy attached to nothing (2026-10-11).
    private def self.early_checks(ctx : Context) : Nil
      act = ctx.activation
      act.events.each do |e|
        line = ctx.diagram.elements[e.raised].line_number
        # A `destroy` after a `|||` gap is not its message's in 1.2026.8: with
        # no bar it draws no cross there (`crosses`), and at a bar the bar runs
        # on to the destroy (33 tall in x8, x9, x10, 2026-10-11, where T50 drops
        # it). No rule here places that end, so refused, with or without an
        # activation elsewhere.
        if e.action.destroy? && (at = e.attached_to) && act.depth(e.participant, at) > 0 &&
           (at + 1...e.raised).any? { |j| (s = ctx.diagram.elements[j].as?(Spacer)) && s.kind.gap? }
          raise Refused.new("a destroy after a ||| gap, at an activation bar", line)
        end
        # A destroy before any message is drawn in T114's shape, directly
        # after the `activate` it closes. With a tile between, 1.2026.8 draws
        # the bar to the destroy (burl-ff's u8f f252: 25 tall after `|||`;
        # f489 after a ref and a note), unmeasured, so refused.
        if e.action.destroy? && e.attachment.initial? && e.raised > 0 &&
           !((prev = ctx.diagram.elements[e.raised - 1].as?(Lifeline)) && prev.action.activate? && prev.target == e.participant)
          raise Refused.new("a destroy before any message, with something between it and its activate", line)
        end
        # The same for a `deactivate` (T115's 10 by 5 bar is the adjacent
        # shape): with a note between, 1.2026.8 runs the bar through it,
        # 35.706 tall (burl-ff's hunt 196, 2026-10-11). Refused.
        if e.action.deactivate? && e.attachment.initial? && e.raised > 0 &&
           !((prev = ctx.diagram.elements[e.raised - 1].as?(Lifeline)) && prev.target == e.participant)
          raise Refused.new("a deactivate before any message, with something between it and its activate", line)
        end
        # A standalone `activate` straight after a destroy attached to nothing:
        # 1.2026.8 opens the bar at the `activate` (burl-ff's a11f f199,
        # 23.706 tall to the next message), which the loose-start rule does
        # not give. Refused.
        if e.action.activate? && ctx.diagram.elements[e.raised].is_a?(Lifeline) &&
           (last = act.events[0...act.events.index!(e)].reverse.find(&.participant.==(e.participant))) &&
           last.action.destroy? && last.attached_to.nil?
          raise Refused.new("a standalone activate straight after a destroy attached to nothing", line)
        end
      end
    end

    # A lifeline command the fold anchors across a group edge or a page.
    private def self.anchor_checks(ctx : Context) : Nil
      ctx.activation.events.each do |e|
        line = ctx.diagram.elements[e.raised].line_number
        # The fold anchors a lifeline command on the message before a group
        # start or an else, where both versions draw it at its own place
        # inside the group (probes ga1, ga2, ga5, ga9, gd2, gd4, 2026-10-11;
        # burl-ff's delay d205 and d376). Unmeasured as a rule, so refused.
        if (at = e.attached_to) && ctx.diagram.elements[e.raised].is_a?(Lifeline | BareDeactivate) &&
           (at + 1...e.raised).any? { |j| ctx.diagram.elements[j].is_a?(GroupStart | GroupElse) }
          raise Refused.new("a lifeline command after a group start or else, on the message before it", line)
        end
        # ... and across a `newpage` (burl-ff's hunt 1238: `A -> B --++ : x` /
        # `newpage` / `activate B`, where 1.2026.8 draws no second bar at `x`).
        if (at = e.attached_to) && ctx.diagram.elements[e.raised].is_a?(Lifeline | BareDeactivate) &&
           (at + 1...e.raised).any? { |j| ctx.diagram.elements[j].is_a?(Newpage) }
          raise Refused.new("a lifeline command after a newpage, on the message before it", line)
        end
        # ... and across a `|||` or `||N||` gap or a `ref`, where 1.2026.8
        # draws an `activate` at its own place after them (`A -> Bob : m5` /
        # `||45||` / `activate Bob`: the arrow reaches the lifeline and the bar
        # starts 53 lower; probes e1, e2, f4, f7, 2026-10-14; burl-ff's u8f
        # f294), and runs a bar open across the message to a `deactivate`
        # after them (h1, h3, np508). A `deactivate` of a bar the message
        # itself opened, or with nothing open, is drawn (e4, f5, h2, h6, h7),
        # as is a divider or a note between (f1, f3); a destroy is T143's.
        if (at = e.attached_to) && ctx.diagram.elements[e.raised].is_a?(Lifeline | BareDeactivate) &&
           (at + 1...e.raised).any? { |j| ctx.diagram.elements[j].is_a?(Spacer | Ref) } &&
           (e.action.activate? || (e.action.deactivate? && open_across?(ctx, e.participant, at)))
          raise Refused.new("a lifeline command after a gap or a ref, on the message before it", line)
        end
        # A `destroy` after a note, on a message that opens the destroyed
        # participant's bar: 1.2026.8 keeps the bar, 45.706 tall, where the
        # shard drops it with T50 (`A -> B ++ : m` / `note over A : n` /
        # `destroy B`, probe n1, 2026-10-14; burl-ff's ng g28, already wrong
        # on master). With no note, a message between, no bar or a
        # `deactivate` it is drawn (n2-n5).
        if (at = e.attached_to) && e.action.destroy? && ActivationGeometry.own_activations(ctx, e.participant, at) > 0 &&
           (at + 1...e.raised).any? { |j| ctx.diagram.elements[j].is_a?(Note) }
          raise Refused.new("a destroy after a note, on a message that opens its bar", line)
        end
      end
    end

    # Whether a bar of `id` is open at message `at` without that message
    # having opened it: one open across it, which a `deactivate` anchored
    # there closes.
    private def self.open_across?(ctx : Context, id : String, at : Int32) : Bool
      ActivationGeometry.depth(ctx, id, at) > 0 &&
        ctx.activation.events.none? { |o| o.participant == id && o.action.activate? && o.attached_to == at }
    end

    # A standalone `activate` after a loose unmatched `deactivate` (Paul's
    # ruling, T105-T107, T117, T131-T133) and one before any message after a
    # `deactivate` before any message (T116) are drawn, except where
    # `loose_kind` or `quiet_start?` finds a shape no rule here explains: a
    # group edge between the loose `deactivate` and the
    # `activate`, or a second `activate` before the bar starts.
    private def self.loose_check(ctx : Context) : Nil
      ctx.activation.events.each do |e|
        next unless e.action.activate?
        line = ctx.diagram.elements[e.raised].line_number
        if ActivationGeometry.initial_restart?(ctx, e.participant, e)
          next if ActivationGeometry.quiet_start?(ctx, e.participant, e)
          raise Refused.new("a second activate before a restarted bar starts", line)
        end
        self_bar_closed_before_start(ctx, e, line)
        next if ActivationGeometry.loose_measured?(ctx, e.participant, e)
        if ActivationGeometry.loose_kind(ctx, e.participant, e) == :unmeasured
          raise Refused.new("a group edge between a deactivate with nothing active and an activate", line)
        end
        raise Refused.new("a second activate before a loose bar starts", line)
      end
    end

    # A loose bar starts past the participant's self-messages (T117). When
    # one of those opens a bar that a command closes before the loose bar
    # starts, 1.2026.8 draws a 10 by 5 bar after the loop, which no rule here
    # explains: `deactivate A` / `activate A` / `A -> A ++ : r` /
    # `deactivate A` (probe k1, 2026-10-14; burl-ff's ng g345, g453).
    # Without the closing command it is drawn (k2), as is a plain
    # self-message (k3). Refused.
    private def self.self_bar_closed_before_start(ctx : Context, e : ActivationFold::Event, line : Int32) : Nil
      id = e.participant
      return unless ActivationGeometry.loose_start?(ctx, id, e)
      stop = ActivationGeometry.next_message(ctx, id, e.raised) || ctx.diagram.elements.size
      opened = (e.raised + 1...stop).find do |j|
        (m = ctx.diagram.elements[j].as?(Message)) && m.from == id && m.to == id && ActivationGeometry.own_activations(ctx, id, j) > 0
      end
      return unless opened
      if ctx.activation.events.any? { |o| o.participant == id && (o.action.deactivate? || o.action.destroy?) && o.raised >= opened && o.raised < stop }
        raise Refused.new("a self-message opening a bar closed before a loose bar starts", line)
      end
    end

    # Activations attached to one message: nested (T129), counted at an
    # earlier `&` partner too (`arrow_depth`, T130); the shape with a note
    # between is refused (see below).
    private def self.sweep_check(ctx : Context) : Nil
      act = ctx.activation
      act.events.each do |e|
        next unless e.action.activate? && (at = e.attached_to)
        line = ctx.diagram.elements[e.raised].line_number
        # Two activations of one participant on one message are drawn as nested
        # bars (line 14); with a note between the message and the later
        # `activate` line, 1.2026.8 opens that bar elsewhere (probes m7, d272,
        # d348: 10 tall at the next tile), not explained, so refused.
        if act.events.count { |x| x.participant == e.participant && x.attached_to == at && x.action.activate? } >= 2 &&
           (at + 1...e.raised).any? { |j| ctx.diagram.elements[j].is_a?(Note) }
          raise Refused.new("an activate after a note on a message that already activates it", line)
        end
        # The same on a message of an `&` pair: with a note between, 1.2026.8
        # shifts the note as if the bar opened before it (hunt 338, an4,
        # 2026-10-11; the pair and note alone draw right, an11). Refused.
        el = ctx.diagram.elements[at]
        nxt = ctx.diagram.elements[at + 1]?
        if ((el.is_a?(Message) && el.parallel?) || (nxt.is_a?(Message) && nxt.parallel?)) &&
           (at + 1...e.raised).any? { |j| ctx.diagram.elements[j].is_a?(Note) }
          raise Refused.new("an activate after a note on a message of a parallel pair", line)
        end
      end
    end

    # Pages (slice 5): bars and crosses are clipped to each page
    # (`ActivationGeometry.page_clip`, `crosses`; T123, T124). A created head
    # 1.2026.8 draws at its creation y, clipped to the page -- a 1-pixel
    # sliver on the page before, nothing on the pages after (probes n7, n8)
    # -- which the heads do not do, so a create is refused by name.
    private def self.newpage_check(ctx : Context) : Nil
      act = ctx.activation
      return if act.creations.empty?
      if page = ctx.diagram.elements.find(&.is_a?(Newpage))
        raise Refused.new("a create in a diagram with newpage", page.line_number)
      end
    end

    # Two creates the heads do not draw as 1.2026.8 does (probes of
    # 2026-10-16), each refused on the create's own line, its `create`
    # line where it has one:
    # - a participant created a second time (`create C` twice, `A -> C **`
    #   twice, or one of each): 1.2026.8 starts its head at the first
    #   create, the heads at the last (head y 86.136 against 52.068 in
    #   probe c1; c2 and c5 alike);
    # - a participant created again after it was destroyed (`A -> C !!`,
    #   then `create C` or `D -> C **`): the shard draws a lifeline
    #   segment where 1.2026.8 draws the cross (probe e2).
    # A `create C` line and a `**` on the message it anchors to are one
    # creation (`creations` holds one entry; c6). Drawn: two participants
    # created (c3, c4), and a participant created after it merely
    # appeared (e1).
    private def self.create_twice_check(ctx : Context) : Nil
      act = ctx.activation
      return if act.creations.empty?
      destroys = act.events.select(&.action.destroy?).group_by(&.raised)
      created = Set(String).new
      destroyed = Set(String).new
      announced = {} of String => Int32
      ctx.diagram.elements.each_with_index do |el, i|
        if el.is_a?(Lifeline) && el.action.create?
          announced[el.target] = el.line_number
        elsif p = act.creations[i]?
          line = announced.delete(p) || el.line_number
          raise Refused.new("a participant created again after it was destroyed", line) if destroyed.includes?(p)
          raise Refused.new("a participant created a second time", line) unless created.add?(p)
        end
        destroys[i]?.try &.each { |e| destroyed << e.participant }
      end
    end

    # A destroy on the second message of a parallel pair: 1.2026.8 draws no
    # cross there. `A -> B : m` / `& A -> C !! : k` draws none (probe d4),
    # `A -> B !!` / `& A -> C !!` one, on B (d1), and a `destroy C` line
    # after the pair none (d7), where the shard draws each. A destroy on
    # the pair's first message (d5), destroys in sequence (d2, d3), and a
    # `destroy` line after the pair for a participant the second message
    # does not involve (d8, detached) are drawn and match. Measured
    # 2026-10-16. Named by its form: the `!!` raises the event from the
    # message itself, a `destroy` line from its own element.
    private def self.parallel_destroy_check(ctx : Context) : Nil
      elements = ctx.diagram.elements
      ctx.activation.events.each do |e|
        next unless e.action.destroy? && (at = e.attached_to)
        msg = elements[at]
        next unless msg.is_a?(Message) && msg.parallel?
        what = e.raised == at ? "a destroy on the second message of a parallel pair" : "a destroy line after the second message of a parallel pair"
        raise Refused.new(what, elements[e.raised].line_number)
      end
    end

    # A bar's `#colour` (`++ #red`, `activate B #red`) fills it (plan 318
    # slice 8; burl-3a's k8a-k8c and burl-fb, 2026-10-11: fill only, the
    # geometry an uncoloured bar's, a second `#line` colour ignored). One
    # the oracle does not draw as a colour is refused by name, not
    # dropped: a gradient (the oracle refuses it), `automatic` (it crashes).
    private def self.colour_check(ctx : Context) : Nil
      ctx.activation.events.each do |e|
        next unless (c = e.color) && Colour.parse?(c).nil?
        raise Refused.new("a coloured activation #{c}", ctx.diagram.elements[e.raised].line_number)
      end
    end

    private def self.element_checks(ctx : Context) : Nil
      act = ctx.activation
      ctx.diagram.elements.each_with_index do |el, i|
        case el
        when Message
          edge = {el.from, el.to}.any? { |e| e.starts_with?('[') || e.starts_with?(']') }
          attached = act.events.select(&.attached_to.==(i))
          if edge
            # At a bar, and with `++`, `--` or a `return`, the participant end
            # takes the §8.7 shift and the edge end stays (probes x5a-x5e,
            # g1-g14, 2026-10-11). A create or a destroy on one is not
            # measured: both versions draw it unlike burl (g6-g9, g13).
            if el.creates? || el.destroys? || act.creations.has_key?(i) || attached.any? { |e| e.action.create? || e.action.destroy? }
              raise Refused.new("a found or lost message that creates or destroys", el.line_number)
            end
          elsif el.from == el.to
            self_message_check(ctx, el, i, attached)
          end
        end
      end
    end
  end
end
