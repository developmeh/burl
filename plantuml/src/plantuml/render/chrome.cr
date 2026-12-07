module PlantUML::Render
  # The chrome: the title, the caption, the header and the footer, the
  # ring `DiagramChromeFactory.create` puts outside the banner and the
  # legend (08 §8.16; plan 318, lane-puml-chrome). Measured on the 1.2026.8
  # jar (`149874a`) on 2026-10-16, 08 T159-T165.
  #
  # It wraps the canvas the diagram, the banner and the legend need,
  # less the image margin (5 a side, `SequenceDiagram.getDefaultMargins`),
  # which stays outside every layer (C2). Inside out: the title above, the
  # caption below, then the header on top and the footer at the bottom
  # together (C1). Each layer is the wider of what it wraps and its own
  # block, the wrapped part centred in it (`DecorateEntityImage`).
  class Chrome
    IMAGE_MARGIN = 5.0

    # One element's style (C3, `plantuml.skin`'s `document`): its font,
    # the text's inset in its block (the style's margin and padding), and
    # where its lines sit inside the block, whatever the block's own
    # alignment (C4). Its colour is the `Skin` role `{key, FONT}`.
    record Style, key : String, size : Float64, bold : Bool, inset : Float64, lines : LegendHorizontal

    TITLE   = Style.new("title", 14.0, true, 10.0, LegendHorizontal::Center)
    CAPTION = Style.new("caption", 14.0, false, 1.0, LegendHorizontal::Center)
    HEADER  = Style.new("header", 10.0, false, 0.0, LegendHorizontal::Right)
    FOOTER  = Style.new("footer", 10.0, false, 0.0, LegendHorizontal::Center)

    # What a `<style>` draws on one element (`Diagram#chrome_looks`; formal-spec 14 S38,
    # c8a2-a0005): a fill behind its text, its font's color and its size.
    record Look, back : String? = nil, font : String? = nil, size : Float64? = nil

    # How far an element's fill reaches past its text: the style's padding, inside its
    # inset (`document.title`'s `Padding 5`; the others have none).
    PADDING = {"title" => 5.0}

    # One element's text block: its lines and their widths, its size, and
    # where the block goes across its layer.
    class Block
      getter style : Style
      getter lines : Array(String)
      getter widths : Array(Float64)
      getter align : LegendHorizontal
      getter line : Int32
      getter pad : Float64
      getter line_height : Float64
      # Every line as pieces, with each one's height, when a line holds a
      # monospace run (`MonoLine`): the lines are then as tall as their
      # own runs. Nil for a block drawn as written.
      getter rows : Array(Heads::Line)?
      getter row_heights : Array(Float64)?

      def initialize(@style, @lines, @widths, @align, @line, @pad, @line_height, @rows = nil, @row_heights = nil)
      end

      # `TextBlockBordered`: the text, its inset on both sides, and 1.
      def width : Float64
        @widths.max + 2 * (@style.inset + @pad) + 1
      end

      def height : Float64
        (@row_heights.try(&.sum) || @lines.size * @line_height) + 2 * (@style.inset + @pad) + 1
      end

      # How far right a line `w` wide sits in the block's widest line,
      # where the style places its lines (C4).
      def slack(w : Float64, widest : Float64) : Float64
        case @style.lines
        when LegendHorizontal::Right then widest - w
        when LegendHorizontal::Left  then 0.0
        else                              (widest - w) / 2
        end
      end

      # The block's x in a layer `layer_w` wide.
      def x_in(layer_w : Float64) : Float64
        case @align
        when LegendHorizontal::Left  then 0.0
        when LegendHorizontal::Right then layer_w - width
        else                              (layer_w - width) / 2
        end
      end
    end

    getter title : Block?
    getter caption : Block?
    getter header : Block?
    getter footer : Block?

    def initialize(@title, @caption, @header, @footer)
    end

    # The chrome of page `page`. The first page's title is the diagram's;
    # a later page's is the text of the `newpage` that opens it, and a
    # bare `newpage` gives none. The rest is on every page (C6, T181).
    def self.of(ctx : Context, page : Int32) : Chrome?
      d = ctx.diagram
      title = if page == 0
                block(ctx, TITLE, d.title)
              else
                # Page `page` opens at the `page`th newpage: one inside a
                # group or a `&` is refused before layout, so every one is a
                # page break, in order.
                page_title(ctx, d.elements.compact_map(&.as?(Newpage))[page - 1])
              end
      return nil unless title || d.caption || d.header || d.footer
      new(title, block(ctx, CAPTION, d.caption),
        block(ctx, HEADER, d.header), block(ctx, FOOTER, d.footer))
    end

    # A newpage's title block, or nil for a bare `newpage`. The newpage's
    # tile builds it too, so a title the shard refuses refuses the whole
    # diagram from page 1, in pipe and file mode alike, as a document
    # title's refusal does; laid out per page, the pages before it would
    # draw (burl-support F1, 2026-11-06).
    def self.page_title(ctx : Context, np : Newpage) : Block?
      np.title.try { |t| block(ctx, TITLE, t, np.line_number, padded: false) }
    end

    # One element's block, or nil when the diagram has none. A one-line
    # form's `\n` splits it (C5); creole and an empty line are refused by
    # name, as in a legend. `line` and `padded` default to the heading's
    # own; a newpage's title passes its line, and is never a block.
    private def self.block(ctx : Context, style : Style, text : String?,
                           line : Int32 = ctx.diagram.heading_lines[style.key]? || 0,
                           padded : Bool = ctx.diagram.heading_padded.includes?(style.key)) : Block?
      return nil unless text
      d = ctx.diagram
      d.chrome_looks[style.key]?.try(&.size).try { |s| style = style.copy_with(size: s) }
      # A block line's own spaces are measured too, and the parser has
      # trimmed them (C5): refused by name rather than centred wrong.
      raise Refused.new("a #{style.key} block line with spaces at its start or end", line) if padded
      lines = text.split('\n').flat_map(&.split("\\n"))
      lines.each do |l|
        raise Refused.new("an empty line in a #{style.key}", line) if l.strip.empty?
        raise Refused.new("an OpenIconic icon in a #{style.key}", line) if OpenIconic.in?(l)
        raise Refused.new("creole or an escape in a #{style.key}", line) if DiagramChecks.plain_or_run_creole?(l)
        raise Refused.new("creole strike-through, a heading or a separator in a #{style.key}", line) if DiagramChecks.creole_marks?(MonoLine.unwrapped(l), DiagramChecks::LineMarks::Block)
      end
      m = ctx.measure
      # A header is on the right unless `skinparam defaultTextAlignment center`
      # moves it to the middle (probed on 1.2026.10 on sequence, description and
      # class pages alike: PAGECHROME, 12 S42); its lines' own alignment under it
      # is unmeasured.
      centred = style.key == "header" && TextAlignment.default(ctx) == "center"
      if centred && !d.heading_aligns["header"]? && lines.size > 1
        raise Refused.new("a header of more than one line under defaultTextAlignment center", line)
      end
      align = d.heading_aligns[style.key]? || (style.key == "header" && !centred ? LegendHorizontal::Right : LegendHorizontal::Center)
      if rows = MonoLine.lines(lines, style.size, style.bold, style.key, line, m)
        return Block.new(style, lines, rows.map(&.width), align, line, TextPadding.of(d), m.line_height(style.size), rows, rows.map(&.height(m)))
      end
      Block.new(style, lines, lines.map { |l| m.width(l, style.size, bold: style.bold) }, align, line,
        TextPadding.of(d), m.line_height(style.size))
    end

    # The canvas around one `w` by `h` (its image margins in): its size,
    # where that block's top left goes in it, and each block's top left.
    def canvas(w : Float64, h : Float64) : {Float64, Float64, Float64, Float64, Hash(String, {Float64, Float64})}
      cur_w, cur_h = w - 2 * IMAGE_MARGIN, h - 2 * IMAGE_MARGIN
      inner_x = inner_y = 0.0
      at = {} of String => {Float64, Float64}
      shift = ->(dx : Float64, dy : Float64) do
        at.each { |k, (x, y)| at[k] = {x + dx, y + dy} }
        inner_x += dx
        inner_y += dy
      end
      if t = @title
        new_w = {cur_w, t.width}.max
        shift.call((new_w - cur_w) / 2, t.height)
        at["title"] = {t.x_in(new_w), 0.0}
        cur_w, cur_h = new_w, cur_h + t.height
      end
      if c = @caption
        new_w = {cur_w, c.width}.max
        shift.call((new_w - cur_w) / 2, 0.0)
        at["caption"] = {c.x_in(new_w), cur_h}
        cur_w, cur_h = new_w, cur_h + c.height
      end
      hd, ft = @header, @footer
      if hd || ft
        new_w = ([cur_w] + [hd, ft].compact.map(&.width)).max
        hh = hd.try(&.height) || 0.0
        shift.call((new_w - cur_w) / 2, hh)
        hd.try { |b| at["header"] = {b.x_in(new_w), 0.0} }
        ft.try { |b| at["footer"] = {b.x_in(new_w), hh + cur_h} }
        cur_w, cur_h = new_w, hh + cur_h + (ft.try(&.height) || 0.0)
      end
      at.each { |k, (x, y)| at[k] = {x + IMAGE_MARGIN, y + IMAGE_MARGIN} }
      {cur_w + 2 * IMAGE_MARGIN, cur_h + 2 * IMAGE_MARGIN, inner_x, inner_y, at}
    end

    # Every block drawn at the places `canvas` gave, in the order 1.2026.8
    # writes them (C9): the header and the title, then the caption and
    # the footer.
    def drawn(ctx : Context, at : Hash(String, {Float64, Float64})) : Array(ChromeDraw)
      m = ctx.measure
      [@header, @title, @caption, @footer].compact.map do |b|
        x0, y0 = at[b.style.key]
        inset = b.style.inset + b.pad
        widest = b.widths.max
        look = ctx.diagram.chrome_looks[b.style.key]?
        # A `<style>` fill: the text's box, its style's padding round it (14 S38).
        back = look.try(&.back).try do |c|
          raise Refused.new("a <style> BackGroundColor on a #{b.style.key} with a monospace run or a padding", b.line) if b.rows || b.pad != 0
          pad = PADDING[b.style.key]? || 0.0
          {x0 + inset - pad, y0 + inset - pad, widest + 2 * pad, b.lines.size * b.line_height + 2 * pad, c}
        end
        if rows = b.rows
          next ChromeDraw.new(b.style.key, MonoLine.stacked(rows, x0 + inset, y0 + inset, m) { |row| b.slack(row.width, widest) }, b.line)
        end
        runs = b.lines.map_with_index do |l, i|
          slack = b.slack(b.widths[i], widest)
          # A line is placed with its spaces and drawn without them, the
          # text moved past the leading ones (C5; corpus c0063,
          # `title A \n B`: `A ` centred, `B` one space right).
          shown = l.strip(' ')
          lead = m.width(l[0, l.size - l.lstrip(' ').size], b.style.size, bold: b.style.bold)
          TextRun.new(shown, x0 + inset + slack + lead, y0 + inset + m.ascent(b.style.size) + i * b.line_height,
            m.width(shown, b.style.size, bold: b.style.bold), b.style.size, bold: b.style.bold)
        end
        ChromeDraw.new(b.style.key, runs, b.line, back, look.try(&.font))
      end
    end
  end

  # One chrome element as drawn: its class, its lines, and its source line
  # (the oracle's `data-source-line`, counted from 0); and a `<style>`'s fill behind it,
  # as x, y, width, height and color, and its font's color (14 S38).
  class ChromeDraw
    getter klass : String
    getter runs : Array(TextRun)
    getter line : Int32
    getter back : {Float64, Float64, Float64, Float64, String}?
    getter font : String?

    def initialize(@klass, @runs, @line, @back = nil, @font = nil)
    end

    # Written before the diagram (the header and the title) or after it.
    def before? : Bool
      {"header", "title"}.includes?(@klass)
    end
  end

  class Layout
    property chrome : Array(ChromeDraw) = [] of ChromeDraw
  end

  module Draw
    # A chrome line whose colour is `transparent`, `none` or `background`
    # writes nothing, not even its group, and keeps its room on the
    # canvas (07 T141).
    def self.chrome(l : Prims, d : ChromeDraw, p : Paints) : Nil
      fill = d.font.try { |c| DL::Colour.new(c) } || p.font(d.klass)
      return if fill.none?
      g = [] of DL::Prim
      d.back.try { |(x, y, w, h, c)| g << DL::Rect.new(x, y, w, h, DL::Paint.new(fill: c, stroke: DL::Stroke.new(DL::NONE, 1.0, widthless: true))) }
      d.runs.each { |t| text(g, t, fill: fill) }
      l << DL::Group.new(g, klass: d.klass, source_line: d.line - 1)
    end
  end
end
