require "./gherkin/oracle_svg"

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

  # nil when `a` and `b` draw alike, else the first difference, named.
  def self.difference(a : String, b : String) : String?
    sa, sb = OracleSvg.parse(a), OracleSvg.parse(b)
    {"width", "height"}.each do |k|
      return "the canvas's #{k}: #{sa[k]} against #{sb[k]}" unless sa[k] == sb[k]
    end
    ea, eb = elements(a), elements(b)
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
  def self.paint_difference(a : String, b : String) : String?
    sa, sb = OracleSvg.parse(a), OracleSvg.parse(b)
    bg = ->(s : OracleSvg::Node) { s["style"]?.try { |v| v[/background:[^;]+/]? } }
    return "the background: #{bg.call(sa).inspect} against #{bg.call(sb).inspect}" unless bg.call(sa) == bg.call(sb)
    titles = ->(s : OracleSvg::Node) { t = [] of String; s.each_descendant { |n| t << n.text if n.name == "title" }; t }
    return "the titles: #{titles.call(sa)} against #{titles.call(sb)}" unless titles.call(sa) == titles.call(sb)
    ea, eb = elements(a), elements(b)
    return "#{ea.size} drawn elements against #{eb.size}" unless ea.size == eb.size
    ea.zip(eb).each_with_index do |(p, q), i|
      return "element #{i}: <#{p.name}> against <#{q.name}>" unless p.name == q.name
      return "element #{i}: text #{p.text.inspect} against #{q.text.inspect}" unless p.text == q.text
      PAINT.each do |k|
        return "element #{i} <#{p.name}>: #{k} #{p[k]?.inspect} against #{q[k]?.inspect}" unless p[k]? == q[k]?
      end
    end
    nil
  end
end
