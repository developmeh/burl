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
    # The notes written against this ref (A13f, `ReferenceTile`): the last
    # one on each side; an
    # earlier one on that side is not drawn at all (the constructor keeps
    # one component a side). Each stands at the ref's top, the row the
    # ref's own height.
    getter note_left : NoteTile? = nil
    getter note_right : NoteTile? = nil

    def initialize(@ref, index)
      super(@ref, index)
    end

    def attach(note : NoteTile) : Nil
      note.on_ref = self
      if note.note.position.right?
        @note_right.try { |n| @children.delete(n) }
        @note_right = note
      else
        @note_left.try { |n| @children.delete(n) }
        @note_left = note
      end
      @children << note
    end

    # `getMinX`/`getMaxX` without the notes: the heads' outer edges, the
    # right one at least the frame's width on (`init`).
    def bounds(ctx : Context) : {Float64, Float64}
      left, right = frame_x(ctx)
      {left - HEAD_INSET, right + HEAD_INSET}
    end

    def place(ctx : Context, top : Float64) : Float64
      @top = top
      @children.each(&.place(ctx, top))
      height(ctx)
    end

    # Each note with the bottom of its drawn outline, in body y. The row
    # stays the ref's height, so a taller note hangs below it, and a later
    # row starts under the ref, not the note. Only the body's end reaches
    # past it, and a newpage refuses it (Layout#run; A13f, r07, h07).
    def note_outlines(ctx : Context) : Array({NoteTile, Float64})
      [@note_left, @note_right].compact.map { |n| {n, n.top + NoteTile::MARGIN + (n.height(ctx) - 2 * NoteTile::MARGIN).to_i} }
    end

    # The lowest outline among the notes, which can hang below the ref's
    # row (A13f). An rnote counts 1 less: it is a rectangle, and
    # `LimitFinder.drawRectangle` bounds one at its height less 1, where a
    # folded note's or an hnote's points count as drawn.
    def ink_bottom(ctx : Context) : Float64?
      note_outlines(ctx).max_of? { |(n, b)| n.note.shape.rectangle? ? b - 1 : b }
    end

    # A blank line is a no-break space a space wide, as a note's is
    # (measured 2026-10-11 on 1.2026.3: `ab` / `` / `cd` draws `&#160;`
    # 3.12 wide, centred as one; 1.2026.8 draws a space there).
    # An empty text is no lines at all (see `frame_height`).
    def lines : Array(String)
      return [] of String if @ref.text.empty?
      @ref.text.split(/\\n|\n/).map { |l| l.empty? ? NoteTile::BLANK : l }
    end

    # A line's width as written, trailing spaces and tabs included (a
    # note's rule, `NoteTile.written_width`).
    private def line_width(ctx : Context, l : String) : Float64
      NoteTile.written_width(ctx, l == NoteTile::BLANK ? " " : l, ctx.font_size(nil, TEXT_SIZE))
    end

    # Under `skinparam padding N` (`TextPadding`) the keyword's block and the
    # text's are each 2N larger, each text N further in: the tab 2N wider
    # and taller, the frame 4N taller (measured 2026-10-15 on 1.2026.8:
    # `ref over A, B : r1` 63.392 x 44.05 at 0, 73.392 x 64.05 at 5).
    private def pad(ctx : Context) : Float64
      TextPadding.of(ctx.diagram)
    end

    private def header_height(ctx : Context) : Float64
      ctx.measure.line_height(ctx.font_size(nil, KEYWORD_SIZE)) + 2 + 2 * pad(ctx)
    end

    # An empty ref (`ref over A :`, or a block holding nothing but one
    # blank or whitespace line, which the shared indentation takes) has no
    # text block, so neither its lines nor their padding count: the frame
    # is the header + 8, 27.706 tall at padding 0 and 37.706 at 5, and as
    # wide as its tab (measured 2026-11-07 on 1.2026.8, plan 318
    # lane-puml-emptyitems). A block of two such lines draws two blanks.
    private def frame_height(ctx : Context) : Float64
      return header_height(ctx) + FRAME_EXTRA if lines.empty?
      header_height(ctx) + lines.size * ctx.measure.line_height(ctx.font_size(nil, TEXT_SIZE)) + 2 * pad(ctx) + FRAME_EXTRA
    end

    def height(ctx : Context) : Float64
      frame_height(ctx) + TILE_EXTRA
    end

    private def tab_width(ctx : Context) : Float64
      ctx.measure.width(KEYWORD, ctx.font_size(nil, KEYWORD_SIZE), bold: true) + TAB_EXTRA + 2 * pad(ctx)
    end

    # The frame's least width: its tab, and its widest line padded.
    def min_width(ctx : Context) : Float64
      return tab_width(ctx) if lines.empty?
      {tab_width(ctx), lines.max_of { |l| line_width(ctx, l) } + 2 * TEXT_PAD + 2 * pad(ctx)}.max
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
      lo, hi = bounds(ctx)
      lo -= @note_left.try(&.preferred_width(ctx)) || 0.0
      hi += @note_right.try(&.preferred_width(ctx)) || 0.0
      {lo, hi}
    end

    def drawn(layout : Layout) : RefDraw
      ctx = layout.context
      left, right = frame_x(ctx)
      top = layout.cy(@top)
      frame = Rect.new(layout.cx(left), top, right - left, frame_height(ctx))
      tab = Rect.new(frame.x, top, tab_width(ctx).to_i.to_f, header_height(ctx).to_i.to_f)
      m = ctx.measure
      kw = TextRun.new(KEYWORD, frame.x + KEYWORD_X + pad(ctx), top + 2 + pad(ctx) + m.ascent(ctx.font_size(nil, KEYWORD_SIZE)),
        m.width(KEYWORD, ctx.font_size(nil, KEYWORD_SIZE), bold: true), ctx.font_size(nil, KEYWORD_SIZE))
      first = top + tab.h + TEXT_TOP + pad(ctx) + m.ascent(ctx.font_size(nil, TEXT_SIZE))
      runs = lines.each_with_index.flat_map do |l, i|
        # Centred as written, or under `defaultTextAlignment left` at the
        # frame's left + 4 (measured 2026-10-11: both versions on one- and
        # two-line refs; burl-ff's g218, g347 and g575 now equal 1.2026.8).
        # Drawn trimmed from where it would have started, a run per tab-cut
        # piece (a note's rule, `NoteTile.drawn_runs`; burl-ff, 2026-10-11:
        # `ab     ` drew untrimmed, `  cd` drew its spaces as text).
        x = TextAlignment.left?(ctx) ? frame.x + TEXT_PAD + pad(ctx) : frame.x + (frame.w - line_width(ctx, l)) / 2
        NoteTile.drawn_runs(ctx, l, ctx.font_size(nil, TEXT_SIZE)).map do |text, dx|
          TextRun.new(text, x + dx, first + i * m.line_height(ctx.font_size(nil, TEXT_SIZE)), line_width(ctx, text), ctx.font_size(nil, TEXT_SIZE))
        end
      end.to_a
      RefDraw.new(frame, tab, kw, runs)
    end

    def draw(layout : Layout, sink : DL::Sink) : Nil
      Draw.ref(sink.body, drawn(layout), layout.paints)
      @children.each(&.draw(layout, sink))
    end

    def self.check(r : Ref) : Nil
      ln = r.line_number
      raise Refused.new("a ref's colour", ln) if r.color
      raise Refused.new("a ref's link", ln) if r.url
      raise Refused.new("creole or an escape in a ref", ln) if DiagramChecks.creole?(r.text.gsub("\\n", "\n"))
      raise Refused.new("creole strike-through, a heading or a separator in a ref", ln) if DiagramChecks.creole_marks?(r.text, DiagramChecks::LineMarks::Block)
    end
  end

  Tiles.register(Ref) do |el, index, ctx|
    r = el.as(Ref)
    RefTile.check(r)
    # A ref drawn first on a page after a `newpage` (only lifeline commands
    # between) leaves a 1-pixel sliver of its frame at the foot of the page
    # before: 1.2026.8 draws every tile on every page under the page's clip,
    # which reaches 1 past the page's end (burl-ff's np316, np538, np91,
    # u8f f155, f239, f281, 2026-10-11, with or without any activation). The
    # shard draws a tile only on its own page, so refused.
    j = index - 1
    while j >= 0 && ctx.diagram.elements[j].is_a?(Lifeline | BareDeactivate | Autoactivate)
      j -= 1
    end
    raise Refused.new("a ref first on a page after a newpage", r.line_number) if j >= 0 && ctx.diagram.elements[j].is_a?(Newpage)
    RefTile.new(r, index)
  end

  module Draw
    # T59's order: the frame, then the tab over it, `ref`, the lines.
    def self.ref(l : Prims, r : RefDraw, p : Paints) : Nil
      f = r.frame
      l << DL::Rect.new(f.x, f.y, f.w, f.h, p.ref_frame)
      l << tab(r.tab, p.ref_tab)
      bold(l, r.keyword, fill: p.ref_font)
      r.texts.each { |t| text(l, t, fill: p.ref_font) }
    end
  end
end

module PlantUML::Render
  # Every text here is drawn at `defaultFontSize` when it is set (07, T46),
  # and exactly as before under `defaultTextAlignment center` (T58): it
  # moves no text of these (measured 2026-10-11 on 1.2026.3 and 1.2026.8,
  # plan 318 lane-puml-geom6). `defaultTextAlignment left` moves the lines
  # to the frame's left + 4 (`TextAlignment.left?`), and no other text in a
  # diagram drawing every kind of element (measured on 1.2026.8 the same
  # day).
  FontSizes.honours(Ref)
  TextAlignment.honours(Ref)
end
