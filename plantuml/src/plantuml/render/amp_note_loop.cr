module PlantUML::Render
  # The `&` runs the picture oracle loops on (plan 1354, M9; Paul,
  # 2026-11-17, on REVIEW 1392: "Refuse them, with a reason that names
  # 1.2026.9's crash"). Since upstream 2c679666 a single note in a
  # top-level `&` run is pushed clear of the run's other tiles
  # (`PlayingSpace.ensureDisjoint`), and the pair that loops is a note over,
  # left of or right of ONE participant P, placed left of its partner, whose
  # push moves P or a column left of P: moving P moves the note's own edge,
  # and teoz's solver stops with `IllegalStateException: Infinite Loop?`.
  #
  # The model is burl-pumlcrash's (plantuml.burl note 34,
  # pumlcrash-predicate-2026-11-17.tar.gz, read off the Java at a00eddaf),
  # over the parsed diagram rather than its text:
  #
  # - Top-level tiles form runs: a tile written with `&` joins the run
  #   before it, any other starts one. A group is one tile, anchored at its
  #   first anchored child; tiles inside a group are not paired.
  # - A tile's anchor is a message's sender, a note's first participant, a
  #   `/`-merged note group's first note's, an edge message's participant.
  #   Of a pair on different anchors, the one anchored further left is left.
  # - A `/`-merged note group is never parallel (`Notes` never copies `&`).
  #   A life event (`++ -- ** !!`, or any message under `autoactivate on`)
  #   is a tile of its own that ends the run.
  # - The partner touches the participants it draws on: a message's two
  #   ends, a note's participant, a merged group's single notes'. A note over
  #   several participants reaches its ends only by half pushes, which loop
  #   or settle by width: that is MAYBE, and a MAYBE source draws (the
  #   coordinator's ruling, 2026-11-17). Only a sure loop is refused.
  #
  # Measured against the Python over pop25013's 1,179 `&` sources (M9's
  # acceptance; the table is in plan 1354). Unlike the Python, a `return`
  # is a tile here: a reply from the message the shard's activation fold
  # says it answers, back to that message's sender (burl-support measured
  # `& return` beside a note looping, 2026-11-17).
  # Dividers, delays, spacers, refs, activations, a note across and a
  # page break each end a run.
  module AmpNoteLoop
    REASON = "an & note whose run partner moves the note's own column (the picture oracle stops: Infinite Loop?)"

    # One tile of the model. `parts` are the participants it touches,
    # `halves` the ones it reaches only through a note over several.
    record Tile, kind : Symbol, anchor : String?, parts : Array(String), halves : Array(String),
      line : Int32, note_position : NotePosition? = nil, members : Array(Tile) = [] of Tile

    # Where `d` loops, as `{note line, partner line}`, or nil. `order` is
    # the column order the layout draws.
    def self.crash(d : Diagram, order : Array(String)) : {Int32, Int32}?
      runs(tiles(d)).each do |run|
        run.each_with_index do |n, i|
          next unless n.kind == :note && n.halves.empty?
          pn = n.anchor || next
          run.each_with_index do |x, j|
            next if i == j
            px = x.anchor || next
            next if px == pn
            ip, ix = order.index(pn), order.index(px)
            next unless ip && ix && ip <= ix
            reach = x.parts.compact_map { |p| order.index(p) }
            next if reach.empty?
            lo = reach.min
            return {n.line, x.line} if lo < ip || (lo == ip && n.note_position != NotePosition::LeftOf)
          end
        end
      end
      nil
    end

    private class Builder
      getter tiles = [] of {Bool, Tile}
      @depth = 0
      @autoactivate = false

      # `answers` is the activation fold's: which message each `return`
      # answers, by element index, as the shard draws it (`return` names
      # neither end; burl-support measured `& return` beside a note looping
      # on 1.2026.10, 2026-11-17).
      def initialize(@elements : Array(Element), @answers : Hash(Int32, Int32))
      end

      def add(el : Element, index : Int32) : Nil
        case el
        when GroupStart
          tiles << {el.parallel?, Tile.new(:group, nil, [] of String, [] of String, el.line_number)} if @depth == 0
          @depth += 1
        when GroupEnd
          @depth -= 1 if @depth > 0
        when Note
          note(el)
        when Message
          message(el)
        when Autoactivate
          @autoactivate = el.on?
        when Return
          answer(el, index)
        when Lifeline, Divider, Spacer, Ref, Newpage
          other(el.line_number)
        end
      end

      private def note(el : Note) : Nil
        case el.position
        when .across?
          other(el.line_number)
          return
        when .over?, .left_of?, .right_of?
        else
          return
        end
        several = el.participants.size > 1
        # A note touches its first participant, over several or not
        # (`NoteTile.getMinX`); over several it also reaches every end by
        # half pushes.
        t = Tile.new(:note, el.participants.first?, el.participants.first(1), several ? el.participants.dup : [] of String,
          el.line_number, several ? nil : el.position)
        return child(t) if @depth > 0
        if el.vmerge? && (last = tiles.last?) && last[1].kind.in?(:note, :notes)
          members = last[1].kind == :notes ? last[1].members + [t] : [last[1], t]
          singles = members.select(&.halves.empty?)
          tiles[-1] = {false, Tile.new(:notes, members.first.anchor, singles.flat_map(&.parts), members.flat_map(&.halves),
            members.first.line, members: members)}
          return
        end
        tiles << {el.parallel?, t}
      end

      private def message(el : Message) : Nil
        ends = {el.from, el.to}.reject(&.in?("[", "]"))
        t = if ends.size < 2
              Tile.new(:exo, ends.first?, ends.to_a, [] of String, el.line_number)
            else
              Tile.new(:msg, el.sender, [el.sender, el.receiver], [] of String, el.line_number)
            end
        return child(t) if @depth > 0
        tiles << {el.parallel?, t}
        life = el.activates? || el.deactivates? || el.creates? || el.destroys? || (@autoactivate && ends.size == 2)
        other(el.line_number) if life
      end

      # A `return`: a reply from the answered message's receiver to its
      # sender, which ends that activation, so a life event follows it.
      private def answer(el : Return, index : Int32) : Nil
        m = @answers[index]?.try { |k| @elements[k].as?(Message) } || return
        t = Tile.new(:msg, m.receiver, [m.receiver, m.sender], [] of String, el.line_number)
        return child(t) if @depth > 0
        tiles << {el.parallel?, t}
        other(el.line_number)
      end

      private def other(line : Int32) : Nil
        tiles << {false, Tile.new(:other, nil, [] of String, [] of String, line)} if @depth == 0
      end

      # A tile inside a top-level group joins that group's members.
      private def child(t : Tile) : Nil
        last = tiles.last? || return
        g = last[1]
        return unless g.kind == :group
        members = g.members + [t]
        tiles[-1] = {last[0], Tile.new(:group, members.compact_map(&.anchor).first?, members.flat_map(&.parts),
          members.flat_map(&.halves), g.line, members: members)}
      end
    end

    def self.tiles(d : Diagram) : Array({Bool, Tile})
      # The fold records a refusal rather than raising it (`return` with
      # nowhere to go), and a return it could not answer is no tile here.
      answers = ActivationFold.fold(d.elements).answers
      b = Builder.new(d.elements, answers)
      d.elements.each_with_index { |el, i| b.add(el, i) }
      b.tiles
    end

    def self.runs(tiles : Array({Bool, Tile})) : Array(Array(Tile))
      runs = [] of Array(Tile)
      tiles.each do |(parallel, t)|
        if parallel && (cur = runs.last?)
          cur << t
        else
          runs << [t]
        end
      end
      runs
    end

    def self.check(ctx : Context) : Nil
      order = ctx.columns.map(&.participant.id)
      if hit = crash(ctx.diagram, order)
        raise Refused.new(REASON, hit[0])
      end
    end
  end

  DiagramChecks::CONTEXT_CHECKS << ->(ctx : Context) { AmpNoteLoop.check(ctx) }
end
