module PlantUML::Render
  # A `ref over` as drawn, on the canvas: its frame, its tab (drawn at
  # integer size), the word `ref` and its text lines.
  record RefDraw, frame : Rect, tab : Rect, keyword : TextRun, texts : Array(TextRun)

  # `ref over X, Y : text` (05 S10-S13; 08 T59): a tile of its own, a
  # frame from the first named head's left + 2 to the last one's right
  # - 2, widened for its tab and its text. Measured 2026-10-05 against
  # PlantUML 1.2026.3 (T59 says 1.2026.8 draws the same) on nine
  # diagrams:
  #
  # - the frame starts at the tile's top and is `hh + n * lh(12) + 8`
  #   tall, `hh` = lh(13) + 2 as a group's; the tile is 5 taller
  #   (T59: 44.05 and 49.05);
  # - its width is at least `ref` bold 13 + 45 and the widest line + 8;
  #   when it names two columns or more, the last one is pushed so its
  #   head's right - 2 reaches the frame's right (`see other`: B moves
  #   to 65.842); over one column it overhangs instead, and the canvas
  #   grows by it (`ref over A : x` leaves B at 54.496, canvas 88);
  # - the tab is drawn truncated to integers (63 x 19 for a 63.392 x
  #   19.706 tab), `ref` at its left + 13 on the top + 2 + ascent;
  # - each line is centred in the frame, the first baseline at the top +
  #   trunc(hh) + 4 + ascent(12), one lh(12) apart; a `\n` in the
  #   one-line form breaks (`two\nlines` draws two lines).
  class RefTile < Tile
    KEYWORD      = "ref"
    KEYWORD_SIZE = 13.0
    TEXT_SIZE    = 12.0
    HEAD_INSET   =  2.0 # the frame inside the named heads
    TAB_EXTRA    = 45.0 # the tab: `ref` + 45, as a group's (13 + 32)
    TEXT_PAD     =  4.0 # each side of the widest line
    KEYWORD_X    = 13.0
    TEXT_TOP     =  4.0 # below the drawn tab
    FRAME_EXTRA  =  8.0
    TILE_EXTRA   =  5.0

    getter ref : Ref

    def initialize(@ref, index)
      super(@ref, index)
    end

    def lines : Array(String)
      @ref.text.split(/\\n|\n/)
    end

    private def header_height(ctx : Context) : Float64
      ctx.measure.line_height(KEYWORD_SIZE) + 2
    end

    private def frame_height(ctx : Context) : Float64
      header_height(ctx) + lines.size * ctx.measure.line_height(TEXT_SIZE) + FRAME_EXTRA
    end

    def height(ctx : Context) : Float64
      frame_height(ctx) + TILE_EXTRA
    end

    private def tab_width(ctx : Context) : Float64
      ctx.measure.width(KEYWORD, KEYWORD_SIZE, bold: true) + TAB_EXTRA
    end

    # The frame's least width: its tab, and its widest line padded.
    def min_width(ctx : Context) : Float64
      {tab_width(ctx), lines.max_of { |l| ctx.measure.width(l, TEXT_SIZE) } + 2 * TEXT_PAD}.max
    end

    # The first and the last named columns, by index.
    def ends(ctx : Context) : {Column, Column}
      cols = @ref.participants.map { |id| ctx.column(id) }
      {cols.min_by(&.index), cols.max_by(&.index)}
    end

    # The frame in body x.
    def frame_x(ctx : Context) : {Float64, Float64}
      lo, hi = ends(ctx)
      left = lo.left + HEAD_INSET
      {left, {hi.right - HEAD_INSET, left + min_width(ctx)}.max}
    end

    def constrain(ctx : Context, x : XSolver) : Nil
      lo, hi = ends(ctx)
      return if lo.index == hi.index
      x.at_least(hi.index, XSolver::Anchor::Right, lo.index, XSolver::Anchor::Left, min_width(ctx) + 2 * HEAD_INSET)
    end

    def extent(ctx : Context) : {Float64, Float64}?
      left, right = frame_x(ctx)
      {left - HEAD_INSET, right + HEAD_INSET}
    end

    def drawn(layout : Layout) : RefDraw
      ctx = layout.context
      left, right = frame_x(ctx)
      top = layout.cy(@top)
      frame = Rect.new(layout.cx(left), top, right - left, frame_height(ctx))
      tab = Rect.new(frame.x, top, tab_width(ctx).to_i.to_f, header_height(ctx).to_i.to_f)
      m = ctx.measure
      kw = TextRun.new(KEYWORD, frame.x + KEYWORD_X, top + 2 + m.ascent(KEYWORD_SIZE),
        m.width(KEYWORD, KEYWORD_SIZE, bold: true), KEYWORD_SIZE)
      first = top + tab.h + TEXT_TOP + m.ascent(TEXT_SIZE)
      runs = lines.map_with_index do |l, i|
        w = m.width(l, TEXT_SIZE)
        TextRun.new(l, frame.x + (frame.w - w) / 2, first + i * m.line_height(TEXT_SIZE), w, TEXT_SIZE)
      end
      RefDraw.new(frame, tab, kw, runs)
    end

    def draw(layout : Layout, svg : SvgOut) : Nil
      Svg.ref(svg.body, drawn(layout))
    end

    def self.check(r : Ref) : Nil
      ln = r.line_number
      raise Refused.new("a ref's colour", ln) if r.color
      raise Refused.new("a ref's link", ln) if r.url
      raise Refused.new("an empty ref", ln) if r.text.strip.empty?
      raise Refused.new("creole or an escape in a ref", ln) if r.text.gsub("\\n", "\n").matches?(DiagramChecks::CREOLE)
    end
  end

  Tiles.register(Ref) do |el, index, _|
    r = el.as(Ref)
    RefTile.check(r)
    RefTile.new(r, index)
  end

  module Svg
    # T59's order: the frame, then the tab over it, `ref`, the lines.
    def self.ref(io : IO, r : RefDraw) : Nil
      f, t, cut = r.frame, r.tab, GroupTile::TAB_CUT
      io << %(<rect fill="none" height="#{num(f.h)}" style="stroke:#000000;stroke-width:1.5;" width="#{num(f.w)}" x="#{num(f.x)}" y="#{num(f.y)}"/>)
      io << %(<path d="M#{num(t.x)},#{num(t.y)} L#{num(t.right)},#{num(t.y)} L#{num(t.right)},#{num(t.bottom - cut)} )
      io << %(L#{num(t.right - cut)},#{num(t.bottom)} L#{num(t.x)},#{num(t.bottom)} L#{num(t.x)},#{num(t.y)}" )
      io << %(fill="#EEEEEE" style="stroke:#000000;stroke-width:2;"/>)
      bold(io, r.keyword)
      r.texts.each { |l| text(io, l) }
    end
  end
end
