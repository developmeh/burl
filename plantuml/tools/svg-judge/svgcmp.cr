# svgcmp.cr <burl.svg> <oracle.svg> [--dedupe-oracle]: note 335's s6cmp primitive multiset compare, file to file.
# Prints EQ or DIFF with the first differing primitive on each side (exit 0), or
# ERR <message> (exit 3) when it cannot give a verdict; usage errors exit 2.
#
# Rebuilt 2026-10-15 from burl-ff's session transcript 63cbcff9 (the heredoc and the
# patches that applied); see README.md. The comparison is symmetric: both sides are
# parsed, decoded and sorted alike. The one asymmetric step is --dedupe-oracle,
# which collapses repeated primitives in the SECOND file only. It used to be the
# positional `1`, and it manufactured false verdicts (44 false NEITHERs); the
# recorded usage is without it, after oracle_frames.py on the oracle's svg. It is
# named for its side so that it cannot be switched on by accident, and any other
# third argument is refused.
#
# Hardened 2026-10-15 (burl-3a, after burl-ff found it blind to everything but
# geometry and text): a primitive's key now carries its paint (fill, stroke,
# stroke-dasharray, whether stroke-width is set) and a path's command letters;
# stroke-width itself is compared as a number. <circle> is parsed. An <image>
# or any transform= is refused with ERR rather than silently ignored, and every
# exception (bad entity, unreadable file) is ERR, never an empty stdout.

class Unsupported < Exception
end

TOL = 0.002

# Text content decoded on both sides: numeric entities by code point (so &#133; is NEL, not HTML.unescape's ...) and the five named ones.
# A code point that is not a char (a surrogate, or past U+10FFFF) raises, and so is ERR.
def dec(s : String) : String
  s.gsub(/&#(\d+);/) { |_, m| m[1].to_i.chr.to_s }.gsub(/&#x([0-9a-fA-F]+);/) { |_, m| m[1].to_i(16).chr.to_s }.gsub("&lt;", "<").gsub("&gt;", ">").gsub("&quot;", "\"").gsub("&apos;", "'").gsub("&amp;", "&")
end

# A colour: lower-cased, spaces dropped, #abc expanded to #aabbcc. Absent is "-",
# which is distinct from "none". Named colours stay names (red is not #ff0000).
def colour(v : String?) : String
  return "-" if v.nil?
  c = v.downcase.delete(' ')
  if c =~ /^#([0-9a-f])([0-9a-f])([0-9a-f])$/
    c = "##{$1}#{$1}#{$2}#{$2}#{$3}#{$3}"
  end
  c
end

# A dash array: its numbers, as floats, comma-joined ("5 5" == "5,5" == "5.0,5"). Absent is "-".
def dashes(v : String?) : String
  return "-" if v.nil?
  d = v.strip.downcase
  return d if d == "none" || d.empty?
  d.scan(/-?\d*\.?\d+/).map(&.[0].to_f.to_s).join(",")
end

# A paint property: from style="" if it sets it (CSS wins over the attribute), else the attribute.
def paint(attrs : String, style : Hash(String, String), name : String) : String?
  style[name]? || attrs[/\s#{name}="([^"]*)"/, 1]?
end

def prims(svg : String, uniq : Bool) : Array({String, Array(Float64)})
  r = [] of {String, Array(Float64)}
  svg.scan(/<(rect|line|polygon|polyline|path|ellipse|circle|text)\b([^>]*)>(?:([^<]*)<\/text>)?/) do |m|
    a = m[2]
    nums = [] of Float64; keys = [] of String
    %w(x y width height x1 y1 x2 y2 cx cy r rx ry points d).each do |k|
      if v = a[/\s#{k}="([^"]*)"/, 1]?
        keys << k; v.scan(/-?\d+(?:\.\d+)?/) { |q| nums << q[0].to_f }
      end
    end
    style = {} of String => String
    (a[/\sstyle="([^"]*)"/, 1]? || "").split(';').each do |decl|
      name, _, value = decl.partition(':')
      style[name.strip.downcase] = value.strip unless name.strip.empty?
    end
    cmds = (d = a[/\sd="([^"]*)"/, 1]?) ? d.scan(/[A-Za-z]/).map(&.[0]).join : "-"
    stroke = colour(paint(a, style, "stroke"))
    # A stroke of none draws nothing, so its width and dash cannot be
    # seen: the shard writes `stroke:none;stroke-width:1` where 1.2026.8
    # writes no width (burl-ff, SequenceMessagePadding's sm0, 2026-10-15).
    # A visible stroke still compares both.
    unpainted = stroke == "none"
    sw = unpainted ? nil : paint(a, style, "stroke-width")
    if sw
      w = sw[/-?\d*\.?\d+/]?
      raise "unreadable stroke-width #{sw.inspect}" unless w
      nums << w.to_f
    end
    da = unpainted ? "-" : dashes(paint(a, style, "stroke-dasharray"))
    pk = "f=#{colour(paint(a, style, "fill"))} s=#{stroke} sw=#{sw ? "#" : "-"} da=#{da} cmd=#{cmds}"
    r << {"#{m[1]} #{keys.join(",")} #{pk} #{dec(m[3]?.to_s)}", nums}
  end
  r = r.uniq { |p| {p[0], p[1].map(&.round(2))} } if uniq
  r.sort_by { |p| {p[0], p[1].map(&.round(1))} }
end

# What this comparer cannot see the effect of: refuse it rather than ignore it.
def unsupported(svg : String, side : String)
  raise Unsupported.new("<image> in #{side}") if svg =~ /<image\b/
  if m = svg.match(/<([A-Za-z][\w:-]*)\b[^>]*\stransform\s*=/)
    raise Unsupported.new("transform= on <#{m[1]}> in #{side}")
  end
end

def root(svg : String) : String
  tag = svg[/<svg[^>]*>/]? || ""
  "#{tag[/\swidth="(\d+)px"/, 1]?}x#{tag[/\sheight="(\d+)px"/, 1]?}"
end

unless ARGV.size == 2 || (ARGV.size == 3 && ARGV[2] == "--dedupe-oracle")
  STDERR.puts "usage: svgcmp <burl.svg> <oracle.svg> [--dedupe-oracle]"
  exit 2
end
begin
  b, o = File.read(ARGV[0]), File.read(ARGV[1]); u = ARGV.size == 3
  unsupported(b, ARGV[0]); unsupported(o, ARGV[1])
  pb, po = prims(b, false), prims(o, u)
  ok = root(b) == root(o) && pb.size == po.size && pb.zip(po).all? { |p, q| p[0] == q[0] && p[1].size == q[1].size && p[1].zip(q[1]).all? { |x, y| (x - y).abs <= TOL } }
  if ok
    puts "EQ"
  else
    i = (0...{pb.size, po.size}.min).find { |k| pb[k][0] != po[k][0] || pb[k][1].size != po[k][1].size || pb[k][1].zip(po[k][1]).any? { |x, y| (x - y).abs > TOL } }
    puts "DIFF root #{root(b)}/#{root(o)} n=#{pb.size}/#{po.size} first: burl=#{i ? pb[i] : "-"} oracle=#{i ? po[i] : "-"}"
  end
rescue ex : Unsupported
  puts "ERR unsupported: #{ex.message}"
  exit 3
rescue ex
  puts "ERR #{ex.class}: #{ex.message.to_s.gsub('\n', ' ')}"
  exit 3
end
