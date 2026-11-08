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
  # column are drawn (`A -> B` with `& B -> C`). A note is never pushed:
  # the push skips a tile with no participant to anchor it, so two notes,
  # or a note and a message, may overlap (alike under 1.2026.3 and
  # 1.2026.8). A group in a row is laid out as 1.2026.8 does (ruling I;
  # T80; `constrain`). A self-message or an edge message in a row is
  # refused, and so is a member after any other kind of tile: the versions
  # differ there.
  class ParallelRow < Tile
    def initialize(first : Tile)
      super(first.element, first.index)
      @children << first
    end

    # The row's contact line: its members' largest, or the top for a row
    # of groups, which have none.
    def contact(ctx : Context) : Float64
      @children.compact_map(&.contact(ctx)).max? || 0.0
    end

    # Each member's top, from the row's: a member with a contact on the
    # row's contact line; a group at the top of the member before it, as
    # 1.2026.8 chains a `&` group on the previous tile's min (T80).
    private def offsets(ctx : Context) : Array(Float64)
      c = contact(ctx)
      before = 0.0
      @children.map { |t| before = (k = t.contact(ctx)) ? c - k : before }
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
        row = ParallelRow.new(prev)
        row.children << tile
        ctx.replace_last(row)
      end
      nil
    end
  end
end
