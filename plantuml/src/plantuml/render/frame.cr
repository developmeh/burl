module PlantUML::Render
  # What slice 5 of plan 318 draws around the body: the footbox and
  # `hide footbox`, boxes and the legend. Its pages are in `pages.cr`.
  #
  # `skinparam footbox hide|show` is read by the parser into
  # `Diagram#footbox?`, the same flag `hide footbox` sets, so the renderer
  # takes the skinparam rather than refusing it by name.
  DiagramChecks.accept_skinparam("footbox")
  DiagramChecks.accept_skinparam("boxpadding")
  DiagramChecks.accept_skinparam("minclasswidth")

  # One `box ... end box` (§8.12), as 1.2026.8 lays it out (`Doll`,
  # `Dolls`, at v1.2026.8 / 149874a; ruling I). Measured 2026-10-05 on
  # 1.2026.3 and 1.2026.8, which agree on everything but the canvas's
  # width (below):
  #
  # - the frame runs from its first column's `posA` less 4 to its last
  #   column's `posE` plus 4, where `posA` is the head's left less the
  #   column's `margin_before` and `posE` its right plus `margin_after`;
  # - a title wider than the box's columns widens those margins: half of
  #   `title + 6 + 10` less the columns' head widths summed, with no gap
  #   between them, because 1.2026.8 reads them before anything is
  #   solved (`box "a medium title here"` over A and B puts A's head at
  #   68.203 whether or not a long label spreads A and B apart). The
  #   title is bold 13 pt;
  # - its first column's `posA` is at least 10 + BoxPadding right of the
  #   previous column's head (or of body x 0); the next column's `posA`
  #   is at least 20 + 2 x BoxPadding right of its last column's `posE`;
  # - the frame starts at canvas y 11, below its ancestors' titles, and
  #   ends 14 above the canvas's bottom. Every head moves down by the
  #   deepest stack of titles, a title being 13-pt line height + 5 (5
  #   with no label), and the canvas grows by that and 10 more;
  # - 1.2026.8 makes the box reach 10 right of its last `posE` for the
  #   canvas, 1.2026.3 not: `box "two"` around the last column draws 141
  #   wide in 1.2026.8 and 132 in 1.2026.3. The shard draws 1.2026.8's.
  #
  # A box inside a box keeps both frames, the inner one inside the outer
  # one's title (n1: `outer` at y 11, `inner` at 33.706).
  class BoxFrame
    TITLE_SIZE    = 13.0
    TITLE_PAD     =  6.0 # the title's preferred width over its text
    TITLE_ROOM    = 10.0 # `Doll.addInternalConstraints`: title + 10
    TITLE_BELOW   =  5.0 # a title's height below its line
    INSET         =  4.0 # the frame outside posA and posE
    BEFORE        = 10.0 # `addNeighborConstraintBefore`
    AFTER         = 20.0 # `addConstraintAfter`
    REACH         = 10.0 # `Doll.getMaxX`: posE + 10 (1.2026.8)
    BELOW         = 10.0 # `heightEnglober2`
    TOP           = 11.0 # the frame's y: the canvas margin + 1
    CANVAS_BOTTOM = 14.0 # the frame's bottom above the canvas's

    getter box : Box
    getter first : Column
    getter last : Column
    getter ancestors : Array(BoxFrame)

    def initialize(@box, @first, @last, @ancestors)
    end

    # Every box over the drawn columns, outermost first in the order
    # 1.2026.8 meets them (`Dolls`: each column's boxes, outside in).
    def self.of(ctx : Context) : Array(BoxFrame)
      spans = {} of UInt64 => {Box, Column, Column}
      order = [] of Box
      ctx.columns.each do |c|
        c.participant.boxes.reverse_each do |b|
          if s = spans[b.object_id]?
            spans[b.object_id] = {b, s[1], c}
          else
            spans[b.object_id] = {b, c, c}
            order << b
          end
        end
      end
      frames = {} of UInt64 => BoxFrame
      order.each do |b|
        _, f, l = spans[b.object_id]
        chain = [] of BoxFrame
        p = b.parent
        while p
          frames[p.object_id]?.try { |a| chain.unshift(a) }
          p = p.parent
        end
        frames[b.object_id] = new(b, f, l, chain)
      end
      order.map { |b| frames[b.object_id] }
    end

    # Grows the columns' margins for every title wider than its box.
    def self.prepare(ctx : Context) : Nil
      ctx.box_frames.each(&.grow_margins(ctx))
      ctx.box_frames.each(&.freeze)
    end

    # The canvas reads a box's reach with the margins its titles gave it and
    # no others: 1.2026.8 captures `Dolls.getMinX`/`getMaxX` before any tile
    # registers (`SequenceDiagramFileMakerTeoz.java:103-112` @ 149874a), so a
    # margin `clear` grows later moves the frame and not the reach. Measured
    # 2026-10-11: `box` / `C` / `end box` / `C -> C : s` is 92 wide, the
    # loop's right edge plus the canvas margin, not the frame's plus 10.
    @reach : {Float64, Float64} = {0.0, 0.0}

    protected def freeze : Nil
      @reach = {@first.margin_before, @last.margin_after}
    end

    # A box title's size: `defaultFontSize`, else 13 (no key of its own).
    def title_size(ctx : Context) : Float64
      ctx.font_size(nil, TITLE_SIZE)
    end

    # Under `skinparam padding N` (`TextPadding`) a title's block is 2N
    # larger, its text N lower and centred as before (measured 2026-10-15
    # on 1.2026.8: `box "Bx"` drops its heads 2N, `Bx` N). No title, no
    # block.
    private def title_pad(ctx : Context) : Float64
      @box.label.empty? ? 0.0 : TextPadding.of(ctx.diagram)
    end

    # The title's lines (`BoxTitle`), none for no title.
    def title_lines(ctx : Context) : Array(Heads::Line)
      return [] of Heads::Line if @box.label.empty?
      BoxTitle.lines(@box.label, title_size(ctx), @box.line_number).map { |l| Heads::Line.name(l, ctx.measure) }
    end

    def title_width(ctx : Context) : Float64
      (title_lines(ctx).max_of?(&.width) || 0.0) + 2 * title_pad(ctx)
    end

    def title_height(ctx : Context) : Float64
      title_lines(ctx).sum(&.height(ctx.measure)) + 2 * title_pad(ctx) + TITLE_BELOW
    end

    protected def grow_margins(ctx : Context) : Nil
      heads = ctx.columns[@first.index..@last.index].sum(&.width)
      margin = (title_width(ctx) + TITLE_PAD + TITLE_ROOM - heads) / 2
      return unless margin > 0
      @first.margin_before = {@first.margin_before, margin}.max
      @last.margin_after = {@last.margin_after, margin}.max
    end

    private def padding(ctx : Context) : Float64
      v = ctx.skinparam("boxpadding") || return 0.0
      v.strip.to_f? || raise Refused.new("skinparam BoxPadding #{v}")
    end

    def constrain(ctx : Context, x : XSolver) : Nil
      pad = padding(ctx)
      before = BEFORE + pad + @first.margin_before
      if @first.index > 0
        x.at_least(@first.index, XSolver::Anchor::Left, @first.index - 1, XSolver::Anchor::Right, before)
      else
        x.at_least_origin(@first.index, XSolver::Anchor::Left, before)
      end
      if nxt = ctx.columns[@last.index + 1]?
        x.at_least(nxt.index, XSolver::Anchor::Left, @last.index, XSolver::Anchor::Right,
          @last.margin_after + AFTER + 2 * pad + nxt.margin_before)
      end
    end

    def pos_a : Float64
      @first.left - @first.margin_before
    end

    def pos_e : Float64
      @last.right + @last.margin_after
    end

    # In body x, for the canvas: 1.2026.8's reach, at the title margins
    # (`freeze`).
    def extent : {Float64, Float64}
      before, after = @reach
      {@first.left - before - INSET, @last.right + after + REACH}
    end

    # Issue #2791, as 1.2026.8 draws it (Paul, 2026-10-11: pictures follow
    # 1.2026.8, which replaces his 2026-10-05 "follow 1.2026.3" here): a
    # self-loop or a note reaching past its column's head grows that
    # column's `marginBefore` or `marginAfter` to cover it
    # (`CommunicationTileSelf.ensureOwnBoxClearsLoop`,
    # `NoteTile.ensureOwnBoxClearsNote`), keeping the larger of that and a
    # title's margin (`ensureMarginBefore`/`After`). Every column grows, in
    # a box or not; only a box reads the margins, live
    # (`Doll.getPosALive`/`getPosELive`), so a box whose first or last
    # column it is widens and pushes its neighbour. Measured 2026-10-11:
    # `box` / `C` / `end box` / `C -> C : s` is 69.424 wide (30.848 without
    # the loop); `box` over A and B with `B -> B : self loop label` is
    # 151.048, with `note right of B : a right note here` 186.365.
    #
    # Each overflow is a fixed offset from its column, read before the
    # solve, as the oracle reads it at constraint registration. A note
    # over two columns is not (`NoteTile#clearance`). A note written against
    # a message (`CommunicationTileNoteLeft` and kin) clears nothing; one
    # against a self-message would (`CommunicationTileSelfNoteLeft`), and is
    # refused upstream.
    #
    # A refusal names the first line that refuses, and this pass measures
    # loops and notes ahead of everything before them. So it runs only
    # when a box will read the margins, and a tile whose measuring refuses
    # is skipped here: the solve measures every tile in order and raises
    # the same refusal at its own line (burl-ff, 2026-10-14: run on every
    # diagram, 39 refusals named a later self-loop, 24 of them autonumber).
    def self.clear(ctx : Context, tiles : Array(Tile)) : Nil
      return if ctx.box_frames.empty?
      tiles.each do |t|
        t.each_tile do |u|
          case u
          when NoteTile
            next unless c = u.clearance(ctx)
            first, before, last, after = c
            grow(first, before, after: false)
            grow(last, after, after: true)
          when SelfMessageTile
            lo, hi = u.extent(ctx).not_nil!
            col = ctx.column(u.message.from)
            u.leftward? ? grow(col, col.left - lo, after: false) : grow(col, hi - col.right, after: true)
          end
        rescue Refused | Unmeasurable
          next
        end
      end
    end

    private def self.grow(col : Column, by : Float64, after : Bool) : Nil
      return unless by > 0
      after ? (col.margin_after = {col.margin_after, by}.max) : (col.margin_before = {col.margin_before, by}.max)
    end

    # The deepest stack of titles over any box, which every head moves
    # down by (`Dolls.getOffsetForEnglobers`).
    def self.title_stack(ctx : Context) : Float64
      ctx.box_frames.max_of? { |b| (b.ancestors + [b]).sum(&.title_height(ctx)) } || 0.0
    end

    # The frame and its title on the canvas.
    def drawn(layout : Layout) : BoxDraw
      ctx = layout.context
      above = @ancestors.sum(&.title_height(ctx))
      x, y = layout.cx(pos_a) - INSET, TOP + layout.dy + above
      frame = Rect.new(x, y, pos_e - pos_a + 2 * INSET, layout.dy + layout.diagram_height - CANVAS_BOTTOM - y)
      w = title_width(ctx) - 2 * title_pad(ctx)
      # 1.2026.8 centres the title block, and within it each line follows
      # the box style's alignment, the root's (07 T140).
      centre = w if TextAlignment.default(ctx) == "center"
      BoxDraw.new(@box, frame, Creole.stacked(title_lines(ctx), x + (frame.w - w) / 2, y + title_pad(ctx), ctx.measure, centre))
    end
  end

  # A box as drawn: its frame and its title's runs, none for no label.
  class BoxDraw
    getter box : Box
    getter frame : Rect
    getter title : Array(TextRun)

    def initialize(@box, @frame, @title)
    end
  end

  class Context
    @box_frames : Array(BoxFrame)? = nil

    def box_frames : Array(BoxFrame)
      @box_frames ||= BoxFrame.of(self)
    end
  end

  class Layout
    # Every box as drawn, outermost first.
    def boxes : Array(BoxDraw)
      @context.box_frames.map(&.drawn(self))
    end
  end

  module Draw
    # A box: its frame (`#DDDDDD` by default), and its bold title.
    def self.box(l : Prims, b : BoxDraw, p : Paints) : Nil
      f = b.frame
      st = b.box.stereotype
      l << DL::Rect.new(f.x, f.y, f.w, f.h, p.box(st, BoxFrame.colour(b.box)), rx: p.box_radius, ry: p.box_radius)
      b.title.each { |t| text(l, t, fill: p.box_font(st)) }
    end
  end
