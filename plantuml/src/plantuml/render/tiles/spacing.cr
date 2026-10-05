module PlantUML::Render
  # A divider, `== text ==` (08-layout.md §8.10; T43): a tile across the
  # whole diagram, a double line at its middle and the text, bold, in a
  # box centred on the diagram. Measured against PlantUML 1.2026.3 on
  # 2026-10-05 (`== divider text ==`): the tile is lh + 8 + 20; the box is
  # 10 below the tile's top, lh + 8 tall and tw' + 14 wide, where tw' is
  # the bold text **plus one regular space** (the oracle measures the
  # text with an extra space, T43); the text sits 6 into the box; the two
  # lines run border to border at the tile's middle -1 and +2, with a
  # 3-tall `#EEEEEE` band between; and the divider's own width, tw' + 38,
  # can widen the diagram.
  class DividerTile < Tile
    DIVIDER_SIZE = 13.0
    BOX_TOP      = 10.0 # the box's top, below the tile's
    BOX_PAD_Y    =  8.0 # the box: lh + 8 tall (padding 4)
    BOX_PAD_X    = 14.0 # the box: tw' + 14 wide
    TEXT_X       =  6.0 # the text, into the box
    TILE_EXTRA   = 20.0 # the tile: the box + 20
    OWN_WIDTH    = 38.0 # the divider's own width: tw' + 8 + 30

    getter divider : Divider

    def initialize(@divider, index)
      super(@divider, index)
    end

    def height(ctx : Context) : Float64
      ctx.measure.line_height(DIVIDER_SIZE) + BOX_PAD_Y + TILE_EXTRA
    end

    private def text_width(ctx : Context) : Float64
      ctx.measure.width(@divider.text, DIVIDER_SIZE, bold: true)
    end

    # tw': the text as the oracle sizes the box, with one more space.
    private def boxed_width(ctx : Context) : Float64
      text_width(ctx) + ctx.measure.width(" ", DIVIDER_SIZE)
    end

    def extent(ctx : Context) : {Float64, Float64}?
      {0.0, boxed_width(ctx) + OWN_WIDTH}
    end

    def draw(layout : Layout, svg : SvgOut) : Nil
      ctx = layout.context
      left, right = Constants::CANVAS_MARGIN, layout.width - Constants::CANVAS_MARGIN
      top = layout.cy(@top)
      line = top + height(ctx) / 2 - 1
      lh = ctx.measure.line_height(DIVIDER_SIZE)
      box_w = boxed_width(ctx) + BOX_PAD_X
      box = Rect.new((left + right) / 2 - box_w / 2, top + BOX_TOP, box_w, lh + BOX_PAD_Y)
      text = TextRun.new(@divider.text, box.x + TEXT_X, box.y + 4 + ctx.measure.ascent(DIVIDER_SIZE), text_width(ctx), DIVIDER_SIZE)
      Svg.divider(svg.body, left, right, line, box, text)
    end

    # The divider's x span and its line's y, on the canvas (the ref).
    def drawn(layout : Layout) : {Float64, Float64, Float64}
      line = layout.cy(@top) + height(layout.context) / 2 - 1
      {Constants::CANVAS_MARGIN, layout.width - Constants::CANVAS_MARGIN, line}
    end
  end

  Tiles.register(Divider) do |el, index, _|
    d = el.as(Divider)
    raise Refused.new("an empty divider", d.line_number) if d.text.strip.empty?
    raise Refused.new("a multi-line divider", d.line_number) if d.text.includes?("\\n")
    raise Refused.new("creole or an escape in a divider", d.line_number) if d.text.matches?(DiagramChecks::CREOLE)
    DividerTile.new(d, index)
  end

  # A gap, `|||` or `||N||` (§8.10; T45): N pixels of nothing, 25 bare.
  class GapTile < Tile
    GAP_DEFAULT = 25.0

    def initialize(@spacer : Spacer, index)
      super(@spacer, index)
    end

    def height(ctx : Context) : Float64
      @spacer.pixels.try(&.to_f) || GAP_DEFAULT
    end
  end

  # A delay, `...` or `...text...` (§8.10; T44), is refused until slice 2
  # lands: the oracle splits every lifeline around it, and that split is
  # slice 2's (`ctx.break_lifelines`), so drawing one now would draw it
  # wrong. Its tile (28 bare, lh(11) + 28 labelled, the label centred
  # between the first and last lifelines) was measured and built in
  # 08d83bc6, and comes back on top of slice 2.
  Tiles.register(Spacer) do |el, index, _|
    s = el.as(Spacer)
    raise Refused.new("a delay, until slice 2's lifeline breaks", s.line_number) if s.kind.delay?
    GapTile.new(s, index)
  end

  module Svg
    # T43's drawing, in the oracle's order: the band, the two lines, the
    # box, the bold text.
    def self.divider(io : IO, left : Float64, right : Float64, line : Float64, box : Rect, t : TextRun) : Nil
      io << %(<rect fill="#EEEEEE" height="3" style="stroke:#EEEEEE;stroke-width:1;" width="#{num(right - left)}" x="#{num(left)}" y="#{num(line)}"/>)
      {line, line + 3}.each do |y|
        io << %(<line style="stroke:#000000;stroke-width:1;" x1="#{num(left)}" x2="#{num(right)}" y1="#{num(y)}" y2="#{num(y)}"/>)
      end
      io << %(<rect fill="#EEEEEE" height="#{num(box.h)}" style="stroke:#000000;stroke-width:2;" width="#{num(box.w)}" x="#{num(box.x)}" y="#{num(box.y)}"/>)
      io << %(<text fill="#000000" font-family="sans-serif" font-size="#{num(t.size)}" font-weight="700" lengthAdjust="spacing" )
      io << %(textLength="#{num(t.width)}" x="#{num(t.x)}" y="#{num(t.y)}">#{escape(t.text)}</text>)
    end
  end
end
