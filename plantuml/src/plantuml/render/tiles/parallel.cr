require "./message"

module PlantUML::Render
  # Messages, notes and groups written `& A -> C : y`, `& note over C : n`
  # or `& alt x` after another, laid out in one row (§8.14, T58). Measured on
  # 1.2026.3 / 208af3a, 2026-10-05:
  #
  # - every member's arrow is on one contact line, the largest member
  #   contact, and each member keeps its own contact from that line
  #   (`A -> B : one` with `& C -> D : a two\nline`: both arrows at
  #   93.4799, `one`'s baseline at 87.6709);
  # - the row is that contact plus the largest part of a member below its
  #   own arrow;
  # - a note's contact is half its height, whatever its shape
  #   (`NoteTile#contact`; 08 T79). `/` is not `&`: see `NotesRow` (T81).
  #
  # Two parallel arrows whose column spans overlap are pushed apart in x
  # by 1.2026.8 only (`PlayingSpace.ensureDisjoint`, v1.2026.8), and only
  # among the diagram's top-level tiles, from the sender's column (a
  # message's `getParticipant1`): a pair inside a group is not pushed,
  # nor is a pair with one sender, so both are drawn as written (burl-44,
  # 2026-10-11: 170 of 171 overlapping pairs in groups and 175 of 175
  # one-sender pairs at the top level equal 1.2026.8; the one other is a
  # canvas a pixel wide without the `&` too). A top-level pair from two
  # senders asks the right one's left end to clear the left one's right
  # end, which its own columns' order contradicts: 1.2026.8 widens such a
  # diagram (106 of 109), so it is refused. Spans that only touch at a
  # column are drawn (`A -> B` with `& B -> C`). Since 1.2026.9 a note in
  # a top-level row is pushed too, anchored at its first participant
  # (`push_notes`), and a note can be stacked below the row (`stacked`;
  # upstream 2c679666, read at a00eddaf). A group in a row is laid out as
  # 1.2026.8 does (ruling I; T80; `constrain`). A self-message or an edge
  # message in a row is refused, and so is a member after any other kind
  # of tile: the versions differ there.
  class ParallelRow < Tile
    # Built among the diagram's own tiles, not a group's: only those are
    # pushed apart (`PlayingSpace.addParallelSiblingDisjointConstraints`).
    getter? top_level : Bool

    def initialize(first : Tile, @top_level : Bool)
      super(first.element, first.index)
      @children << first
    end

    # The row's contact line: its members' largest, or the top for a row
    # of groups, which have none. A stacked note has no say in it.
    def contact(ctx : Context) : Float64
      @children.zip(stacked(ctx)).compact_map { |t, s| t.contact(ctx) unless s }.max? || 0.0
    end

    # Which members are stacked below the run rather than set on its
    # contact line (upstream 2c679666, `NoteTile`'s constructor, read at
    # a00eddaf). A free note's footprint is its first participant and its
    # position, `over` one participant and `over` several being different
    # positions. The run remembers the footprints of the notes it has
    # passed through, and a `&` note whose footprint is already there is
    # stacked. Only a note carries that memory on to the next tile, so any
    # other member forgets it: in `note over A` / `& A -> B` / `& note over
    # A`, the second note is set on the line, overlapping the first, as
    # 1.2026.8 drew it (probe s2, 2026-11-17).
    def stacked(ctx : Context) : Array(Bool)
      seen : Set({String, Symbol})? = nil
      @children.map_with_index do |t, i|
        fp = ParallelRow.footprint(ctx, t)
        unless fp
          seen = nil
          next false
        end
        known = seen
        next true if i > 0 && known && known.includes?(fp)
        seen = (i > 0 && known ? known.dup : Set({String, Symbol}).new) << fp
        false
      end
    end

    # A note's footprint, or nil for any other tile and for a note written
    # against a message, a ref or a self-message, which is drawn by another
    # tile. A `note across` names no participant: the jar gives it the
    # first column's and counts it as over several, so `note across` /
    # `& note over A, C` stacks when A is the first column (`TileBuilder`,
    # read at a00eddaf; burl-support's across4, 2026-11-17).
    def self.footprint(ctx : Context, t : Tile) : {String, Symbol}?
      return nil unless t.is_a?(NoteTile) && t.free?
      n = t.note
      return {ctx.columns.first.participant.id, :over_several} if n.position.across?
      kind = case n.position
             when .over?     then n.participants.size > 1 ? :over_several : :over
             when .left_of?  then :left_of
             when .right_of? then :right_of
             else                 return nil
             end
      {n.participants.first, kind}
    end

    # Each member's top, from the row's: a member with a contact on the
    # row's contact line; a group at the top of the member before it, as
    # 1.2026.8 chains a `&` group on the previous tile's min (T80); a
    # stacked note at the bottom of everything before it in the run
    # (`YGauge.createPropagating`, whose min is the previous gauge's max).
    private def offsets(ctx : Context) : Array(Float64)
      c = contact(ctx)
      before = 0.0
      bottom = 0.0
      @children.zip(stacked(ctx)).map do |t, s|
        before = if s
                   bottom
                 elsif k = t.contact(ctx)
                   c - k
                 else
                   before
                 end
        bottom = {bottom, before + t.height(ctx)}.max
        before
      end
    end

    def height(ctx : Context) : Float64
      @children.zip(offsets(ctx)).max_of { |t, o| o + t.height(ctx) }
    end

    def place(ctx : Context, top : Float64) : Float64
      @top = top
      @children.zip(offsets(ctx)).each do |t, o|
        t.is_a?(GroupTile) || t.is_a?(NotesRow) ? t.place(ctx, top + o) : (t.top = top + o)
      end
      height(ctx)
    end

    def draw(layout : Layout, sink : DL::Sink) : Nil
      @children.each(&.draw(layout, sink))
    end

    # 1.2026.8's push (`PlayingSpace.java:163-293`, T80), for a row with a
    # group in it: of two members, the one further right starts at least
    # where the other ends, by their x extents (a group's frame less 3 and
    # plus 9, a message's two ends). Members whose columns meet are
    # refused: the push then moves a column the other member is drawn
    # from, and 1.2026.8's frame keeps a stale width (T80's g5, g7).
    def constrain(ctx : Context, x : XSolver) : Nil
      push_notes(ctx, x) if top_level?
      return unless @children.any?(GroupTile)
      @children.each_with_index do |a, i|
        @children.each(within: (i + 1)..) do |b|
          next unless a.is_a?(GroupTile) || b.is_a?(GroupTile)
          ra, rb = ParallelRow.columns(ctx, a), ParallelRow.columns(ctx, b)
          next unless ra && rb
          left, right = if ra[1] < rb[0]
                          {a, b}
                        elsif rb[1] < ra[0]
                          {b, a}
                        else
                          raise Refused.new("parallel members that share a column", b.element.line_number)
                        end
          # G2 (burl-ff): 1.2026.8 reads the left member's `getMaxX` once,
          # a `RealMax` that caches its first value, when the push is first
          # applied. If its columns are not yet where they end up then
          # (`opt` / `A -> B : m` / `D -> B` / `end` / `& loop 2` / `F -> E`:
          # D still 3.13 short), it draws that member's frame narrower and
          # pushes by the stale width. That is the solver's order, so such
          # a row is refused rather than drawn either way. The read is
          # 1.2026.8's own (`reach`'s `first_pass`): a message's max runs
          # ahead of a column its label has not pushed yet, so it can be
          # final while that column is not (G2: group-33 of burl-ff's
          # amp2, D still 85 short, read at its final 296.398, traced in
          # the jar's `RealMax` on 2026-10-11).
          line = right.element.line_number
          x.first_read(-> { ParallelRow.reach(ctx, left, first_pass: true)[1] }) do |early|
            final = ParallelRow.reach(ctx, left)[1]
            next if (early - final).abs <= 1e-6
            # A group draws its frame from that cached width, so a stale
            # one always shows; a message's only shows if the push binds.
            binds = (ParallelRow.reach(ctx, right)[0] - final).abs <= 1e-6
            raise Refused.new("a & row whose earlier member 1.2026.8 measures before its columns settle", line) if left.is_a?(GroupTile) || binds
          end
          lo = ParallelRow.columns(ctx, right).not_nil![0]
          x.at_least_x(lo, XSolver::Anchor::Centre) do
            ctx.columns[lo].centre + ParallelRow.reach(ctx, left)[1] - ParallelRow.reach(ctx, right)[0]
          end
        end
      end
    end

    # 1.2026.10's push for a top-level run with a note in it (upstream
    # 2c679666: `PlayingSpace.ensureDisjoint` and `findAnchorLivingSpace`,
    # read at a00eddaf). Every `&` member is pushed against every member
    # before it in the run. Each member has one anchor participant: a
    # message its sender, a note its first participant, a `/` row its first
    # note's. Two members on one anchor are not pushed. Otherwise the member
    # anchored further left stays, and the other's left edge (`getMinX`) is
    # pushed to the first one's right edge (`getMaxX`). A pair of messages is
    # left to `join`'s refusal, as before.
    private def push_notes(ctx : Context, x : XSolver) : Nil
      @children.each_with_index do |a, i|
        @children.each(within: (i + 1)..) do |b|
          next unless a.is_a?(NoteTile) || a.is_a?(NotesRow) || b.is_a?(NoteTile) || b.is_a?(NotesRow)
          pa, pb = ParallelRow.anchor(ctx, a), ParallelRow.anchor(ctx, b)
          next unless pa && pb && pa != pb
          left, right = pa < pb ? {a, b} : {b, a}
          push(ctx, x, left, right, b.element.line_number)
        end
      end
    end

    private def push(ctx : Context, x : XSolver, left : Tile, right : Tile, line : Int32) : Nil
      # A single note's right edge is read live. Any other edge is a
      # `RealMax`, which keeps the first value it is read at (G2, above),
      # and the push is by that value.
      edge = if left.is_a?(NoteTile) && left.note.participants.size == 1
               -> { ParallelRow.max_x(ctx, left) }
             else
               kept = x.kept(-> { ParallelRow.max_x(ctx, left) })
               -> { kept.value }
             end
      case right
      when NoteTile then push_note(ctx, x, right, edge, line)
      when NotesRow
        # `NotesTile.getMinX` is a `RealMin` of its notes' left edges, and
        # pushing it pushes each of them.
        right.children.each { |n| push_note(ctx, x, n.as(NoteTile), edge, line) }
      else
        col = right.as(MessageTile).span(ctx)[0]
        x.at_least_x(col, XSolver::Anchor::Centre) { edge.call }
      end
    end

    # A note's left edge pushed to `edge`. A note on one participant moves
    # with that participant's lifeline. A note over several is centred
    # between two (`RealMiddle2`), and a push moves both by half the
    # shortfall (`XSolver#together`), by the width it had when the push was
    # registered. Alone, such a note's `getMinX` is also its first
    # participant's head left edge (`NoteTile.getMinX`), pushed in the same
    # step; in a `/` row it is not (`NotesTile.getX`).
    private def push_note(ctx : Context, x : XSolver, n : NoteTile, edge : -> Float64, line : Int32) : Nil
      if n.note.participants.size > 1
        a, b = n.note.participants.first(2).map { |p| ctx.column(p).index }
        half = (n.merged_row? ? n.preferred_width(ctx) : n.registered_width(ctx)) / 2
        x.together({a, b}.min, {a, b}.max, line) { edge.call + half }
        x.at_least_x(a, XSolver::Anchor::Left) { edge.call } unless n.merged_row?
      else
        col = ctx.column(n.note.participants.first).index
        x.at_least_x(col, XSolver::Anchor::Centre) { ctx.columns[col].centre + edge.call - n.span(ctx)[0] }
      end
    end

    # The participant column a member is anchored at, or nil for a member
    # with none.
    def self.anchor(ctx : Context, t : Tile) : Int32?
      case t
      when NoteTile then t.free? && (p = t.note.participants.first?) ? ctx.column(p).index : nil
      when NotesRow then t.children.first.as(NoteTile).note.participants.first?.try { |id| ctx.column(id).index }
      else               message?(t) ? ctx.column(t.as(MessageTile).ends[0]).index : nil
      end
    end

    # A member's right edge as the push reads it: a single note's box, a
    # note over several or a `/` row as `extent` and `span` measure them.
    # A message's is its right end, or its left end plus its arrow's width
    # if that is further (`CommunicationTile.getMaxX`). Which end is left is
    # fixed by column order when the push is registered, not by where the
    # columns are when it is read: mid-pass, a column can sit left of the
    # one before it. A trace of 1.2026.10 on amp2 note-168 (`C -> B : m` /
    # `& note over A, C` / `& note over D`, 2026-11-17) read B + 36.155 =
    # 128.23 with C still at 80.651.
    def self.max_x(ctx : Context, t : Tile) : Float64
      case t
      when NoteTile then t.note.participants.size > 1 ? t.extent(ctx).not_nil![1] : t.span(ctx)[1]
      when NotesRow then t.children.max_of(&.as(NoteTile).span(ctx)[1])
      else
        m = t.as(MessageTile)
        lo, hi = m.span(ctx)
        {ctx.columns[hi].centre, ctx.columns[lo].centre + m.component_width(ctx)}.max
      end
    end

    # The columns a member is drawn from, lowest and highest; nil for an
    # empty group, which the push skips (it has nothing to anchor it).
    def self.columns(ctx : Context, t : Tile) : {Int32, Int32}?
      case t
      when GroupTile   then (cols = t.touched(ctx)).empty? ? nil : {cols.min, cols.max}
      when MessageTile then t.span(ctx)
      end
    end

    # A member's x extent, as the push reads it: `getMinX`/`getMaxX`.
    # `first_pass`: as 1.2026.8 reads it while its columns still move
    # (`GroupTile.child_span`): a message's max is also its left end plus
    # its arrow's width.
    def self.reach(ctx : Context, t : Tile, first_pass = false) : {Float64, Float64}
      case t
      when GroupTile then t.extent(ctx, first_pass)
      else
        m = t.as(MessageTile)
        xs = m.ends.map { |id| ctx.column(id).centre }
        {xs.min, first_pass ? {xs.max, xs.min + m.component_width(ctx)}.max : xs.max}
      end
    end

    # What a tile is called in a refusal of a row it cannot join.
    private def self.kind(t : Tile) : String
      case t
      when SelfMessageTile, ExoMessageTile then "a self or edge message"
      when GroupTile                       then "a group"
      when NoteTile                        then "a note"
      when DividerTile                     then "a divider"
      when DelayTile                       then "a delay"
      when GapTile                         then "a gap"
      when RefTile                         then "a ref"
      when NewpageTile                     then "a newpage"
      when AttachedRow                     then "a note against a message"
      when NotesRow                        then "/ notes"
      else                                      "this element"
      end
    end

    private def self.message?(t : Tile) : Bool
      t.class == MessageTile
    end

    # Joins `tile` to the row the previous tile is in, or starts one with
    # it; the builder returns nil, since the row is already in place. A
    # message or a note joins messages, notes and, outside a group, a `/`
    # row (T195); a group joins messages and groups. A member after a
    # group, or a group after a note, is refused: the versions differ
    # there, or 1.2026.8 lets the next row overlap the group (T80's g3,
    # g15, g9). So is a member after a `/` row in a group: the shard draws
    # such a row's columns 19 left of 1.2026.8's, with or without the `&`
    # (measured 2026-11-07, probes g01 and g02 on bef195f7).
    def self.join(ctx : Context, tile : Tile, line : Int32) : Tile?
      prev = ctx.last_tile || raise Refused.new("a parallel message with nothing before it", line)
      members = prev.is_a?(ParallelRow) ? prev.children : [prev]
      ([tile] + members).each do |t|
        raise Refused.new("a parallel self or edge message", line) if t.is_a?(SelfMessageTile) || t.is_a?(ExoMessageTile)
      end
      members.each do |t|
        if tile.is_a?(GroupTile)
          raise Refused.new("a parallel group after #{kind(t)}", line) unless message?(t) || t.is_a?(GroupTile)
        else
          joins = message?(t) || t.is_a?(NoteTile) || (t.is_a?(NotesRow) && !ctx.nested?)
          raise Refused.new("a parallel message or note after #{kind(t)}", line) unless joins
        end
      end
      if (mt = tile.as?(MessageTile)) && message?(mt) && !ctx.nested?
        lo, hi = mt.span(ctx)
        members.each do |t|
          next unless message?(t)
          a, b = t.as(MessageTile).span(ctx)
          next if hi <= a || b <= lo || t.as(MessageTile).ends[0] == mt.ends[0]
          raise Refused.new("parallel messages from different senders whose spans overlap", line)
        end
      end
      if prev.is_a?(ParallelRow)
        prev.children << tile
      else
        row = ParallelRow.new(prev, !ctx.nested?)
        row.children << tile
        ctx.replace_last(row)
      end
      nil
    end
  end
end