end

module PlantUML::Render
  # The legend (01 S26, T71-T83; Paul: "Record the words", drawn where
  # its words put it). Measured 2026-10-05 on 1.2026.3 and 1.2026.8,
  # which agree:
  #
  # - a rounded `#DDDDDD` rect as wide as its widest 14-pt line + 10 and
  #   as tall as its lines + 10, each line a text 5 inside it;
  # - with 7 above and left of the rect and 8 below and right, and the
  #   canvas's 10 outside that, on the side the legend is drawn: the
  #   canvas grows by the rect's height + 25 (`legend` / `hello`: 192
  #   against 138), at the bottom unless the words say `top`;
  # - across, the canvas is the wider of the diagram and the rect + 35;
  #   the diagram is centred in it whatever the words say, and the rect
  #   sits left, centred (no word) or right in it (`hello`: 17, 17.585,
  #   18.169 on a 79-wide canvas; a 350-wide legend line puts the heads
  #   at 163.723 of 386 under `left`, `center` and `right` alike).
  #
  # The text is drawn as written; creole and escapes are refused by
  # name, as in a label, and so is an empty line. A legend whose every
  # line is a one-cell table row, as C4's `LAYOUT_WITH_LEGEND` writes it,
  # is drawn as a creole table (`LegendTable`, 11 S18).
  class LegendBox
    SIZE   = 14.0
    PAD    =  5.0 # the text inside the rect
    BEFORE =  7.0 # above and left of the rect
    AFTER  =  8.0 # below and right of it
    OUTER  = Constants::CANVAS_MARGIN
    RX     = 7.5

    getter lines : Array(String)
    getter width : Float64
    getter height : Float64
    getter? top : Bool
    getter horizontal : LegendHorizontal?
    getter line : Int32
    getter table : LegendTable?
    # Every line as pieces when one holds a monospace run (`MonoLine`):
    # each line is then as tall as its own runs. Nil for lines drawn as
    # written.
    getter rows : Array(Heads::Line)?

    def initialize(@lines, @width, @height, @top, @horizontal, @line, @table = nil, @rows = nil)
    end

    def self.of(ctx : Context) : LegendBox?
      d = ctx.diagram
      text = d.legend || return nil
      line = d.legend_line || 0
      lines = text.split('\n')
      if table = LegendTable.of(ctx, lines, line)
        return new(lines, table.width + 2 * PAD, table.height + 2 * PAD, d.legend_vertical.try(&.top?) || false, d.legend_horizontal, line, table)
      end
      lines.each do |l|
        raise Refused.new("an empty line in a legend", line) if l.strip.empty?
        raise Refused.new("creole or an escape in a legend", line) if DiagramChecks.creole?(MonoLine.unwrapped(l))
        raise Refused.new("creole strike-through, a heading or a separator in a legend", line) if DiagramChecks.creole_marks?(MonoLine.unwrapped(l), DiagramChecks::LineMarks::Block)
      end
      m = ctx.measure
      # `skinparam padding N` (`TextPadding`): the text's block 2N larger,
      # the text N further in (measured 2026-10-15 on 1.2026.8).
      pad = 2 * TextPadding.of(d)
      if rows = MonoLine.lines(lines, SIZE, false, "legend", line, m)
        return new(lines, rows.max_of(&.width) + 2 * PAD + pad, rows.sum(&.height(m)) + 2 * PAD + pad,
          d.legend_vertical.try(&.top?) || false, d.legend_horizontal, line, rows: rows)
      end
      w = lines.max_of { |l| m.width(l, SIZE) } + 2 * PAD + pad
      h = lines.size * m.line_height(SIZE) + 2 * PAD + pad
      new(lines, w, h, d.legend_vertical.try(&.top?) || false, d.legend_horizontal, line)
    end

    private def block_width : Float64
      OUTER + BEFORE + @width + AFTER + OUTER
    end

    private def block_height : Float64
      OUTER + BEFORE + @height + AFTER
    end

    # The canvas around a diagram `w` by `h`: its size, and where the
    # diagram's own block starts in it.
    def canvas(w : Float64, h : Float64) : {Float64, Float64, Float64, Float64}
      total_w = {w, block_width}.max
      {total_w, h + block_height, (total_w - w) / 2, top? ? block_height : 0.0}
    end

    # The rect and its lines on a canvas `total_w` wide, below a diagram
    # `h` high unless it is on top, the two at `x0`, `y0` (the chrome's
    # offset, 08 §8.16; 0 without it).
    def drawn(ctx : Context, total_w : Float64, h : Float64, x0 : Float64 = 0.0, y0 : Float64 = 0.0) : LegendDraw
      slack = total_w - block_width
      x = OUTER + BEFORE + case @horizontal
      when .nil?, LegendHorizontal::Center then slack / 2
      when LegendHorizontal::Right         then slack
      else                                      0.0
      end
      x += x0
      y = y0 + (top? ? OUTER + BEFORE : h + BEFORE)
      m = ctx.measure
      if table = @table
        return LegendDraw.new(Rect.new(x, y, @width, @height), [] of TextRun, top?, @line, table.drawn(x + PAD, y + PAD, m))
      end
      centre = TextAlignment.default(ctx) == "center"
      pad = TextPadding.of(ctx.diagram)
      if rows = @rows
        runs = MonoLine.stacked(rows, x + PAD + pad, y + PAD + pad, m) { |row| centre ? (@width - 2 * PAD - 2 * pad - row.width) / 2 : 0.0 }
        return LegendDraw.new(Rect.new(x, y, @width, @height), runs, top?, @line)
      end
      runs = @lines.map_with_index do |l, i|
        w = m.width(l, SIZE)
        slack = centre ? (@width - 2 * PAD - 2 * pad - w) / 2 : 0.0
        TextRun.new(l, x + PAD + pad + slack, y + PAD + pad + m.ascent(SIZE) + i * m.line_height(SIZE), w, SIZE)
      end
      LegendDraw.new(Rect.new(x, y, @width, @height), runs, top?, @line)
    end
  end

  # A legend as drawn: its rect, its lines, whether it is drawn before
  # the diagram, and its source line (the oracle's `data-source-line`,
  # counted from 0), or its table in place of its lines.
  class LegendDraw
    getter rect : Rect
    getter runs : Array(TextRun)
    getter? top : Bool
    getter line : Int32
    getter table : LegendTableDraw?

    def initialize(@rect, @runs, @top, @line, @table = nil)
    end
  end

  module Draw
    # A legend whose fill and border are both `none` writes no rect at all
    # (1.2026.8, 2026-11-08, as C4 sets them, with a text or a table
    # inside); one of the two alone keeps it (11 T18, `g4`, `g5`), and a
    # `none` border is written `stroke:none;` with no width (`t1`, `t2`).
    def self.legend(l : Prims, d : LegendDraw, p : Paints) : Nil
      r = d.rect
      g = [] of DL::Prim
      paint = p.legend
      stroke = paint.stroke
      unless paint.fill.try(&.none?) && stroke.try(&.colour.none?)
        if stroke && stroke.colour.none?
          paint = DL::Paint.new(fill: paint.fill, stroke: DL::Stroke.new(DL::NONE, stroke.width, widthless: true), fill_opacity: paint.fill_opacity)
        end
        g << DL::Rect.new(r.x, r.y, r.w, r.h, paint, rx: p.legend_radius, ry: p.legend_radius)
      end
      d.runs.each { |t| text(g, t, fill: p.legend_font) }
      d.table.try { |t| legend_table(g, t, p) }
      l << DL::Group.new(g, klass: "legend", source_line: d.line - 1)
    end

    # Each row's fill and its texts, a run's own colour over the legend's
    # font colour, then the grid: a line at every row's edge, then the
    # table's left and right sides, in the legend's font colour (11 S18;
    # `g1`, `g3`) or the first row's `<#a,#b>` (S19; a `none` one written
    # with no width, `w3`), the order 1.2026.8 writes them.
    private def self.legend_table(g : Array(DL::Prim), t : LegendTableDraw, p : Paints) : Nil
      t.rows.each do |(fill, runs)|
        fill.try { |c| g << DL::Rect.new(c.x, c.y, c.w, c.h, DL::Paint.new(fill: c.fill, stroke: DL::Stroke.new(DL::NONE, 0.0, widthless: true))) }
        runs.each do |run|
          fore = run.fill.try { |c| DL::Colour.new(c) } || p.legend_font
          # A sprite is coloured from its row's fill, white when it has
          # none, to its run's colour (11 S20).
          next g << Sprite.prim(run.sprite.as(String), run.x, run.y, run.size, fill.try { |c| DL::Colour.new(c.fill) }, fore, run.scale) if run.sprite
          text(g, run, fill: fore)
        end
      end
      colour = t.grid || p.legend_font
      grid = DL::Paint.new(stroke: DL::Stroke.new(colour, 1.0, widthless: t.grid == DL::NONE))
      t.edges.each { |y| g << DL::Line.new(t.left, y, t.right, y, grid) }
      {t.left, t.right}.each { |x| g << DL::Line.new(x, t.edges.first, x, t.edges.last, grid) }
    end

    def self.banner(l : Prims, d : BannerDraw, p : Paints) : Nil
      r = d.rect
      l << DL::Rect.new(r.x, r.y, r.w, r.h, p.banner, rx: Banner::RADIUS, ry: Banner::RADIUS)
      d.runs.each do |(t, x, y, w)|
        l << DL::Text.new(t, x, y, Banner::SIZE, w, family: "monospace", fill: p.banner_font)
      end
    end
  end

  # `skinparam ParticipantPadding N` moves nothing at any N, and its
  # one-line spelling draws a deprecation banner; `padding` moves
  # everything unless N is 0, and draws no banner on 1.2026.10 (07 T22,
  # T138; Paul, 2026-10-15: "Draw the banner"). `sequencePadding`, which normalises
  # to a key nothing reads, moves nothing and warns nothing in any
  # spelling. So both no-op keys are accepted in every form, and `padding`
  # is laid out by `TextPadding`.
  DiagramChecks.accept_skinparam("participantpadding")
  DiagramChecks.accept_skinparam("sequencepadding")
  DiagramChecks.accept_skinparam("padding")
  DiagramChecks::CONTEXT_CHECKS << ->(ctx : Context) { TextPadding.check(ctx) }

  # The warnings banner (07 T138): `DiagramChromeFactory.addWarnings`
  # (`WarningBannerBlock`, @ a00eddaf, 1.2026.10). It draws whenever the
  # diagram has a warning (`Diagram#warnings`), on every page, inside
  # the legend:
  #
  # - every line of every warning a line of 10-pt monospace, the block
  #   as wide as the widest line + 20 and as tall as the lines + 10, with
  #   10 more between two warnings;
  # - a line drawn without its leading spaces, moved right by their
  #   width, which still counts toward the block's: `  Padding 4` is drawn
  #   at 27.041 against 15;
  # - the diagram drawn that block's height lower, at the same x, and the
  #   two together as wide as the wider of them: the canvas grows by the
  #   height, and across to the block + 10 if that is wider (`A -> B :
  #   hello` under ParticipantPadding is 404 x 218 against 97 x 138);
  # - a rounded `#FFFFCC` rect, stroked `#FFDD88` 3 wide, 3 in from the
  #   block and 10 narrower and 5 shorter than it, as wide as the diagram
  #   when the diagram is the wider (430.412 on a 451-wide canvas); the
  #   text 10 in and baseline 2 + its height down;
  # - a legend placed around the two, as it is placed around a diagram,
  #   and drawn before the banner when it is on top.
  #
  # Measured 2026-11-17 on 1.2026.10 (plan 1354 M5a; fixtures banner-pp,
  # banner-wide and the pp-diff probe).
  class Banner
    SIZE    = 10.0
    PAD     = 10.0 # around the text, across: the block is the widest + 2 PAD
    GAP     = 10.0 # between two warnings, and the block's extra height
    INSET   =  3.0 # the rect inside the block
    OUTER   =  5.0 # the block inside the canvas
    STROKE  =  3.0
    RADIUS  =  2.5
    TEXT_DY =  2.0

    getter warnings : Array(Array(String))
    getter line_height : Float64
    @measure : TextMeasure

    def initialize(@warnings, @measure)
      @line_height = @measure.line_height(SIZE, mono: true)
    end

    def self.of(ctx : Context) : Banner?
      w = ctx.diagram.warnings
      return nil if w.empty?
      new(w, ctx.measure)
    end

    private def mono_width(s : String) : Float64
      @measure.width(s, SIZE, mono: true)
    end

    # The block's size, without the canvas's margin.
    def width : Float64
      @warnings.flatten.max_of { |l| mono_width(l) } + 2 * PAD
    end

    def height : Float64
      @warnings.sum(&.size) * @line_height + GAP * @warnings.size
    end

    # The diagram's block (`w` by `h`, margins in) with the banner on top:
    # its size, and how far down the diagram moves.
    def around(w : Float64, h : Float64) : {Float64, Float64}
      { {w, width + 2 * OUTER}.max, h + height }
    end

    # The banner on a block `block_w` wide whose top left is `dx`, `dy`.
    def drawn(dx : Float64, dy : Float64, block_w : Float64) : BannerDraw
      x, y = dx + OUTER, dy + OUTER
      # `URectangle.build(effectiveWidth - 10, height - 5)`, where the
      # effective width is the block's, margins out.
      rect = Rect.new(x + INSET, y + INSET, block_w - 2 * OUTER - 10.0, height - 5.0)
      baseline = y + TEXT_DY
      runs = [] of {String, Float64, Float64, Float64}
      @warnings.each do |lines|
        lines.each do |l|
          baseline += @line_height
          shown = l.strip(' ')
          lead = mono_width(l[0, l.size - l.lstrip(' ').size])
          runs << {shown, x + PAD + lead, baseline, mono_width(shown)}
        end
        baseline += GAP
      end
      BannerDraw.new(rect, runs)
    end
  end

  # The banner as drawn: its rect, and each line's text, x, baseline and
  # width.
  class BannerDraw
    getter rect : Rect
    getter runs : Array({String, Float64, Float64, Float64})

    def initialize(@rect, @runs)
    end
  end
