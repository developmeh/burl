require "./gherkin/oracle_svg"
require "./gherkin/oracle_geometry"

# Two SVGs drawn alike, element for element, to the precision the coarser
# one prints: for the places ruling I gives to 1.2026.8, whose SVG writer
# orders attributes differently and prints three decimals, so a byte
# comparison cannot hold and a geometry one can (plan 318).
#
# Every drawn element is compared in document order: its name, its text,
# and each number of each geometric attribute both sides carry, within
# `TOLERANCE`. An element or attribute on one side only is a difference.
module SvgGeometry
  DRAWN     = {"rect", "line", "polygon", "path", "ellipse", "text"}
  GEOMETRIC = %w(x y width height x1 x2 y1 y2 cx cy rx ry points d)
  # Three printed decimals round by up to 0.0005, four by 0.00005.
  TOLERANCE = 0.001

  def self.elements(svg : String) : Array(OracleSvg::Node)
    found = [] of OracleSvg::Node
    OracleSvg.parse(svg).each_descendant { |n| found << n if DRAWN.includes?(n.name) }
    found
  end

  private def self.numbers(s : String) : Array(Float64)
    s.scan(/-?\d+(?:\.\d+)?/).map(&.[0].to_f)
  end

  # What `difference` does not compare and a scale or a font size changes
  # (plan 318, lane-puml-geom6): the canvas's `viewBox` and `style`
  # sizes, and each element's font size, `textLength`, stroke width and
  # dash, in document order. nil when they agree to `TOLERANCE`.
  # `drop_body_frames` reads `a` as `difference` does.
  def self.size_difference(a : String, b : String, drop_body_frames : Bool = false) : String?
    ra, rb = OracleSvg.parse(a), OracleSvg.parse(b)
    return "the canvas's viewBox: #{ra["viewBox"]} against #{rb["viewBox"]}" unless ra["viewBox"] == rb["viewBox"]
    sizes = ->(s : String) { s.scan(/(width|height):(\d+)px/).map(&.[0]) }
    return "the canvas's style: #{ra["style"]} against #{rb["style"]}" unless sizes.call(ra["style"]) == sizes.call(rb["style"])
    (drop_body_frames ? without_body_frames(a) : elements(a)).zip(elements(b)).each_with_index do |(p, q), i|
      {"font-size", "textLength", "style"}.each do |k|
        u, v = p[k]?.try { |s| lengths(k, s) }, q[k]?.try { |s| lengths(k, s) }
        next if u.nil? && v.nil?
        # 1.2026.8 writes no `textLength` on a one-character text (`A`,
        # `x`: measured 2026-10-11).
        next if k == "textLength" && (u.nil? || v.nil?)
        unless u && v && u.size == v.size && u.zip(v).all? { |x, y| (x - y).abs <= TOLERANCE }
          return "element #{i} <#{p.name}>: #{k} #{p[k]?} against #{q[k]?}"
        end
      end
    end
    nil
  end

  # The lengths an attribute holds: of a `style`, its stroke width and
  # dash only (a colour is not a length, and 1.2026.8's polygons add a
  # miter limit of 10 that nothing scales).
  private def self.lengths(k : String, s : String) : Array(Float64)
    s = s.scan(/stroke-(?:width|dasharray):[^;]*/).join(' ', &.[0]) if k == "style"
    numbers(s)
  end

  # The drawn elements of a recorded 1.2026.8 SVG less its group body
  # rects. 1.2026.8 draws each group as a `fill="none"` body rect ahead of
  # the lifelines and the same rect again as the frame after its tab, where
  # the shard (and 1.2026.3) draw only the frame (measured 2026-10-15, plan
  # 318, the version switch). The first of two `fill="none"` rects with
  # the same four numbers is that body rect.
  def self.without_body_frames(svg : String) : Array(OracleSvg::Node)
    all = elements(svg)
    key = ->(n : OracleSvg::Node) { %w(x y width height).map { |k| n[k]? } }
    all.each_with_index.reject do |n, i|
      n.name == "rect" && n["fill"]? == "none" && all[(i + 1)..].any? { |m| m.name == "rect" && m["fill"]? == "none" && key.call(m) == key.call(n) }
    end.map(&.[0]).to_a
  end

  # nil when `a` and `b` draw alike, else the first difference, named.
  # `drop_body_frames: true` reads `a` as a recorded 1.2026.8 SVG with
  # groups in it and drops its body rects (`without_body_frames`); `b`, the
  # shard's, is read whole either way, so a frame the shard draws twice is
  # still a difference.
  def self.difference(a : String, b : String, drop_body_frames : Bool = false) : String?
    sa, sb = OracleSvg.parse(a), OracleSvg.parse(b)
    # Whole pixels, unless the page is scaled (`scale 300 width` writes
    # `width="301.3081px"`), and then to the same tolerance as the rest.
    {"width", "height"}.each do |k|
      u, v = numbers(sa[k]), numbers(sb[k])
      unless u.size == 1 && v.size == 1 && (u[0] - v[0]).abs <= TOLERANCE
        return "the canvas's #{k}: #{sa[k]} against #{sb[k]}"
      end
    end
    ea, eb = (drop_body_frames ? without_body_frames(a) : elements(a)), elements(b)
    return "#{ea.size} drawn elements against #{eb.size}" unless ea.size == eb.size
    ea.zip(eb).each_with_index do |(p, q), i|
      return "element #{i}: <#{p.name}> against <#{q.name}>" unless p.name == q.name
      return "element #{i}: text #{p.text.inspect} against #{q.text.inspect}" unless p.text == q.text
      GEOMETRIC.each do |k|
        u, v = p[k]?, q[k]?
        next if u.nil? && v.nil?
        return "element #{i} <#{p.name}>: #{k} on one side only" if u.nil? || v.nil?
        nu, nv = numbers(u), numbers(v)
        unless nu.size == nv.size && nu.zip(nv).all? { |x, y| (x - y).abs <= TOLERANCE }
          return "element #{i} <#{p.name}>: #{k} #{u} against #{v}"
        end
      end
    end
    nil
  end

  # The attributes that paint and do not place (plan 318 slice 8), and the
  # whole `style` (stroke colour, width, dash).
  PAINT = %w(fill fill-opacity style rx ry font-weight font-style text-decoration font-family)

  # nil when `a` and `b` paint alike, else the first difference, named:
  # the canvas's `background:`, every lifeline title, and each drawn
  # element's name, text and paint attributes in document order. Where
  # the oracle's geometry is another version's (ruling I: a destroy cut,
  # an else), positions differ and paint does not, so this compares what
  # `difference` cannot.
  #
  # `drop_body_frames` reads `a` as `difference` does. `by_value` compares
  # what each attribute means rather than how it is spelled (`paint_value`),
  # for a recording from 1.2026.10, which spells the same paint differently
  # from the shard.
  def self.paint_difference(a : String, b : String, drop_body_frames : Bool = false, by_value : Bool = false) : String?
    sa, sb = OracleSvg.parse(a), OracleSvg.parse(b)
    bg = ->(s : OracleSvg::Node) { s["style"]?.try { |v| v[/background:[^;]+/]? } }
    return "the background: #{bg.call(sa).inspect} against #{bg.call(sb).inspect}" unless bg.call(sa) == bg.call(sb)
    titles = ->(s : OracleSvg::Node) { t = [] of String; s.each_descendant { |n| t << n.text if n.name == "title" }; t }
    return "the titles: #{titles.call(sa)} against #{titles.call(sb)}" unless titles.call(sa) == titles.call(sb)
    ea, eb = (drop_body_frames ? without_body_frames(a) : elements(a)), elements(b)
    return "#{ea.size} drawn elements against #{eb.size}" unless ea.size == eb.size
    ea.zip(eb).each_with_index do |(p, q), i|
      return "element #{i}: <#{p.name}> against <#{q.name}>" unless p.name == q.name
      return "element #{i}: text #{p.text.inspect} against #{q.text.inspect}" unless p.text == q.text
      PAINT.each do |k|
        u, v = by_value ? {paint_value(p, k), paint_value(q, k)} : {p[k]?, q[k]?}
        return "element #{i} <#{p.name}>: #{k} #{p[k]?.inspect} against #{q[k]?.inspect}" unless u == v
      end
    end
    nil
  end

  # The miter join 1.2026.8 and 1.2026.10 write into every polygon's style
  # and the shard does not yet. Plan 1354's backlog has the item that makes
  # the shard write it (miterlimit). Until then `paint_value` reads exactly
  # this pair as absent; any other join or limit is still a difference.
  JAR_MITER = {"stroke-linejoin" => "miter", "stroke-miterlimit" => "10"}

  # One paint attribute of `n` by what it means rather than how it is
  # written. Measured on the six colour pages on 1.2026.10 (plan 1354,
  # 2026-11-17), the jar and the shard spell the same paint four ways:
  # - a colour in three hex digits (`#F00` is `#FF0000`, `OracleGeometry.hex`),
  #   alone or as a style's stroke;
  # - an opacity as a number (`0` is `0.00000`);
  # - a text's font-family, which the jar writes once on an enclosing `<g>`
  #   and the shard on each text;
  # - `JAR_MITER`.
  def self.paint_value(n : OracleSvg::Node, k : String) : String?
    case k
    when "fill"         then OracleGeometry.hex(n[k]?)
    when "fill-opacity" then n[k]?.try { |o| o.to_f?.try(&.to_s) || o }
    when "font-family"
      return n[k]? unless n.name == "text"
      m = n
      while m
        m["font-family"]?.try { |f| return f }
        m = m.parent
      end
      nil
    when "style"
      n[k]?.try do |s|
        pairs = s.split(';').reject(&.empty?).map { |pair| k2, _, v = pair.partition(':'); {k2, v} }
        found = pairs.select { |(k2, _)| JAR_MITER.has_key?(k2) }.to_h
        pairs.reject! { |(k2, _)| JAR_MITER.has_key?(k2) } if found == JAR_MITER
        pairs.join(';') { |(k2, v)| k2 == "stroke" ? "#{k2}:#{OracleGeometry.hex(v)}" : "#{k2}:#{v}" }
      end
    else n[k]?
    end
  end
end
