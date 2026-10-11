# The shard's own SVG read back into a display list (`Render::DL`): an
# instrument, not a renderer path. The raster checks hold fixture SVGs,
# not their sources, so `svg_to_pdf.cr` paints the list read from each;
# and `spec/display_list_spec.cr` asserts that every fixture reads back
# to a list `Svg.serialise` writes byte for byte, which pins the reader
# and the writer to each other. The vocabulary is the writer's: anything
# else is refused.
require "../src/plantuml/render"

module SvgList
  alias DL = PlantUML::Render::DL

  def self.read(svg : String) : DL::Document
    head = svg.match(/<svg\b([^>]*)>/) || raise ArgumentError.new("no <svg>")
    a = attributes(head[1])
    vb = (a["viewBox"]? || raise ArgumentError.new("an SVG with no viewBox")).split
    w, h = vb[2].to_i, vb[3].to_i
    kind = a["data-diagram-type"]? || "SEQUENCE"
    body = svg[head.end(0)..]
    if kind == "REFUSED"
      body = body.rchop("</svg>")
      background = nil
    else
      body = body.lchop("<defs/><g>").rchop("</g></svg>")
      background = a["style"]?.try { |s| s[/background:([^;]+);/, 1]? }
    end
    items, rest = elements(body)
    raise ArgumentError.new("unread SVG: #{rest[0, 60]}") unless rest.empty?
    DL::Document.new(w, h, items, kind: kind, background: background)
  end

  # Elements up to a closing `</g>` (or the end), and what follows it.
  private def self.elements(s : String) : {Array(DL::Prim), String}
    items = [] of DL::Prim
    until s.empty? || s.starts_with?("</g>")
      if m = s.match(/\A<g\b([^>]*)>/)
        a = attributes(m[1])
        s = s[m.end(0)..]
        title = nil
        if s.starts_with?("<title/>")
          title, s = "", s[8..]
        elsif t = s.match(/\A<title>([^<]*)<\/title>/)
          title, s = t[1], s[t.end(0)..]
        end
        children, s = elements(s)
        raise ArgumentError.new("an unclosed <g>") unless s.starts_with?("</g>")
        s = s[4..]
        items << DL::Group.new(children, title: title, klass: a["class"]?, source_line: a["data-source-line"]?.try(&.to_i))
      elsif m = s.match(/\A<text\b([^>]*)>([^<]*)<\/text>/)
        items << text(attributes(m[1]), m[2])
        s = s[m.end(0)..]
      elsif m = s.match(/\A<(rect|line|polygon|polyline|ellipse|path)\b([^>]*?)\/>/)
        items << shape(m[1], attributes(m[2]))
        s = s[m.end(0)..]
      else
        raise ArgumentError.new("unread SVG: #{s[0, 60]}")
      end
    end
    {items, s}
  end

  private def self.attributes(raw : String) : Hash(String, String)
    a = {} of String => String
    raw.scan(/([\w:-]+)="([^"]*)"/) { |p| a[p[1]] = p[2] }
    a
  end

  private def self.paint(a : Hash(String, String)) : DL::Paint
    stroke = a["style"]?.try do |style|
      s = {} of String => String
      style.split(';').each do |kv|
        k, _, v = kv.partition(':')
        s[k.strip] = v.strip unless k.strip.empty?
      end
      DL::Stroke.new(s["stroke"], s["stroke-width"].to_f, s["stroke-dasharray"]?.try(&.split(',').map(&.to_f)))
    end
    DL::Paint.new(fill: a["fill"]?, stroke: stroke, fill_opacity: a["fill-opacity"]?.try(&.to_f))
  end

  private def self.points(raw : String) : Array(DL::Point)
    raw.split(',').map(&.to_f).each_slice(2).map { |(x, y)| {x, y} }.to_a
  end

  private def self.shape(tag : String, a : Hash(String, String)) : DL::Prim
    f = ->(k : String) { a[k].to_f }
    case tag
    when "rect"
      DL::Rect.new(f.call("x"), f.call("y"), f.call("width"), f.call("height"), paint(a),
        rx: a["rx"]?.try(&.to_f), ry: a["ry"]?.try(&.to_f))
    when "line"     then DL::Line.new(f.call("x1"), f.call("y1"), f.call("x2"), f.call("y2"), paint(a))
    when "polygon"  then DL::Poly.new(points(a["points"]), paint(a))
    when "polyline" then DL::Poly.new(points(a["points"]), paint(a), closed: false)
    when "ellipse"  then DL::Ellipse.new(f.call("cx"), f.call("cy"), f.call("rx"), f.call("ry"), paint(a))
    else                 DL::Path.new(segments(a["d"]), paint(a))
    end
  end

  private def self.segments(d : String) : Array(DL::Segment)
    d.split(' ').reduce([] of DL::Segment) do |segs, word|
      if word =~ /\A[A-Za-z]/
        segs << DL::Segment.new(word[0], word[1..].split(',').reject(&.empty?).map(&.to_f))
      else
        segs.last.args.concat(word.split(',').map(&.to_f))
      end
      segs
    end
  end

  private def self.text(a : Hash(String, String), body : String) : DL::Text
    content = body.gsub(/&#(\d+);/) { $1.to_i.chr.to_s }
      .gsub("&lt;", "<").gsub("&gt;", ">").gsub("&quot;", "\"").gsub("&amp;", "&")
    DL::Text.new(content, a["x"].to_f, a["y"].to_f, a["font-size"].to_f, a["textLength"]?.try(&.to_f),
      family: a["font-family"]? || "sans-serif", weight: a["font-weight"]?.try(&.to_i),
      style: a["font-style"]?, decoration: a["text-decoration"]?, fill: a["fill"]? || "#000000")
  end
end