end

module PlantUML::Render
  # The font sizes 07's geometric skinparams set (T46, T48-T50), measured
  # on 1.2026.3 on 2026-10-05: `<kind>FontSize` sizes a head's name, each
  # kind its own (`participantFontSize` a participant's, `actorFontSize`
  # an actor's, and so on for all eight), `ArrowFontSize` a message's
  # label and its autonumber, and `defaultFontSize` all of those and a
  # box's title -- but not the legend, which only `legendFontSize` sizes.
  # Paddings stay as they are. Between a kind's key and
  # `defaultFontSize`, the one written last wins (`participantFontSize 8`
  # then `defaultFontSize 12` draws 12; the other order 8). Only whole
  # sizes are drawn: `participantFontSize 13.5` throws the oracle's
  # layout far off (263x500, where the shard drew 185x169; burl-ff's
  # probe, 2026-10-05), so any non-integer font size is refused by name.
  #
  # `defaultFontSize` reaches every text, so it is drawn only when every
  # element of the diagram is one whose tile reads its size through
  # `Context#font_size` (or carries no text); any other element refuses
  # it by name. A tile kind joins with `FontSizes.honours(Klass)`.
  #
  # A head's stereotype line is sized by the last of four keys written
  # before the head is declared: `<kind>StereotypeFontSize`,
  # `sequenceStereotypeFontSize`, `<kind>FontSize` and `defaultFontSize`
  # (07 T144, 1.2026.8, 2026-11-07). With none of them written it is
  # drawn at 14. The two stereotype keys leave the name's size alone.
  # `stereotype_size`, which reads them, is in `heads.cr`.
  module FontSizes
    # The font-size keys drawn: one per head kind and one per kind's
    # stereotype, the sequence's stereotype, the arrow's, the default.
    KEYS = (ParticipantKind.values.flat_map { |k| ["#{k.to_s.downcase}fontsize", "#{k.to_s.downcase}stereotypefontsize"] } +
            ["sequencestereotypefontsize", "arrowfontsize", "defaultfontsize"]).to_set

    HONOURING = Set{"PlantUML::Message", "PlantUML::Autonumber", "PlantUML::GroupEnd", "PlantUML::Newpage",
                    "PlantUML::ParticipantDecl", "PlantUML::Pragma", "PlantUML::Skinparam"}

    def self.honours(klass : Class) : Nil
      HONOURING << klass.name
    end

    # The size `kind`'s text is drawn at: the last of `<kind>FontSize` and
    # (when the kind follows it) `defaultFontSize` written, else
    # `default`. A kind of nil reads `defaultFontSize` alone (a box title
    # has no key of its own that the oracle reads: `boxFontSize` changes
    # nothing).
    def self.size(d : Diagram, kind : String?, default : Float64, follows_default : Bool = true) : Float64
      last = nil
      d.elements.each do |el|
        next unless el.is_a?(Skinparam)
        n = Skinparam.normalize(el.key)
        last = el if (kind && n == "#{kind}fontsize") || (follows_default && n == "defaultfontsize")
      end
      return default unless last
      whole(last).to_f
    end

    private def self.whole(el : Skinparam) : Int32
      n = el.value.strip.to_i?
      raise Refused.new("skinparam #{el.key} #{el.value}", el.line_number) unless n && n > 0
      n
    end

    def self.check(d : Diagram) : Nil
      d.elements.each do |el|
        whole(el) if el.is_a?(Skinparam) && KEYS.includes?(Skinparam.normalize(el.key))
      end
      return unless d.skinparams.any? { |k, _| Skinparam.normalize(k) == "defaultfontsize" }
      d.elements.each do |el|
        next if HONOURING.includes?(el.class.name)
        raise Refused.new("skinparam defaultFontSize with a #{el.class.name.sub("PlantUML::", "")}", el.line_number)
      end
    end
  end

  class Context
    def font_size(kind : String?, default : Float64, follows_default : Bool = true) : Float64
      FontSizes.size(@diagram, kind, default, follows_default)
    end
  end

  FontSizes::KEYS.each { |k| DiagramChecks.accept_skinparam(k) }
