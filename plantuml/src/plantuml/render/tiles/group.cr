module PlantUML::Render
  # A group as drawn, on the canvas: its frame, its tab's text and its
  # else lines, which the ref readers and the SVG both use.
  record GroupDraw, frame : Rect, tab : Rect, keyword : Array(TextRun), second : Array(TextRun)?, elses : Array({Float64, Array(TextRun)?})

  # A group (08-layout.md §8.9, A14-A16): one tile containing its
  # children's tiles. Its builder opens it on the context and its `end`
  # closes it, so tiles nest as the group fold pairs them (05, *The
  # group fold*); a group left open at the end is closed there, as teoz
  # draws it (05 D8, T20).
  #
  # Geometry is 1.2026.8's where the two versions differ (Paul, ruling I):
  # the column after a group is pushed clear of its frame (T41), and an
  # `else` is a 20.982 tile with its line 1 below its top (T37). The SVG
  # is drawn in 1.2026.3's conventions, the ones slice 1 draws in.
  class GroupTile < Tile
    KEYWORD_SIZE = 13.0 # the tab's text, bold (`plantuml.skin:123-129`)
    LABEL_SIZE   = 11.0 # the bracketed second label, bold
    MARGIN_X     = 16.0 # A15: the frame around its children
    OUTER_LEFT   =  3.0 # A15: a nested frame's extent, left
    OUTER_RIGHT  =  9.0 # A15: and right
    MARGIN_Y     =  4.0 # A15: the frame starts 4 below the tile's top
    BODY_GAP     = 10.0 # A15: header to the first child, and body to bottom
    TILE_EXTRA   = 28.0 # A15: the tile is hh + body + 20 + 8
    TAB_LEFT     = 15.0 # A14: the tab's padding (1, 30, 1, 15)
    TAB_RIGHT    = 30.0
    TAB_CUT      = 10.0 # A14: the tab's lower-right corner, cut 10 x 10
    SECOND_GAP   = 15.0 # A14: the second label starts 15 right of the tab
    CLEARANCE    = 25.0 # MARGINX + EXTERNAL_MARGINX2 (`GroupingTile.java:425`)

    getter start : GroupStart
    @body = 0.0

    def initialize(@start, index)
      super(@start, index)
    end

    # The tab's text and the bracketed second label (A14, 05 G8, G9):
    # `group` shows its first label, or the word `group`; every other
    # keyword shows itself, and its label in brackets.
    def keyword : String
      @start.kind.group? ? (@start.label || "group") : @start.kind.keyword
    end

    def second : String?
      (@start.kind.group? ? @start.secondary_label : @start.label).try { |l| "[#{l}]" }
    end

    # Under `skinparam padding N` (`TextPadding`) the keyword's block, the
    # second label's and an else label's are each 2N larger, each text N
    # further in. The second label's room below the tab grows with it, so
    # the body starts 4N lower: 19.982 at N = 5 for `group g [lbl]`
    # (measured 2026-10-15 on 1.2026.8).
    def self.pad(ctx : Context) : Float64
      TextPadding.of(ctx.diagram)
    end

    def header_height(ctx : Context) : Float64
      GroupTile.label_height(ctx, keyword_line(ctx), KEYWORD_SIZE) + 2 + 2 * GroupTile.pad(ctx)
    end

    # The tab's text and the second label as pieces when they hold a
    # monospace run (`MonoLine`), nil when they are drawn as written. The
    # tab's pieces carry the whitespace before a `[`, as 1.2026.10 reads
    # the label: `group ""a"" [b]` draws `a` and then a bold U+00A0 run,
    # and the tab keeps the sans line's height (measured 2026-11-18,
    # lane-pumlmono2), where `group ""a""` is Hack's line tall.
    def keyword_line(ctx : Context) : Heads::Line?
      MonoLine.line(keyword + label_trailer, ctx.font_size(nil, KEYWORD_SIZE), true, "group label", @start.line_number, ctx.measure)
    end

    # A second label's and an else label's height are not taken from their
    # pieces: both are bracketed, and the sans `[` and `]` make the line a
    # sans line's height at any size, Noto Sans's line being taller than
    # Hack's (a mutant reading it from the pieces killed no example).
    def second_line(ctx : Context) : Heads::Line?
      second.try { |s| MonoLine.line(s, ctx.font_size(nil, LABEL_SIZE), true, "group label", @start.line_number, ctx.measure) }
    end

    # A label's width and height at `size`, bold: its pieces' with a run.
    def self.label_width(ctx : Context, text : String, line : Heads::Line?, size : Float64) : Float64
      line.try(&.width) || ctx.measure.width(text, ctx.font_size(nil, size), bold: true)
    end

    def self.label_height(ctx : Context, line : Heads::Line?, size : Float64) : Float64
      line.try(&.height(ctx.measure)) || ctx.measure.line_height(ctx.font_size(nil, size))
    end

    # A label's runs from `x`, its top at `top`.
    def self.label_runs(ctx : Context, text : String, line : Heads::Line?, size : Float64, x : Float64, top : Float64) : Array(TextRun)
      return MonoLine.runs(line, x, top, ctx.measure) if line
      fs = ctx.font_size(nil, size)
      [TextRun.new(text, x, top + ctx.measure.ascent(fs), ctx.measure.width(text, fs, bold: true), fs)]
    end

    # The room a second label takes below the tab: its height past 15, as
    # `ComponentRoseGroupingHeader.getSuppHeightForComment` gives it (at
    # 208af3a). The frame and everything under it move down by it, and the
    # tab does not. At the default 11 pt (14.982) it is 0; from 12 pt
    # (`defaultFontSize`) it is not: 12.24 at 20 (measured 2026-10-11,
    # 1.2026.3, sizes 9 to 30, plan 318 lane-puml-geom6).
    def comment_room(ctx : Context) : Float64
      return 0.0 unless second
      {ctx.measure.line_height(ctx.font_size(nil, LABEL_SIZE)) + 2 * GroupTile.pad(ctx) - 15, 0.0}.max
    end

    # The tab is sized by `group`'s first label as written, with the
    # whitespace before its `[` (measured 2026-10-05 under 1.2026.3:
    # `group foo[bar]`, `group foo [bar]` and `group foo  [bar]` draw
    # tabs 66.42, 69.80 and 73.18 wide, a space apiece), while its text
    # is drawn trimmed.
    def tab_width(ctx : Context) : Float64
      text = keyword_line(ctx).try(&.width) || ctx.measure.width(keyword + label_trailer, ctx.font_size(nil, KEYWORD_SIZE), bold: true)
      text + TAB_LEFT + TAB_RIGHT + 2 * GroupTile.pad(ctx)
    end

    private def label_trailer : String
      return "" unless @start.kind.group? && (s = @start.secondary_label)
      before = @start.source.rstrip.rchop("[#{s}]")
      before[before.rstrip.size..]
    end

    # A14: the tab, then 15 and the second label if there is one.
    def header_width(ctx : Context) : Float64
      tab_width(ctx) + (second.try { |s| SECOND_GAP + GroupTile.label_width(ctx, s, second_line(ctx), LABEL_SIZE) + 2 * GroupTile.pad(ctx) } || 0.0)
    end

    def place(ctx : Context, top : Float64) : Float64
      @top = top
      y = top + MARGIN_Y + header_height(ctx) + comment_room(ctx) + BODY_GAP
      first = y
      @children.each { |c| y += c.place(ctx, y) }
      @body = y - first
      height(ctx)
    end

    def height(ctx : Context) : Float64
      header_height(ctx) + comment_room(ctx) + @body + TILE_EXTRA
    end

    # A15's x extent of the children, in body x once x is solved: a
    # message's two ends, a note's or a ref's box, a nested group's frame
    # plus 3 and 9, a divider from x 0 to its own width (G1d). Nil when no
    # child has one.
    private def children_span(ctx : Context, first_pass = false) : {Float64, Float64}?
      spans = members.compact_map { |c| GroupTile.child_span(ctx, c, @index, first_pass) }
      return nil if spans.empty?
      {spans.min_of(&.[0]), spans.max_of(&.[1])}
    end

    # The children as 1.2026.8's `GroupingTile` holds them: one flat list,
    # so each member of a `&` row is a tile of the group in its own right
    # (`tiles`, built one event at a time by `TileBuilder.buildOne`, and
    # read flat by the frame and by both clearances, v1.2026.8). The shard
    # groups a row only for y; in x every member counts on its own (G2:
    # `group g` / `C -> Bob : p` / `& Bob -> A : q` / `end` framed no
    # child at all, and drew every column 4.576 left).
    private def members : Array(Tile)
      @children.flat_map { |c| c.is_a?(ParallelRow) ? c.children : [c] }
    end

    # Whether the group starting at element `from` opens a bar on the right
    # end of message tile `c`, the end its push on the next column reads:
    # `child_span`'s depth term, at least one level. A bar on the left end
    # alone does not push (`group` / `group` / `B -> A ++`: C as with no
    # bar, burl-ff's npz n181 reduced, 2026-10-11).
    # The column a creating message creates, and its bar stack at the
    # creating row about its centre: `{id, left, right}`, `{-5, 5 d}` at
    # depth d >= 1, `{0, 0}` at none; nil for any other message (08 A15).
    def self.create_stack(ctx : Context, c : MessageTile) : {String, Float64, Float64}?
      return nil if c.is_a?(ExoMessageTile)
      target = c.ends[1]
      return nil unless ActivationGeometry.creates?(ctx, c, target)
      d = ActivationGeometry.depth(ctx, target, c.index)
      d > 0 ? {target, -ActivationGeometry::BAR_NESTING, ActivationGeometry::BAR_NESTING * d} : {target, 0.0, 0.0}
    end

    def self.opens_bar?(ctx : Context, c : MessageTile, from : Int32) : Bool
      id = c.ends.max_by { |e| ctx.column(e).index }
      before = from >= 0 ? ActivationGeometry.depth(ctx, id, from) : 0
      ActivationGeometry.depth(ctx, id, c.index) - before > 0
    end

    # `from`: the group's own element index; bars already open there are
    # not the group's and do not reach its frame (burl-ff's G4).
    #
    # `first_pass`: the span as 1.2026.8 reads it while its columns are
    # still moving, for `XSolver#first_read`. A message's right reach is
    # then also its left end plus its arrow's width (`CommunicationTile.
    # getMaxX`, v1.2026.8: `max(rightPoint, leftPoint + width)`), which
    # runs ahead of a right end its label has not pushed yet. Once x is
    # solved the label's constraint holds, so the two spans agree there.
    def self.child_span(ctx : Context, c : Tile, from : Int32 = -1, first_pass = false) : {Float64, Float64}?
      case c
      when MessageTile
        # An end at a bar reaches the innermost bar's edges, C + 5 d on the
        # right and C + 5 (d - 2) on the left, at the message (`++--` on it
        # counted): a group around `A -> Bob ++-- : m` frames 5 wider, one
        # around `C -> A ++` on the first column 5 further left, and a bar
        # opened after the group adds nothing, nor does one already open when
        # the group starts (both versions, burl-ff's D3, d169 and G4,
        # 2026-10-05): only the depth the group itself opens counts.
        depth = ->(id : String) do
          before = from >= 0 ? ActivationGeometry.depth(ctx, id, from) : 0
          {ActivationGeometry.depth(ctx, id, c.index) - before, 0}.max
        end
        # ... and a bar the group opens on top of one already open reaches
        # the frame at its own depth, C + 5 d (both bars counted: probes k1-k3,
        # 2026-10-11, burl-ff's d363 and d689), not only at the depth the
        # group added.
        right = c.ends.max_of do |id|
          d = depth.call(id) > 0 ? ActivationGeometry.depth(ctx, id, c.index) : 0
          ctx.column(id).centre + ActivationGeometry::BAR_NESTING * d
        end
        left = c.ends.min_of { |id| ctx.column(id).centre + ActivationGeometry.left_edge(depth.call(id)) }
        right = {right, c.ends.min_of { |id| ctx.column(id).centre } + c.component_width(ctx)}.max if first_pass && c.class == MessageTile
        # A create's target end frames that column's whole bar stack at the
        # creating row, C - 5 to C + 5 d, bars opened before the group
        # included (08 A15, T167: a leftward create into a barred column
        # starts the frame 5 further left at every depth, a rightward one
        # ends it 5 d further right; burl-ff's cb/g, 2026-10-16).
        target = c.ends[1]
        if ActivationGeometry.creates?(ctx, c, target) && (d = ActivationGeometry.depth(ctx, target, c.index)) > 0
          x = ctx.column(target).centre
          left = {left, x - ActivationGeometry::BAR_NESTING}.min
          right = {right, x + ActivationGeometry::BAR_NESTING * d}.max
        end
        {left, right}
      when SelfMessageTile
        # What the loop draws, not the room it keeps (`getDrawnMinX`/
        # `getDrawnMaxX`, 1.2026.8; burl-ff's G1): the lifeline to the
        # further of the loop's far leg and the label's end. Measured
        # 2026-10-05: `loop 2` / `A -> A : wider label text` frames A at 29
        # to the label's end + 16 (145.951), and B clears it by 9.
        x = ctx.column(c.message.from).centre
        reach = {SelfMessageTile::LOOP_WIDTH, MessageTile::LABEL_X + (c.label(ctx).try(&.width(ctx)) || 0.0)}.max
        # At a bar the loop is drawn 5 d further out (the LOOP hook's `loop`
        # term, any bar, however opened: probes g13c-g13e, g13j, 2026-10-11).
        loop = c.shifts(ctx)[1]
        # The right end is `posC2`, C + `getMaxPosition`: the participant's
        # maxDepth over the whole diagram, not its depth at the loop, so a bar
        # opened after the group still widens the frame, 5 per level
        # (`CommunicationTileSelf.getDrawnMaxX`, read at the v1.2026.8 tag;
        # probes h1-h12 and l1-l4, 2026-10-11, burl-ff's delay d592).
        reach_c2 = {loop, ActivationGeometry::BAR_NESTING * ActivationGeometry.max_depth(ctx, c.message.from)}.max
        lo, hi = c.leftward? ? {x - loop - reach, x + reach_c2} : {x, x + reach_c2 + reach}
        # ... and the bars the group itself opens frame it as a message's do
        # (a self `++` on the first column frames from C - 5: g13c).
        # A `--++` leaves as many bars as it found: `depth` counts the one it
        # opens and not the one it closes (08 T188, t188j and t188k).
        before = from >= 0 ? ActivationGeometry.depth(ctx, c.message.from, from) : 0
        closed = ActivationGeometry.close_then_open?(ctx, c.index) ? {c.level(ctx), 1}.min : 0
        dg = {ActivationGeometry.depth(ctx, c.message.from, c.index) - before - closed, 0}.max
        {Math.min(lo, x + ActivationGeometry.left_edge(dg)), Math.max(hi, x + ActivationGeometry::BAR_NESTING * dg)}
      when LifeEventTile
        # A lifeline command in the group makes its participant one of the
        # group's (probes s3, s6, 2026-10-11: `activate Bob` in a group
        # frames Bob's bar + 16 rather than pushing Bob past the frame). Its
        # reach is the level just after it, bars opened before the group
        # included: C - 5 at any level, C + 5 a level (`LifeEventTile.getMinX`
        # and `getMaxX`, `:143-158 @ 149874a`; 08 T196, probes k1 and y7).
        # `depth` also counts a `++` on the next message. 1.2026.8 gives that
        # `++` a tile of its own at the same level, which a message's reach
        # here does not stand in for once a bar opened before the group has
        # closed (w1, w2: `deactivate B` / `A -> B ++ : y`).
        if l = c.element.as?(Lifeline)
          x = ctx.column(l.target).centre
          level = ActivationGeometry.depth(ctx, l.target, c.index + 1)
          lo = level > 0 ? x - ActivationGeometry::BAR_NESTING : x
          {lo, x + ActivationGeometry::BAR_NESTING * level}.as({Float64, Float64})
        end
      when GroupTile
        c.extent(ctx, first_pass)
      when NoteTile, RefTile, DividerTile, DelayTile
        c.extent(ctx)
      when AttachedRow, StackedRow
        # A note above or below a message frames with it: the wrapper's
        # `getMinX`/`getMaxX` are the message's and the note's (A13b, t14).
        spans = c.children.compact_map { |m| child_span(ctx, m, from, first_pass) }
        lo, hi = spans.min_of(&.[0]), spans.max_of(&.[1])
        # A note above or below a self-message, outermost: its wrapper keeps
        # `Tile`'s `getDrawnMaxX`, which is `getMaxX`, so the frame reaches
        # the loop's reserved right (`note_max_x`), not its drawn one (g12,
        # g14, g15, g17: 8 wider; leftward the two agree, g16).
        if c.is_a?(StackedRow) && (s = c.message).is_a?(SelfMessageTile) && (n = c.notes.last?) && StackedRow.stacked?(n)
          hi = {hi, s.note_max_x(ctx)}.max
        end
        {lo, hi}
      end
    end

    # The last note written against a message, whose wrapper is the
    # outermost, when it stands on the `left` (or right) side; nil when it
    # is on the other side or above or below.
    def self.outer_side(row : Tile, left : Bool) : NoteTile?
      row.children.reverse_each do |n|
        next unless n.is_a?(NoteTile)
        return nil if StackedRow.stacked?(n) || n.attached_left? != left
        return n
      end
      nil
    end

    # The frame in body x (A15): 16 outside the children, and wide
    # enough for the header plus 16 and for every else label. An empty
    # group's frame starts at the first head's left, x 0 (burl-ff's G1c:
    # `loop c1` / `end` draws its frame at the canvas's left + 3 under
    # both versions).
    def frame_x(ctx : Context, first_pass = false) : {Float64, Float64}
      lo, hi = children_span(ctx, first_pass) || {MARGIN_X, MARGIN_X}
      left = lo - MARGIN_X
      right = {hi + MARGIN_X, left + header_width(ctx) + MARGIN_X}.max
      @children.each do |c|
        next unless c.is_a?(ElseTile) && (l = c.label)
        right = {right, left + ElseTile::LABEL_X + GroupTile.label_width(ctx, l, c.label_line(ctx), LABEL_SIZE) + 2 * GroupTile.pad(ctx) + ElseTile::LABEL_END}.max
      end
      {left, right}
    end

    # What this group adds to the canvas, and to a parent's frame: its
    # frame plus 3 on the left and 9 on the right (A15).
    def extent(ctx : Context) : {Float64, Float64}?
      extent(ctx, false)
    end

    # `first_pass`: as `child_span` reads it.
    def extent(ctx : Context, first_pass : Bool) : {Float64, Float64}
      left, right = frame_x(ctx, first_pass)
      {left - OUTER_LEFT, right + OUTER_RIGHT}
    end

    # The columns this group's children name, by index.
    def touched(ctx : Context) : Array(Int32)
      cols = [] of Int32
      each_tile do |t|
        case t
        when MessageTile     then t.ends.each { |id| cols << ctx.column(id).index }
        when NoteTile        then t.note.participants.each { |id| cols << ctx.column(id).index }
        when RefTile         then t.ref.participants.each { |id| cols << ctx.column(id).index }
        when SelfMessageTile then cols << ctx.column(t.message.from).index
        when LifeEventTile   then (l = t.element.as?(Lifeline)) && (cols << ctx.column(l.target).index)
        end
      end
      cols.uniq.sort!
    end

    # A group keeps its neighbours clear of its frame with separate
    # constraints, not with the drawn frame (`GroupingTile`'s
    # `ensureFollowingParticipantClearsFrame` and
    # `ensurePrecedingParticipantClearsFrame`, @ a00eddaf, 1.2026.10).
    # Both sides measure to a neighbour's lifeline, never to its head's
    # edge, so no `marginBefore` that a box title or a note gave the next
    # column enters the push (upstream be731fa9).
    #
    # - **Right.** The lifeline after the rightmost touched one sits 25
    #   right of that lifeline, 25 right of every note, ref and divider
    #   in the group, and 9 right of the header measured from the leftmost
    #   touched lifeline, less the overhang of a note anchored on it (a
    #   `note left of` its width, a `note over` one column half of it).
    #   Messages count only through the lifeline; else labels not at all
    #   (fixture g11). A nested group repeats all of this 25 further out.
    # - **Left.** Every note and ref in the group starts 25 right of the
    #   lifeline before the leftmost touched one; a nested group's 25
    #   further. A divider does not count on this side.
    #
    # Measured 2026-11-17 against 1.2026.10, over the 497 pop25013 sources
    # with a group that 1.2026.8 and 1.2026.10 draw differently: 493 of
    # their 519 pages draw EQ, and each of the other 26 also carries
    # another of plan 1354's causes (MinClassWidth, NBSP, `&` notes, the
    # padding warning). The left side has not changed since 1.2026.8
    # (fixtures g4 and g10, burl-ff's G1a-G1e, 2026-10-05).
    def constrain(ctx : Context, x : XSolver) : Nil
      cols = touched(ctx)
      return if cols.empty?
      lo, hi = cols.first, cols.last
      if hi + 1 < ctx.columns.size
        x.at_least(hi + 1, XSolver::Anchor::Centre, hi, XSolver::Anchor::Centre, CLEARANCE)
        clear_right(ctx, x, hi + 1, CLEARANCE)
      end
      if lo > 0
        x.at_least(lo, XSolver::Anchor::Centre, lo - 1, XSolver::Anchor::Centre, CLEARANCE)
        clear_left(ctx, x, lo - 1, CLEARANCE)
      end
    end

    protected def clear_right(ctx : Context, x : XSolver, nxt : Int32, margin : Float64) : Nil
      title_right(ctx, x, nxt, margin)
      members.each do |c|
        case c
        when GroupTile
          c.clear_right(ctx, x, nxt, margin + CLEARANCE)
        when NoteTile, RefTile, DividerTile
          x.at_least_x(nxt, XSolver::Anchor::Centre) { c.extent(ctx).not_nil![1] + margin }
        when MessageTile
          # A message the group opens a bar on pushes the next column past
          # that bar, at the bars' depth (probes k1, k6, 2026-10-11: `A -> B ++`
          # in a group pushes the next column 5 further, a bar opened on top
          # of one already open 10), 25 further a nesting level (nb1). A
          # message opening none counts only through its lifelines, at the
          # top level (`constrain`): in a nested group it does not push 25 a
          # level (burl-ff's act_min607 and act_min735, nb6, nb7: A 41.686
          # past D, not 50).
          if GroupTile.opens_bar?(ctx, c, @index)
            x.at_least_x(nxt, XSolver::Anchor::Centre) { GroupTile.child_span(ctx, c, @index).not_nil![1] + margin }
          end
          # A create is also a life event in 1.2026.8 (`stableMaxX` counts a
          # `LifeEventTile`, at its drawn edge): the next column clears the
          # created column's bar stack, 25 further a nesting level (08 A15,
          # T167; burl-ff's groupcreate pass, g1-g3 and ppbars ltr).
          if stack = GroupTile.create_stack(ctx, c)
            id, _, right = stack
            x.at_least_x(nxt, XSolver::Anchor::Centre) { ctx.column(id).centre + right + margin }
          end
        when SelfMessageTile
          # `stableMaxX`: a self-message's drawn edge, as for a note (G1).
          x.at_least_x(nxt, XSolver::Anchor::Centre) { GroupTile.child_span(ctx, c).not_nil![1] + margin }
        when LifeEventTile
          # ... and a lifeline command's reach, C + 5 a level
          # (`stableMaxX` lists `LifeEventTile`, `GroupingTile.java:538-553
          # @ 149874a`; 08 T196, probe y7: `activate Bob` at level 2 puts
          # the next column 25 past Bob's lifeline + 10).
          if c.element.is_a?(Lifeline)
            x.at_least_x(nxt, XSolver::Anchor::Centre) { GroupTile.child_span(ctx, c).not_nil![1] + margin }
          end
        when AttachedRow, StackedRow
          # A message with notes is one tile in Java, its last note's
          # wrapper outermost, and `stableMaxX` pushes only a
          # `CommunicationTileNoteRight` (or the self-message's): the
          # outermost note's right edge when it is a right note, nothing
          # when it is a left, top or bottom one (A13d; g01, g06: a right
          # then a left note pushes nothing, which master overdid).
          GroupTile.outer_side(c, left: false).try do |n|
            x.at_least_x(nxt, XSolver::Anchor::Centre) { n.extent(ctx).not_nil![1] + margin }
          end
          # ... and the bar its message opens pushes as a bare message's does,
          # whatever note it carries: 1.2026.8 counts the activation as its
          # own life event (08 A15, T172; burl-ff's barnote finding 2: a
          # `note left` on `A -> B ++` in a group left the next column 5 short).
          c.children.each do |m|
            next unless m.is_a?(MessageTile) && GroupTile.opens_bar?(ctx, m, @index)
            x.at_least_x(nxt, XSolver::Anchor::Centre) { GroupTile.child_span(ctx, m, @index).not_nil![1] + margin }
          end
        end
      end
    end

    # `ensureClearsTitleOf`: the frame's header edge is `min + width + 16`
    # with `min` the leftmost touched lifeline - 16, so 9 separate it from
    # the next lifeline at the top level, and 25 more per nesting level.
    private def title_right(ctx : Context, x : XSolver, nxt : Int32, margin : Float64) : Nil
      cols = touched(ctx)
      return if cols.empty?
      first = ctx.columns[cols.first]
      overhang = members.compact_map { |c| c.as?(NoteTile).try(&.left_overhang(ctx, first)) }.max? || 0.0
      x.at_least_x(nxt, XSolver::Anchor::Centre) { first.centre + header_width(ctx) + 16 - 2 * MARGIN_X - overhang + margin }
    end

    # A note's or a ref's left edge moves with the column it is drawn
    # from, so the bound is written relative to that column's own centre.
    protected def clear_left(ctx : Context, x : XSolver, prev : Int32, margin : Float64) : Nil
      members.each do |c|
        case c
        when GroupTile
          c.clear_left(ctx, x, prev, margin + CLEARANCE)
        when MessageTile
          # `stableMinX`'s `LifeEventTile`, for a create (as `clear_right`).
          if stack = GroupTile.create_stack(ctx, c)
            id, left, _ = stack
            anchor = ctx.column(id)
            x.at_least_x(anchor.index, XSolver::Anchor::Centre) { anchor.centre + (ctx.columns[prev].centre + margin - (anchor.centre + left)) }
          end
        when SelfMessageTile
          # `stableMinX`: a self-message's drawn edge (G1).
          anchor = ctx.column(c.message.from)
          x.at_least_x(anchor.index, XSolver::Anchor::Centre) do
            anchor.centre + (ctx.columns[prev].centre + margin - GroupTile.child_span(ctx, c).not_nil![0])
          end
        when LifeEventTile
          # A lifeline command's bar, as a self-message's drawn edge: in a
          # nested group it clears the lifeline before by 25 a level (probes
          # gb2, gb15, gb17, 2026-10-11, burl-ff's delay d340: `group` /
          # `group` / `activate Bob` puts Bob's bar 50 right of A).
          if (l = c.element.as?(Lifeline)) && GroupTile.child_span(ctx, c, @index)
            anchor = ctx.column(l.target)
            x.at_least_x(anchor.index, XSolver::Anchor::Centre) do
              anchor.centre + (ctx.columns[prev].centre + margin - GroupTile.child_span(ctx, c, @index).not_nil![0])
            end
          end
        when NoteTile, RefTile
          anchor = c.is_a?(NoteTile) ? c.anchor(ctx) : c.as(RefTile).ends(ctx)[0]
          x.at_least_x(anchor.index, XSolver::Anchor::Centre) do
            anchor.centre + (ctx.columns[prev].centre + margin - c.extent(ctx).not_nil![0])
          end
        when AttachedRow, StackedRow
          # `stableMinX`: the outermost wrapper's left edge when it is a
          # `CommunicationTileNoteLeft` (or the self-message's), as above.
          GroupTile.outer_side(c, left: true).try do |n|
            anchor = n.anchor(ctx)
            x.at_least_x(anchor.index, XSolver::Anchor::Centre) do
              anchor.centre + (ctx.columns[prev].centre + margin - n.extent(ctx).not_nil![0])
            end
          end
        end
      end
    end

    def drawn(layout : Layout) : GroupDraw
      ctx = layout.context
      left, right = frame_x(ctx)
      hh = header_height(ctx)
      top = layout.cy(@top) + MARGIN_Y
      frame = Rect.new(layout.cx(left), top, right - left, hh + comment_room(ctx) + @body + BODY_GAP)
      tab = Rect.new(frame.x, top, tab_width(ctx), hh)
      kw = GroupTile.label_runs(ctx, keyword, keyword_line(ctx), KEYWORD_SIZE, frame.x + TAB_LEFT + GroupTile.pad(ctx), top + 1 + GroupTile.pad(ctx))
      sec = second.try do |s|
        GroupTile.label_runs(ctx, s, second_line(ctx), LABEL_SIZE, tab.right + SECOND_GAP + GroupTile.pad(ctx), top + 2 + GroupTile.pad(ctx))
      end
      elses = @children.compact_map do |c|
        next unless c.is_a?(ElseTile)
        line = layout.cy(c.top) + ElseTile::LINE_TOP
        label = c.label.try do |l|
          GroupTile.label_runs(ctx, l, c.label_line(ctx), LABEL_SIZE, frame.x + ElseTile::LABEL_X + GroupTile.pad(ctx), line + 2 + GroupTile.pad(ctx))
        end
        {line, label}
      end
      GroupDraw.new(frame, tab, kw, sec, elses)
    end

    # The tab, the frame, the keyword and the second label, then the
    # children in source order, each else line and its label in its own
    # place among them, as 1.2026.8 and 1.2026.10 draw it. 1.2026.3 drew
    # every else ahead of the children.
    def draw(layout : Layout, sink : DL::Sink) : Nil
      g = drawn(layout)
      Draw.group(sink.body, g, layout.paints)
      elses = g.elses.each
      @children.each do |c|
        if c.is_a?(ElseTile)
          y, label = elses.next.as({Float64, Array(TextRun)?})
          Draw.else_line(sink.body, g.frame, y, label, layout.paints)
        else
          c.draw(layout, sink)
        end
      end
    end

    # The bracketed label's text with its `[`s and `]`s dropped, for the
    # creole check (11 S29): drawn inside the brackets the tab adds, they
    # are text, `alt label [b]` drawing `[label [b]]` and `alt a]b`
    # drawing `[a]b]` (1.2026.10, 2026-12-06, plan 318 SEQCREOLE). Where
    # the drawn text holds a `[[…]]` the jar reads a link (`alt [b]`
    # draws `b` underlined), and that is refused by name; so is a bracket
    # beside a monospace run, which is unmeasured.
    def self.unbracketed(l : String, ln : Int32) : String
      return l unless l.includes?('[') || l.includes?(']')
      raise Refused.new("a link made by a group label's brackets", ln) if "[#{l}]".matches?(DiagramChecks::LINK_SPAN)
      raise Refused.new("creole or an escape in a group label", ln) if l.matches?(Creole::MONOSPACED)
      l.delete("[]")
    end

    def self.check(g : GroupStart) : Nil
      ln = g.line_number
      raise Refused.new("a par2 group", ln) if g.kind.par2?
      raise Refused.new("a partition", ln) if g.kind.partition?
      raise Refused.new("a group's colour", ln) if g.color || g.body_color
      # `group [bar]` draws a tab 2 tall whose cut runs above it.
      raise Refused.new("a group with only a second label", ln) if g.kind.group? && g.secondary_label && !g.label
      # The tab draws the whitespace before a `[` beside a run
      # (`keyword_line`); any but spaces there is unmeasured.
      if g.kind.group? && (s = g.secondary_label) && g.label.try(&.matches?(Creole::MONOSPACED))
        before = g.source.rstrip.rchop("[#{s}]")
        unless before[before.rstrip.size..].each_char.all?(' ')
          raise Refused.new("a group's monospace label followed by whitespace other than spaces", ln)
        end
      end
      second = g.kind.group? ? g.secondary_label : g.label
      {g.label, g.secondary_label}.each do |l|
        raise Refused.new("an OpenIconic icon in a group label", ln) if l && OpenIconic.in?(l)
        raise Refused.new("creole or an escape in a group label", ln) if l && DiagramChecks.plain_or_run_creole?(l == second ? GroupTile.unbracketed(l, ln) : l)
        raise Refused.new("creole strike-through, a heading or a separator in a group label", ln) if l && DiagramChecks.creole_marks?(MonoLine.unwrapped(l), g.kind.group? && l == g.label ? DiagramChecks::LineMarks::Block : DiagramChecks::LineMarks::None)
      end
    end
  end

  # An `else` (A16), a tile inside its group: under 1.2026.8 it is
  # lh(11) + 2 + 4 tall with its dashed line 1 below its top (T37:
  # 150.186 under a tile ending 149.186); 1.2026.3 draws it 12 taller
  # and the line 10 lower. A bare `else` has no text, so it is 2 + 4
  # tall (`ComponentRoseGroupingElse.getPreferredHeight` at v1.2026.8:
  # the text height is its padding alone; burl-ff's G1g, 2026-10-05,
  # 14.982 shorter). Its group draws it.
  class ElseTile < Tile
    LINE_TOP = 1.0
    LABEL_X  = 5.0 # the label's padding (1, 5, 1, 5)
    # An else label wider than its frame widens it to the label plus 7
    # (measured 2026-10-05 under 1.2026.8, g11: a 176.219 label, a
    # 183.219 frame); it does not push the next column (T41 is the
    # header and the children only).
    LABEL_END = 2.0

    def initialize(@els : GroupElse, index)
      super(@els, index)
    end

    def label : String?
      @els.label.try { |l| "[#{l}]" }
    end

    def height(ctx : Context) : Float64
      (label ? ctx.measure.line_height(ctx.font_size(nil, GroupTile::LABEL_SIZE)) + 2 * GroupTile.pad(ctx) : 0.0) + 2 + 4
    end

    def label_line(ctx : Context) : Heads::Line?
      label.try { |l| MonoLine.line(l, ctx.font_size(nil, GroupTile::LABEL_SIZE), true, "else label", @els.line_number, ctx.measure) }
    end
  end

  Tiles.register(GroupStart) do |el, index, ctx|
    g = el.as(GroupStart)
    GroupTile.check(g)
    tile = GroupTile.new(g, index)
    # `& alt ...`: in the previous tile's row (§8.14, T80); with nothing
    # before it, a group like any other (alike under both versions).
    if g.parallel? && ctx.last_tile
      raise Refused.new("a parallel group inside a group", g.line_number) if ctx.nested?
      ParallelRow.join(ctx, tile, g.line_number)
      ctx.open_placed(tile)
    else
      ctx.open(tile)
    end
    nil
  end

  Tiles.register(GroupElse) do |el, index, _|
    e = el.as(GroupElse)
    raise Refused.new("an else's colour", e.line_number) if e.color
    raise Refused.new("an OpenIconic icon in an else label", e.line_number) if e.label.try { |l| OpenIconic.in?(l) }
    raise Refused.new("creole or an escape in an else label", e.line_number) if e.label.try { |l| DiagramChecks.plain_or_run_creole?(l) }
    raise Refused.new("creole strike-through in an else label", e.line_number) if e.label.try { |l| DiagramChecks.creole_marks?(MonoLine.unwrapped(l), DiagramChecks::LineMarks::None) }
    ElseTile.new(e, index)
  end

  Tiles.register(GroupEnd) do |_el, _index, ctx|
    ctx.close
    nil
  end

  class Layout
    def groups : Array({GroupTile, GroupDraw})
      all_tiles.compact_map { |t| t.as?(GroupTile).try { |g| {g, g.drawn(self)} } }
    end
  end

  module Draw
    # A group or ref tab: its top and right side, the cut corner, its
    # bottom and back up the left.
    def self.tab(t : Rect, paint : DL::Paint) : DL::Path
      cut = GroupTile::TAB_CUT
      path([{'M', [t.x, t.y]}, {'L', [t.right, t.y]}, {'L', [t.right, t.bottom - cut]},
            {'L', [t.right - cut, t.bottom]}, {'L', [t.x, t.bottom]}, {'L', [t.x, t.y]}], paint)
    end

    # The tab is named in the header's font and the `[label]` and each
    # else's text in the group's (`SequenceGroupHeaderFontColor`,
    # `SequenceGroupFontColor`, measured 2026-10-11).
    def self.group(l : Prims, g : GroupDraw, p : Paints) : Nil
      f = g.frame
      l << tab(g.tab, p.tab)
      l << DL::Rect.new(f.x, f.y, f.w, f.h, p.frame)
      g.keyword.each { |t| bold(l, t, fill: p.group_header_font) }
      g.second.try(&.each { |s| bold(l, s, fill: p.group_font) })
    end

    # An else's dashed line across the frame, and its label.
    def self.else_line(l : Prims, f : Rect, y : Float64, label : Array(TextRun)?, p : Paints) : Nil
      l << DL::Line.new(f.x, y, f.right, y, p.else_line)
      label.try(&.each { |t| bold(l, t, fill: p.group_font) })
    end
  end
end

module PlantUML::Render
  # Every text here is drawn at `defaultFontSize` when it is set (07, T46),
  # and exactly as before under `defaultTextAlignment center` (T58): it
  # moves no text of these (measured 2026-10-11 on 1.2026.3 and 1.2026.8,
  # plan 318 lane-puml-geom6).
  FontSizes.honours(GroupStart)
  TextAlignment.honours(GroupStart)
  FontSizes.honours(GroupElse)
  TextAlignment.honours(GroupElse)
end
