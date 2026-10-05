module PlantUML::Render
  # What slice 5 of plan 318 draws around the body: the footbox and
  # `hide footbox`, boxes, the legend and pages.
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
    end

    def title_width(ctx : Context) : Float64
      @box.label.empty? ? 0.0 : ctx.measure.width(@box.label, TITLE_SIZE, bold: true)
    end

    def title_height(ctx : Context) : Float64
      (@box.label.empty? ? 0.0 : ctx.measure.line_height(TITLE_SIZE)) + TITLE_BELOW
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

    # In body x, for the canvas: from the frame's left to 1.2026.8's reach.
    def extent : {Float64, Float64}
      {pos_a - INSET, pos_e + REACH}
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
      title = nil
      unless @box.label.empty?
        w = title_width(ctx)
        title = TextRun.new(@box.label, x + (frame.w - w) / 2, y + ctx.measure.ascent(TITLE_SIZE), w, TITLE_SIZE, bold: true)
      end
      BoxDraw.new(@box, frame, title)
    end
  end

  # A box as drawn: its frame and, when it has a label, its title.
  class BoxDraw
    getter box : Box
    getter frame : Rect
    getter title : TextRun?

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

  module Svg
    # A box: its frame, filled `#DDDDDD`, and its bold title.
    def self.box(io : IO, b : BoxDraw) : Nil
      f = b.frame
      io << %(<rect fill="#DDDDDD" height="#{num(f.h)}" style="stroke:#181818;stroke-width:0.5;" )
      io << %(width="#{num(f.w)}" x="#{num(f.x)}" y="#{num(f.y)}"/>)
      b.title.try { |t| text(io, t) }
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
  # name, as in a label, and so is an empty line.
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

    def initialize(@lines, @width, @height, @top, @horizontal, @line)
    end

    def self.of(ctx : Context) : LegendBox?
      d = ctx.diagram
      text = d.legend || return nil
      line = d.legend_line || 0
      lines = text.split('\n')
      lines.each do |l|
        raise Refused.new("an empty line in a legend", line) if l.strip.empty?
        raise Refused.new("creole or an escape in a legend", line) if l.matches?(DiagramChecks::CREOLE)
      end
      m = ctx.measure
      w = lines.max_of { |l| m.width(l, SIZE) } + 2 * PAD
      h = lines.size * m.line_height(SIZE) + 2 * PAD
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
    # `h` high unless it is on top.
    def drawn(ctx : Context, total_w : Float64, h : Float64) : LegendDraw
      slack = total_w - block_width
      x = OUTER + BEFORE + case @horizontal
      when .nil?, LegendHorizontal::Center then slack / 2
      when LegendHorizontal::Right         then slack
      else                                      0.0
      end
      y = top? ? OUTER + BEFORE : h + BEFORE
      m = ctx.measure
      runs = @lines.map_with_index do |l, i|
        TextRun.new(l, x + PAD, y + PAD + m.ascent(SIZE) + i * m.line_height(SIZE), m.width(l, SIZE), SIZE)
      end
      LegendDraw.new(Rect.new(x, y, @width, @height), runs, top?, @line)
    end
  end

  # A legend as drawn: its rect, its lines, whether it is drawn before
  # the diagram, and its source line (the oracle's `data-source-line`,
  # counted from 0).
  class LegendDraw
    getter rect : Rect
    getter runs : Array(TextRun)
    getter? top : Bool
    getter line : Int32

    def initialize(@rect, @runs, @top, @line)
    end
  end

  module Svg
    def self.legend(io : IO, l : LegendDraw) : Nil
      r = l.rect
      io << %(<g class="legend" data-source-line="#{l.line - 1}"><rect fill="#DDDDDD" height="#{num(r.h)}" )
      io << %(rx="#{num(LegendBox::RX)}" ry="#{num(LegendBox::RX)}" style="stroke:#000000;stroke-width:1;" )
      io << %(width="#{num(r.w)}" x="#{num(r.x)}" y="#{num(r.y)}"/>)
      l.runs.each { |t| text(io, t) }
      io << %(</g>)
    end
  end
end

module PlantUML::Render
  # The pages `newpage` divides a diagram into (§8.10, T46; ruling I:
  # 1.2026.8's pages, see `NewpageTile`).
  module Pages
    CLIP = 1.0 # a page's clip reaches 1 past its end

    # Each page's span of the body, in body y: from the previous newpage
    # tile's top (0 for the first) to this one's top + its height, or the
    # whole body for the last.
    def self.spans(tiles : Array(Tile), body_h : Float64) : Array({Float64, Float64})
      tops = tiles.compact_map { |t| t.top if t.is_a?(NewpageTile) }
      starts = [0.0] + tops
      ends = tops.map { |t| {t + NewpageTile::HEIGHT, body_h}.min } + [body_h]
      starts.zip(ends)
    end
  end

  class Layout
    property page : Int32 = 0
    property page_count : Int32 = 1
    property page_span : {Float64, Float64} = {0.0, 0.0}

    # Whether a top-level tile is drawn on this page: it lies within the
    # page's span (and its 1 of clip). A newpage tile lies within both
    # pages it divides; nothing else can straddle a break, since a
    # `newpage` inside a group is refused.
    def on_page?(t : Tile) : Bool
      return true if @page_count == 1
      ymin, ymax = @page_span
      t.top >= ymin - 1e-9 && t.top + t.height(@context) <= ymax + Pages::CLIP + 1e-9
    end
  end

  module Svg
    # One SVG per page, in order (a diagram with no `newpage` is one).
    def self.render_pages(d : Diagram, measure : TextMeasure = TableMeasure.default) : Array(String)
      first = Layout.compute(d, measure)
      [render(first)] + (1...first.page_count).map { |i| render(Layout.compute(d, measure, i)) }
    end
  end
end