end

module PlantUML::Render
  class MessageTile
    # `skinparam style strictuml` (07, T35, T36): every arrowhead is a
    # closed triangle, its notch point dropped (`niceArrow`, `Rose.java`),
    # and the footbox is hidden, which the parser already folds into
    # `Diagram#footbox?`. Measured 2026-10-05 on 1.2026.3: nothing else
    # moves. Any other `style` value is refused by name.
    def self.strict?(ctx : Context) : Bool
      strict?(ctx.diagram)
    end

    def self.strict?(d : Diagram) : Bool
      v = nil
      d.skinparams.each { |k, value| v = value if Skinparam.normalize(k) == "style" }
      return false unless v
      raise Refused.new("skinparam style #{v}") unless v.strip.downcase == "strictuml"
      true
    end
  end

  DiagramChecks.accept_skinparam("style")
end

module PlantUML::Render
  # `skinparam defaultTextAlignment` (07, T58, T59), measured on 1.2026.3
  # on 2026-10-05: `center` centres a message's label as `sequenceMessage
  # Align center` does (the same SVG, byte for byte), centres each line of
  # the legend within its rect, and leaves a participant's name where it
  # is; it also centres a note's lines and widens the note, which a tile
  # of slice 4's would have to read. So, as with `defaultFontSize`, it is
  # drawn only when every element's tile reads it or carries no text
  # (`TextAlignment.honours`), and refused by name otherwise. `left` is
  # the default for most text: it moves a ref's lines and keeps a
  # participant's name at the left padding under MinClassWidth
  # (`left?`). Any other value, and either with
  # `sequenceMessageAlign` also set (which of the two wins is not
  # measured), is refused.
  module TextAlignment
    HONOURING = Set{"PlantUML::Message", "PlantUML::Autonumber", "PlantUML::GroupEnd", "PlantUML::Newpage",
                    "PlantUML::ParticipantDecl", "PlantUML::Pragma", "PlantUML::Skinparam"}

    def self.honours(klass : Class) : Nil
      HONOURING << klass.name
    end

    # "center", or nil when the default is left or unset.
    def self.default(ctx : Context) : String?
      default(ctx.diagram)
    end

    def self.default(d : Diagram) : String?
      v = nil
      d.skinparams.each { |k, value| v = value if Skinparam.normalize(k) == "defaulttextalignment" }
      return nil unless v
      case v.strip.downcase
      when "left"   then nil
      when "center" then "center"
      else               raise Refused.new("skinparam defaultTextAlignment #{v}")
      end
    end

    # Whether `defaultTextAlignment left` is written. It is the default for
    # most text, so `default` reads it as unset; a ref's lines are centred
    # by default, and this moves them (`left?`, `RefTile#drawn`). So is a
    # participant's text under MinClassWidth (`LayoutPass#head_centring_width`).
    def self.left?(ctx : Context) : Bool
      left?(ctx.diagram)
    end

    def self.left?(d : Diagram) : Bool
      v = nil
      d.skinparams.each { |k, value| v = value if Skinparam.normalize(k) == "defaulttextalignment" }
      v.try(&.strip.downcase) == "left"
    end

    def self.check(d : Diagram) : Nil
      return unless default(d)
      if d.skinparams.any? { |k, _| Skinparam.normalize(k) == "sequencemessagealignment" }
        raise Refused.new("skinparam defaultTextAlignment with sequenceMessageAlign")
      end
      d.elements.each do |el|
        next if HONOURING.includes?(el.class.name)
        raise Refused.new("skinparam defaultTextAlignment with a #{el.class.name.sub("PlantUML::", "")}", el.line_number)
      end
    end
  end

  DiagramChecks.accept_skinparam("defaulttextalignment")
