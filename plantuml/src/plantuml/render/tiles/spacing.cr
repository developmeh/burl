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

    # An empty label (`== ==`, `====`, `== <U+00A0> ==`: empty once the
    # parser has trimmed it as Java does) has no box and no text, and
    # neither its line height nor `skinparam padding` counts: the tile is
    # 28 tall at any font size or padding, and 38 wide (measured
    # 2026-11-07 on 1.2026.8, plan 318 lane-puml-emptyitems). A label of
    # U+2003 or U+3000 is not empty and draws a box around the glyph.
    def empty? : Bool
      @divider.text.empty?
    end

    def height(ctx : Context) : Float64
      return BOX_PAD_Y + TILE_EXTRA if empty?
      line_height(ctx) + BOX_PAD_Y + TILE_EXTRA + 2 * TextPadding.of(ctx.diagram)
    end

    # The label as pieces when it holds a monospace run (`MonoLine`), its
    # tail with it: 1.2026.10 reads the label as the divider command
    # captured it, so `== ""mono"" ==` draws the space after the run as a
    # bold U+00A0 run of its own, where `== mono ==` draws none (measured
    # 2026-11-18, lane-pumlmono2). Nil for a label drawn as written.
    private def mono_line(ctx : Context) : Heads::Line?
      MonoLine.line(@divider.text + @divider.tail, ctx.font_size(nil, DIVIDER_SIZE), true, "divider", @divider.line_number, ctx.measure) || heading_line(ctx)
    end

    # A label that is a creole heading, `=` and text (11 S27): its text
    # alone, at the heading's size, bold. `===x===` draws `x=` at 17 and
    # `== =h ==` draws `h` at 17 (1.2026.10, 2026-12-06, plan 318
    # SEQCREOLE). A lone `=` is not one, and draws as written.
    private def heading_line(ctx : Context) : Heads::Line?
      return nil unless DividerTile.heading?(@divider.text)
      pieces = Creole.pieces(@divider.text, ctx.font_size(nil, DIVIDER_SIZE), "divider", @divider.line_number, headings: true, bold: true)
      Heads::Line.name(pieces, ctx.measure)
    end

    def self.heading?(text : String) : Bool
      !text.matches?(Creole::MONOSPACED) && text.size > 1 && text.starts_with?('=')
    end

    private def line_height(ctx : Context) : Float64
      mono_line(ctx).try(&.height(ctx.measure)) || ctx.measure.line_height(ctx.font_size(nil, DIVIDER_SIZE))
    end

    private def text_width(ctx : Context) : Float64
      ctx.measure.width(@divider.text, ctx.font_size(nil, DIVIDER_SIZE), bold: true)
    end

    # tw': the text as the oracle sizes the box, with what the label keeps
    # after it (`Divider#tail`) and no more
    # (`ComponentRoseDivider.java:88-99` measures the label as written;
    # 08 T142: `==tight==` 44.8 and `==tight ==` 48.18 on 1.2026.8, and
    # probes v0-v6, burl-ff's u8f `== sect  ==`, 2026-10-11).
    # Under `skinparam padding N` (`TextPadding`) the text's block, and so
    # the box, is 2N wider and taller, the text N further in (measured
    # 2026-10-15 on 1.2026.8: `== div ==` 36.552 x 25.706 at 0, 46.552 x
    # 35.706 at 5).
    private def boxed_width(ctx : Context) : Float64
      (mono_line(ctx).try(&.width) || text_width(ctx) + tail_width(ctx)) + 2 * TextPadding.of(ctx.diagram)
    end

    # The tail, as 1.2026.8 measured each character on 2026-11-07 (plan
    # 318, BUG SVGDIVTRIM): a space at its own advance, not emboldened;
    # U+0000 at Noto Sans's advance for it, 0, and so not emboldened; any
    # other control, which no face maps, as glyph 0 emboldened, 8.206 at
    # 13 pt. `== d<VT> <VT> ==` is 45.574 wide, `==d==` plus two of each.
    private def tail_width(ctx : Context) : Float64
      size = ctx.font_size(nil, DIVIDER_SIZE)
      @divider.tail.each_char.sum do |c|
        ctx.measure.covers?(c) ? ctx.measure.width(c.to_s, size) : ctx.measure.notdef_width(size, bold: true)
      end
    end

    def extent(ctx : Context) : {Float64, Float64}?
      {0.0, (empty? ? 0.0 : boxed_width(ctx)) + OWN_WIDTH}
    end

    def draw(layout : Layout, sink : DL::Sink) : Nil
      ctx = layout.context
      left, right = layout.left_border, layout.right_border
      top = layout.cy(@top)
      line = top + height(ctx) / 2 - 1
      return Draw.divider(sink.body, left, right, line, nil, layout.paints) if empty?
      lh = line_height(ctx)
      box_w = boxed_width(ctx) + BOX_PAD_X
      pad = TextPadding.of(ctx.diagram)
      box = Rect.new((left + right) / 2 - box_w / 2, top + BOX_TOP, box_w, lh + BOX_PAD_Y + 2 * pad)
      text = if ml = mono_line(ctx)
               MonoLine.runs(ml, box.x + TEXT_X + pad, box.y + 4 + pad, ctx.measure)
             else
               [TextRun.new(@divider.text, box.x + TEXT_X + pad, box.y + 4 + pad + ctx.measure.ascent(ctx.font_size(nil, DIVIDER_SIZE)), text_width(ctx), ctx.font_size(nil, DIVIDER_SIZE))]
             end
      Draw.divider(sink.body, left, right, line, {box, text}, layout.paints)
    end

    # The divider's x span and its line's y, on the canvas (the ref).
    def drawn(layout : Layout) : {Float64, Float64, Float64}
      line = layout.cy(@top) + height(layout.context) / 2 - 1
      {layout.left_border, layout.right_border, line}
    end
  end

  Tiles.register(Divider) do |el, index, _|
    d = el.as(Divider)
    raise Refused.new("a tab after a divider's label", d.line_number) if d.trailing_tab
    raise Refused.new("a multi-line divider", d.line_number) if d.text.includes?("\\n")
    raise Refused.new("an OpenIconic icon in a divider", d.line_number) if OpenIconic.in?(d.text)
    # A lone `_`, a `#` inside the label, a lone `"` and a `>` draw as
    # written (11 S25), except beside a monospace run.
    raise Refused.new("creole or an escape in a divider", d.line_number) if DiagramChecks.plain_or_run_creole?(d.text)
    raise Refused.new("creole strike-through in a divider", d.line_number) if DiagramChecks.creole_marks?(MonoLine.unwrapped(d.text), DiagramChecks::LineMarks::Divider)
    # `=====` draws a lone `=` as written, but `== = ==` draws 5.448
    # taller: the jar reads the `=` and the blank after it as an empty
    # heading (1.2026.10, 2026-12-06), which is unmeasured beyond that.
    raise Refused.new("a lone = before a blank in a divider", d.line_number) if d.text == "=" && !d.tail.empty?
    # A run's divider draws its tail (`DividerTile#mono_line`); a tail of
    # anything but spaces there is unmeasured.
    if d.text.matches?(Creole::MONOSPACED) && !d.tail.each_char.all?(' ')
      raise Refused.new("a divider's monospace label followed by a character other than a space", d.line_number)
    end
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

  # A delay, `...` or `...text...` (§8.10; T44): 28 tall bare, lh + 8 + 20
  # with its 11 pt label, which is centred between the first and the last
  # lifeline, 14 below the tile's top plus its ascent (measured
  # 2026-10-05: `...delayed...` at x 17.7061, y 253.2389 on a 227.48
  # tile). Every lifeline is broken over the tile's height: the layout
  # draws it dotted between two titled pieces (slice 2's
  # `Context#break_lifelines`), and slice 3 cuts an activation bar there.
  # From 2026-10-05 until slice 2 merged, a delay was refused by name.
  class DelayTile < Tile
    DELAY_SIZE = 11.0
    BARE       = 28.0
    LABEL_TOP  = 14.0
    LABEL_PAD  = 28.0 # lh + 8 + 20

    def initialize(@spacer : Spacer, index)
      super(@spacer, index)
    end

    def height(ctx : Context) : Float64
      # Under `skinparam padding N` (`TextPadding`) the label's block is 2N
      # larger, centred as before, its text N lower, and a bare delay is 2N
      # taller too (measured 2026-10-15 on 1.2026.8: `... d ...` 42.982 tall
      # at 0 and 52.982 at 5; `...` 10 taller at 5, 80 at 40).
      pad = 2 * TextPadding.of(ctx.diagram)
      (@spacer.text ? ctx.measure.line_height(ctx.font_size(nil, DELAY_SIZE)) + LABEL_PAD : BARE) + pad
    end

    def place(ctx : Context, top : Float64) : Float64
      @top = top
      h = height(ctx)
      ctx.break_lifelines(top, top + h)
      h
    end

    # `middle(first, last) ± w / 2` with `w` the label's width, none for a
    # bare delay (`DelayTile.getMinX`/`getMaxX` at v1.2026.8): the canvas
    # grows for a long label, and a group's frame takes it in (measured
    # 2026-10-05: a 186.757 label between two lifelines starts at the
    # canvas margin, and in a `loop` the frame starts 16 left of it, alike
    # under 1.2026.3 and 1.2026.8).
    def extent(ctx : Context) : {Float64, Float64}?
      mid = (ctx.columns.first.centre + ctx.columns.last.centre) / 2
      w = written.try { |t| ctx.measure.width(t, ctx.font_size(nil, DELAY_SIZE)) + 2 * TextPadding.of(ctx.diagram) } || 0.0
      {mid - w / 2, mid + w / 2}
    end

    # D1 (burl-ff, 2026-10-05). The label is sized as written, spaces and
    # all, and drawn without the spaces at either end, where it would have
    # started: `... 5 minutes later ...` reserves 83.6214, centred, and
    # draws `5 minutes later` (77.9014) one space (2.86) in from its left
    # (alike under 1.2026.3 and 1.2026.8; measured 2026-10-05). U+00A0 is
    # kept, and a label of spaces alone is drawn as it is (`...   ...`:
    # three, 8.58 wide, centred). Text art keeps the spaces, so the parser
    # does too. Returns the text drawn and how far in from the label's
    # left it starts.
    private def drawn(ctx : Context, text : String) : {String, Float64}
      s = text.lstrip(' ')
      lead = text[0, text.size - s.size]
      s = s.rstrip(' ')
      s.empty? ? {text, 0.0} : {s, ctx.measure.width(lead, ctx.font_size(nil, DELAY_SIZE))}
    end

    # The label as written, with a label of spaces alone in U+00A0, as the
    # oracle writes and measures it (8.58 for three, where three spaces
    # are 8.5799).
    private def written : String?
      @spacer.text.try { |t| t.blank? ? t.gsub(' ', '\u00A0') : t }
    end

    def draw(layout : Layout, sink : DL::Sink) : Nil
      return unless text = written
      ctx = layout.context
      label, lead = drawn(ctx, text)
      mid = (layout.columns.first.x + layout.columns.last.x) / 2
      y = layout.cy(@top) + LABEL_TOP + TextPadding.of(ctx.diagram) + ctx.measure.ascent(ctx.font_size(nil, DELAY_SIZE))
      x = mid - ctx.measure.width(text, ctx.font_size(nil, DELAY_SIZE)) / 2 + lead
      Draw.text(sink.body, TextRun.new(label, x, y, ctx.measure.width(label, ctx.font_size(nil, DELAY_SIZE)), ctx.font_size(nil, DELAY_SIZE)), fill: layout.paints.delay_font)
    end
  end

  Tiles.register(Spacer) do |el, index, _|
    s = el.as(Spacer)
    if s.kind.delay?
      text = s.text
      raise Refused.new("creole or an escape in a delay", s.line_number) if text && DiagramChecks.plain_creole?(text)
      raise Refused.new("creole strike-through, a heading or a separator in a delay", s.line_number) if text && DiagramChecks.creole_marks?(text, DiagramChecks::LineMarks::Delay)
      # `...\ttab\t...` draws `tab` at the middle exactly, which neither
      # its width as written nor a trimmed one gives (2026-10-05).
      raise Refused.new("a tab in a delay", s.line_number) if text && text.includes?('\t')
      DelayTile.new(s, index)
    else
      GapTile.new(s, index)
    end
  end

  module Draw
    # T43's drawing, in the oracle's order: the band, the two lines, the
    # box, the bold text.
    # The band and its two rules, then the box and its text, which an
    # empty divider has none of (`label` nil).
    def self.divider(l : Prims, left : Float64, right : Float64, line : Float64, label : {Rect, Array(TextRun)}?, p : Paints) : Nil
      rx = p.divider_radius
      l << DL::Rect.new(left, line, right - left, 3.0, p.band, rx: rx, ry: rx)
      {line, line + 3}.each { |y| l << DL::Line.new(left, y, right, y, p.rule) }
      return unless label
      box, t = label
      l << DL::Rect.new(box.x, box.y, box.w, box.h, p.divider, rx: rx, ry: rx)
      t.each { |r| bold(l, r, fill: p.divider_font) }
    end
  end
end

module PlantUML::Render
  # Every text here is drawn at `defaultFontSize` when it is set (07, T46),
  # and exactly as before under `defaultTextAlignment center` (T58): it
  # moves no text of these (measured 2026-10-11 on 1.2026.3 and 1.2026.8,
  # plan 318 lane-puml-geom6).
  FontSizes.honours(Divider)
  TextAlignment.honours(Divider)
  FontSizes.honours(Spacer)
  TextAlignment.honours(Spacer)
end
