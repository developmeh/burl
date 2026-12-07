# An `<image>`'s PNG is written here alone, so the renderer without this
# file (`spec/no_svg/renderer.cr`) links neither.
require "base64"
require "../png/writer"

module PlantUML::Render
  # The SVG of a page's display list (`DL::Document`, `Page.build`),
  # written with the oracle's conventions: PlantUML 1.2026.3's header for
  # a teoz diagram (T1 p02, read 2026-10-04), every element's attributes
  # in alphabetical order as the oracle writes them, numbers to four
  # decimals with trailing zeros dropped. Plan 318 decision F (Paul,
  # 2026-10-04: "Both"): the same SVG is read by `OracleGeometry`, the
  # reader the oracle's own SVG goes through, so the two can be compared
  # shape for shape.
  #
  # This is the only file in the renderer that writes SVG (slice DL; the
  # gate is `spec/display_list_spec.cr`). Tiles append primitives to a
  # `DL::Sink`; what to draw and in which order is theirs and `Page`'s.
  module Svg
    def self.render(layout : Layout) : String
      serialise(Page.build(layout))
    end

    # One SVG per page, in order (a diagram with no `newpage` is one).
    def self.render_pages(d : Diagram, measure : TextMeasure = TableMeasure.default) : Array(String)
      first = Layout.compute(d, measure)
      [render(first)] + (1...first.page_count).map { |i| render(Layout.compute(d, measure, i)) }
    end

    def self.serialise(doc : DL::Document) : String
      w, h = doc.width, doc.height
      String.build do |io|
        if doc.kind == "REFUSED"
          io << %(<?xml version="1.0" encoding="us-ascii" standalone="no"?>)
          io << %(<svg xmlns="http://www.w3.org/2000/svg" data-diagram-type="REFUSED" height="#{h}px" width="#{w}px" viewBox="0 0 #{w} #{h}">)
          doc.items.each { |p| element(io, p) }
          io << "</svg>"
        else
          background = doc.background.try { |b| "background:#{a(b)};" }
          io << %(<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" contentStyleType="text/css" )
          io << %(data-diagram-type="#{a(doc.kind)}" height="#{num(doc.exact_height)}px" preserveAspectRatio="none" )
          io << %(style="width:#{w}px;height:#{h}px;#{background}" version="1.1" viewBox="0 0 #{w} #{h}" )
          io << %(width="#{num(doc.exact_width)}px" zoomAndPan="magnify">)
          defs(io, doc.gradients)
          io << "<g>"
          doc.items.each { |p| element(io, p) }
          io << %(</g></svg>)
        end
      end
    end

    # The page's `<defs>`: empty, or its gradients as
    # `SvgGraphics.createSvgGradient` writes them (a state diagram's,
    # plan 1355 S10; w31).
    private def self.defs(io : IO, gradients : Array(DL::Gradient)) : Nil
      if gradients.empty?
        io << "<defs/>"
        return
      end
      io << "<defs>"
      gradients.each do |g|
        x1, y1, x2, y2 = case g.policy
                         when '|'  then {"0%", "50%", "100%", "50%"}
                         when '\\' then {"0%", "100%", "100%", "0%"}
                         when '-'  then {"50%", "0%", "50%", "100%"}
                         else           {"0%", "0%", "100%", "100%"}
                         end
        io << %(<linearGradient x1="#{x1}" y1="#{y1}" x2="#{x2}" y2="#{y2}" id="#{a(g.id)}">)
        io << %(<stop stop-color="#{short(g.from)}" offset="0%"/><stop stop-color="#{short(g.to)}" offset="100%"/></linearGradient>)
      end
      io << "</defs>"
    end

    # `SvgGraphics.shortenColor`: `#FF0000` as `#F00` when each pair is
    # one digit twice (w31's stops).
    private def self.short(hex : String) : String
      m = hex.match(/\A#([0-9A-F])\1([0-9A-F])\2([0-9A-F])\3\z/) || return hex
      "##{m[1]}#{m[2]}#{m[3]}"
    end

    # One primitive, by its kind (one `write` per kind below).
    def self.element(io : IO, p : DL::Prim) : Nil
      write(io, p)
    end

    private def self.write(io : IO, p : DL::Group) : Nil
      io << "<g"
      p.klass.try { |k| io << %( class="#{a(k)}") }
      p.source_line.try { |l| io << %( data-source-line="#{l}") }
      io << ">"
      p.title.try { |t| io << (t.empty? ? "<title/>" : "<title>#{title(t)}</title>") }
      p.children.each { |c| element(io, c) }
      io << "</g>"
    end

    private def self.write(io : IO, p : DL::Rect) : Nil
      io << "<rect"
      fill(io, p.paint)
      attr(io, "height", p.h)
      p.rx.try { |v| attr(io, "rx", v) }
      p.ry.try { |v| attr(io, "ry", v) }
      style(io, p.paint)
      attr(io, "width", p.w)
      attr(io, "x", p.x)
      attr(io, "y", p.y)
      io << "/>"
    end

    private def self.write(io : IO, p : DL::Line) : Nil
      io << "<line"
      fill(io, p.paint)
      style(io, p.paint, bare_none: true)
      attr(io, "x1", p.x1)
      attr(io, "x2", p.x2)
      attr(io, "y1", p.y1)
      attr(io, "y2", p.y2)
      io << "/>"
    end

    private def self.write(io : IO, p : DL::Poly) : Nil
      io << (p.closed? ? "<polygon" : "<polyline")
      fill(io, p.paint)
      io << %( points=") << p.points.join(',') { |(x, y)| "#{num(x)},#{num(y)}" } << '"'
      style(io, p.paint, miter: p.closed?, bare_none: true)
      io << "/>"
    end

    private def self.write(io : IO, p : DL::Ellipse) : Nil
      io << "<ellipse"
      attr(io, "cx", p.cx)
      attr(io, "cy", p.cy)
      fill(io, p.paint)
      attr(io, "rx", p.rx)
      attr(io, "ry", p.ry)
      style(io, p.paint)
      io << "/>"
    end

    private def self.write(io : IO, p : DL::Path) : Nil
      io << %(<path d=") << p.segments.join(' ') { |s| segment(s) } << '"'
      fill(io, p.paint)
      style(io, p.paint)
      io << "/>"
    end

    # A text inside a link is wrapped in an `<a>` of its own, its attributes
    # in 1.2026.8's order (`SvgGraphics.openLink`; 11 T22).
    private def self.write(io : IO, p : DL::Text) : Nil
      p.link.try do |(href, title)|
        io << %(<a target="_top" href="#{a(href)}" xlink:href="#{a(href)}" xlink:type="simple" xlink:actuate="onRequest" xlink:show="new" )
        io << %(title="#{a(title)}" xlink:title="#{a(title)}">)
      end
      io << %(<text fill="#{a(p.fill)}" font-family="#{a(p.family)}")
      attr(io, "font-size", p.size)
      p.style.try { |s| io << %( font-style="#{a(s)}") }
      p.weight.try { |w| io << %( font-weight="#{w}") }
      p.width.try { io << %( lengthAdjust="spacing") }
      p.decoration.try { |d| io << %( text-decoration="#{a(d)}") }
      p.width.try { |w| attr(io, "textLength", w) }
      attr(io, "x", p.x)
      attr(io, "y", p.y)
      io << ">" << escape(monospaced(p)) << "</text>"
      io << "</a>" if p.link
    end

    # The PNG's size in whole pixels, its place, and the PNG
    # (`SvgGraphics.svgImage`). The PNG is the shard's own (`PNG::Writer`),
    # so its bytes are not the jar's; its pixels are.
    private def self.write(io : IO, p : DL::Image) : Nil
      rgba = Bytes.new(p.w * p.h * 4)
      p.pixels.each_with_index do |v, i|
        rgba[i * 4] = (v >> 16).to_u8!
        rgba[i * 4 + 1] = (v >> 8).to_u8!
        rgba[i * 4 + 2] = v.to_u8!
        rgba[i * 4 + 3] = (v >> 24).to_u8!
      end
      io << %(<image height="#{p.h}" width="#{p.w}")
      attr(io, "x", p.x)
      io << %( xlink:href="data:image/png;base64,) << Base64.strict_encode(PNG::Writer.encode(p.w, p.h, rgba)) << '"'
      attr(io, "y", p.y)
      io << "/>"
    end

    # A monospace text's spaces written as NBSP, as the oracle's SVG
    # writer writes them (`SvgGraphics.java:729-730` at `149874a`; the
    # warnings banner, 07 T138). The text is measured and drawn with its
    # spaces: Hack's NBSP is as wide as its space. A plain component's
    # `FontName Courier` text is written so too (12 S44, c02).
    private def self.monospaced(p : DL::Text) : String
      p.family.in?("monospace", "Courier") ? p.text.tr(" ", " ") : p.text
    end

    private def self.write(io : IO, p : DL::Prim) : Nil
      raise ArgumentError.new("no SVG for #{p.class}")
    end

    private def self.attr(io : IO, name : String, v : Float64) : Nil
      io << ' ' << name << %(=") << num(v) << '"'
    end

    private def self.fill(io : IO, paint : DL::Paint) : Nil
      paint.fill.try { |f| io << %( fill="#{a(f)}") }
      paint.fill_opacity.try { |o| io << %( fill-opacity="#{"%.5f" % o}") }
    end

    # A polygon's stroke is joined with a miter up to 10 widths long, which
    # 1.2026.8 and 1.2026.10 write on every polygon and 1.2026.3 never did.
    # It is not the SVG default (4): a message's arrowhead has back corners
    # at a miter ratio of 4.97, which limit 4 bevels and limit 10 does not
    # (rasterised with librsvg 2.61.3 on 2026-11-17, plan 1354). The jar
    # writes it after the width; no polygon in the 1.2026.10 recordings is
    # dashed, so its place beside a dash is not measured.
    #
    # `bare_none`: a line's or a polygon's stroke of `none` is written with
    # no width (plan 1354 backlog), as 1.2026.8 and 1.2026.10 write it. In
    # the shard that is a transparent arrow's shaft and head, the only
    # lines and polygons it strokes `none` (measured over every fixture
    # source, 2026-11-20). Rects keep the width: the newer jars drop it
    # there too, but the 1.2026.3 pages the shard draws byte for byte
    # (message-padding-*, colour-background) hold it, and moving them is
    # not this change.
    private def self.style(io : IO, paint : DL::Paint, miter : Bool = false, bare_none : Bool = false) : Nil
      return unless s = paint.stroke
      colour = a(s.colour)
      io << %( style="stroke:#{colour};)
      io << "stroke-width:#{num(s.width)};" unless s.widthless? || (bare_none && colour == DL::NONE) # rule:nonewidthless
      io << "stroke-linejoin:miter;stroke-miterlimit:10;" if miter
      s.dash.try { |d| io << "stroke-dasharray:" << d.join(',') { |v| num(v) } << ';' }
      io << '"'
    end

    private def self.segment(s : DL::Segment) : String
      a = s.args
      pair = ->(i : Int32) { "#{num(a[i])},#{num(a[i + 1])}" }
      case s.op
      when 'M', 'L' then "#{s.op}#{pair.call(0)}"
      when 'C'      then "C#{pair.call(0)} #{pair.call(2)} #{pair.call(4)}"
      when 'Q'      then "Q#{pair.call(0)} #{pair.call(2)}"
      when 'A'      then "A#{pair.call(0)} #{num(a[2])} #{num(a[3])} #{num(a[4])} #{pair.call(5)}"
      when 'Z'      then "Z"
      else               raise ArgumentError.new("no SVG path command #{s.op}")
      end
    end

    # A lifeline's title as the oracle writes it: every character but a
    # letter, a digit, a space, `-`, `_` and `.` written as `.` (measured
    # 2026-10-05: `Ünïcødé` is `.n.c.d.`, `a b-c_d.e(f)g:h/i` is
    # `a b-c_d.e.f.g.h.i`, `<<Ab c-d>>` is `..Ab c-d..`). The oracle reads
    # `\t` in a name as one character (`Tab\there` is `Tab.here`); the
    # parser keeps it as two, which is not modelled here.
    def self.title(text : String) : String
      text.gsub { |ch| ch.ascii_alphanumeric? || ch.in?(' ', '-', '_', '.') ? ch : '.' }
    end

    # An attribute value as written between double quotes: the XML
    # specials as entities. Every attribute this file writes passes
    # through here, whatever produced the value (burl-ff, 2026-10-11:
    # Paint, Stroke, Text, Group and Document strings went out raw, and a
    # fill of `#FF0000"/><rect …` wrote an element). The values the
    # renderer draws hold none of the four, so they are written as before,
    # byte for byte; `DL::Colour` refuses a colour that would.
    def self.a(value) : String
      s = value.to_s
      return s unless s.each_char.any? { |c| c.in?('&', '<', '>', '"') }
      String.build do |io|
        s.each_char do |c|
          case c
          when '&' then io << "&amp;"
          when '<' then io << "&lt;"
          when '>' then io << "&gt;"
          when '"' then io << "&quot;"
          else          io << c
          end
        end
      end
    end

    # Four decimals, trailing zeros and a bare point dropped (`DL.num`).
    def self.num(v : Float64) : String
      DL.num(v)
    end

    # As the oracle escapes text: `&`, `<` and `>` by name, and every
    # character outside ASCII as a decimal reference (`ü` is `&#252;`,
    # measured 2026-10-04). Quotes are written as they are: `«a'b"c»` and
    # `it's` on 1.2026.3 and 1.2026.8 (2026-10-11). Before stereotypes
    # drew, every diagram text that could hold a `"` refused it as creole
    # (notes, dividers, groups, refs, legends, delays, labels).
    def self.escape(text : String) : String
      String.build do |io|
        Text.as_drawn(text).each_char do |c|
          case c
          when '&' then io << "&amp;"
          when '<' then io << "&lt;"
          when '>' then io << "&gt;"
          else
            c.ord < 128 ? io << c : io << "&#" << c.ord << ';'
          end
        end
      end
    end
  end
end