end

module PlantUML::Render
  # `scale` and `skinparam dpi` (07, T67-T73): the page drawn larger or
  # smaller, uniformly, after it is laid out (`DL::Document#scaled`).
  # Measured 2026-10-11 under teoz on 1.2026.3 and 1.2026.8, which agree
  # (plan 318, lane-puml-geom6):
  #
  # - every coordinate, length, stroke width, dash, font size and
  #   `textLength` is times the factor; nothing else changes (the miter
  #   limit stays 10, bold stays 700);
  # - `scale N` and `scale N/M` are the factor; `scale W width` is W over
  #   the page's unrounded width (204.11 for a canvas drawn 205), `scale
  #   H height` H over its height, `scale W*H` (or `WxH`) the smaller of
  #   the two, and `scale max …` that but never above 1;
  # - the last `scale` wins, and the last `dpi`; `dpi N` multiplies
  #   whatever `scale` gives by N/96 (`dpi 192` with `scale 2` is 4, with
  #   `scale 300 width` twice that width); a `dpi` that is not a positive
  #   whole number (`0`, `-5`, `150.5`, `96.0`, `abc`) is 96;
  # - each page takes its own factor: under `scale 200 height` two pages
  #   of different heights are both 200 high (1.2026.8; ruling I).
  module OutputScale
    def self.factor(layout : Layout) : Float64
      of(layout.context.diagram, layout.width, layout.height)
    end

    # The factor for a page `w` by `h` before rounding: a state page's
    # (plan 1355 S11; w03, w06), which no sequence `Layout` measures.
    def self.of(d : Diagram, w : Float64, h : Float64) : Float64
      f = 1.0
      d.elements.each { |el| f = scale(el.value, w, h) if el.is_a?(Scale) }
      f * dpi(d) / 96.0
    end

    def self.dpi(d : Diagram) : Int32
      v = nil
      d.skinparams.each { |k, value| v = value if Skinparam.normalize(k) == "dpi" }
      n = v.try { |s| s.strip =~ /\A[0-9]+\z/ ? s.strip.to_i? : nil }
      n && n > 0 ? n : 96
    end

    # The parser's whitespace (`Skinparam::SCALE_FORMS`).
    WS = "[ \\t\\n\\x0B\\f\\r\\x{00A0}]"

    private def self.scale(value : String, w : Float64, h : Float64) : Float64
      v = value.strip.downcase
      max = v.starts_with?("max")
      v = v.sub(/\Amax#{WS}+/, "")
      f = case v
          when /\A([0-9.]+)#{WS}*\/#{WS}*([0-9.]+)\z/   then number($1) / number($2)
          when /\A([0-9.]+)#{WS}+width\z/               then number($1) / w
          when /\A([0-9.]+)#{WS}+height\z/              then number($1) / h
          when /\A([0-9.]+)#{WS}*[*x]#{WS}*([0-9.]+)\z/ then {number($1) / w, number($2) / h}.min
          else                                               number(v)
          end
      max ? {f, 1.0}.min : f
    end

    # A number as Java's `Double.parseDouble` reads the parser's
    # `[0-9.]+`: `2.` and `.5` included.
    private def self.number(s : String) : Float64
      t = s.ends_with?('.') ? "#{s}0" : s
      t = "0#{t}" if t.starts_with?('.')
      t.to_f? || raise Refused.new("scale #{s}")
    end
  end

  Tiles.register(Scale) { |_el, _index, _ctx| nil }
  DiagramChecks.accept_skinparam("dpi")
  FontSizes.honours(Scale)
  TextAlignment.honours(Scale)
end

module PlantUML::Render
  # `skinparam maxAsciiMessageLength` (07, T74) is the text art's: it
  # stops the classic engine's columns making room for labels, and moved
  # 1.2026.3's classic SVG 4 left. Under teoz it changes nothing: the SVG
  # with it is byte for byte the SVG without, on 1.2026.3 and 1.2026.8,
  # for 3, 0, -1, 1000 and `abc`, on two diagrams drawing every element
  # the shard draws and an actor diagram (measured 2026-10-11, plan 318
  # lane-puml-geom6). So the layout accepts and ignores it; `Txt`, which
  # is the classic engine's text art, still refuses it.
  DiagramChecks.accept_skinparam("maxasciimessagelength")
end
