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
#
# Since 2026-11-07 (lane-puml-c4sprite, plan 318, a C4 sprite; burl-coordinator's
# ruling) an <image> of an embedded PNG is a primitive: its x, y, width and
# height are numbers, and its key carries its preserveAspectRatio and its pixels,
# the PNG's own size and every pixel decoded to 8-bit RGBA, compared exactly. The
# PNG's bytes are not compared: the shard writes stored deflate and the jar zlib
# level 4, so the same picture is different bytes. Any other image (not a data:
# PNG, a bit depth but 8, a palette, interlace, a chunk that changes a pixel's
# displayed colour such as tRNS) is ERR.
#
# Since 2026-11-08 (lane-puml-c4props, plan 318 L0; burl-coordinator's ruling)
# a <text>'s key carries its face and decoration, and a link is compared. Until
# then a shard drawing a link as plain blue text, an underline as none, or bold
# as regular read EQ: the key held only geometry, paint and the characters, and
# earlier lanes checked faces with an out-of-tree reducer. A text's key gains
# its font-weight (bold is 700; absent, normal and 400 are one), its font-style
# (absent and normal are one) and its text-decoration (absent and none are one).
# An <a> is a primitive keyed by its href, xlink:href, title, xlink:title,
# target, xlink:type, xlink:actuate and xlink:show, and every primitive inside
# one carries that key too, so a link around the wrong text differs. A nested,
# unopened or unclosed <a> is ERR, and --dedupe-oracle never collapses an <a>.
# A tag's attributes run to the first `>` outside quotes, as 1.2026.8 writes a
# `>` raw inside an attribute (burl-support-2's break pass of L0).
#
# Since 2026-11-17 (lane-pumlfont, plan 1354's backlog) a <text>'s key carries
# its font-family and its font-size, each its own or else the nearest enclosing
# <g>'s, since 1.2026.10 writes both once on a <g> and the shard on every
# <text>. The family is lowercased with its quotes taken off, and a family set
# nowhere is sans-serif, PlantUML's default. The size is a number, bare or in
# px, compared at TOL; any other unit is ERR. A </g> with no <g> is ERR, and a
# tag inside a comment is not read. An element inside a <text> (a <tspan>, say)
# is ERR, since only a text's own characters are read. A text's textLength is still left out: the
# shard prints it to 4 places and the jar to 3, and writes it on texts the jar
# does not.

require "base64"
require "compress/zlib"

class Unsupported < Exception
end

TOL = 0.002

# An embedded PNG's pixels (ISO/IEC 15948): its own width and height, then its
# rows unfiltered, as RGBA hex, one pixel after another, `WxH:hex`. The size is
# part of the key, so a 2x1 and a 1x2 of the same pixels in one display box
# differ (burl-support-2, 2026-11-08). 8-bit RGB (alpha ff) and RGBA only.
def png_pixels(href : String) : String
  b64 = href[/\Adata:image\/png;base64,(.*)\z/m, 1]? || raise Unsupported.new("an <image> that is not a data: PNG")
  d = Base64.decode(b64)
  raise "an <image> whose data is not a PNG" unless d.size > 8 && d[0, 8] == Bytes[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
  w = h = ct = 0
  idat = IO::Memory.new
  p = 8
  while p + 8 <= d.size
    len = IO::ByteFormat::BigEndian.decode(UInt32, d[p, 4]).to_i
    type = String.new(d[p + 4, 4])
    body = d[p + 8, len]
    case type
    when "IHDR"
      w = IO::ByteFormat::BigEndian.decode(UInt32, body[0, 4]).to_i
      h = IO::ByteFormat::BigEndian.decode(UInt32, body[4, 4]).to_i
      ct = body[9].to_i
      raise Unsupported.new("a PNG of depth #{body[8]}, colour type #{ct}, interlace #{body[12]}") unless body[8] == 8 && {2, 6}.includes?(ct) && body[12] == 0
    when "IDAT" then idat.write(body)
    when "tRNS", "gAMA", "cHRM", "iCCP", "sRGB"
      # Each changes a pixel's displayed colour or alpha past its bytes, and the
      # jar's and the shard's PNGs carry none (burl-support-2, 2026-11-08: an RGB
      # PNG with tRNS read EQ to the opaque one).
      raise Unsupported.new("a PNG with a #{type} chunk")
    end
    p += 12 + len
  end
  n = ct == 6 ? 4 : 3
  raw = Compress::Zlib::Reader.open(IO::Memory.new(idat.to_slice), &.getb_to_end)
  stride = w * n
  raise "a PNG of #{raw.size} bytes for #{w}x#{h}" unless raw.size == (stride + 1) * h
  prev = Bytes.new(stride)
  out = String::Builder.new
  h.times do |y|
    f = raw[y * (stride + 1)]
    row = raw[y * (stride + 1) + 1, stride].dup
    stride.times do |i|
      a = i >= n ? row[i - n].to_i : 0
      u = prev[i].to_i
      c = i >= n ? prev[i - n].to_i : 0
      add = case f
            when 0 then 0
            when 1 then a
            when 2 then u
            when 3 then (a + u) // 2
            when 4
              q = a + u - c
              pa, pb, pc = (q - a).abs, (q - u).abs, (q - c).abs
              pa <= pb && pa <= pc ? a : (pb <= pc ? u : c)
            else raise "a PNG row filter #{f}"
            end
      row[i] = (row[i].to_i + add).to_u8!
    end
    w.times do |x|
      n.times { |k| out << row[x * n + k].to_s(16).rjust(2, '0') }
      out << "ff" if n == 3
    end
    prev = row
  end
  "#{w}x#{h}:#{out.to_s}"
end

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

# A link's key: each of the attributes a reader follows or shows, "-" when absent.
# 1.2026.8 always writes xlink:type simple, actuate onRequest and show new.
def anchor(attrs : String) : String
  %w(href xlink:href title xlink:title target xlink:type xlink:actuate xlink:show).map { |k| "#{k}=#{attrs[/\s#{k}="([^"]*)"/, 1]?.try { |v| dec(v) } || "-"}" }.join(' ')
end

# A text's face and decoration, from style="" or the attribute, each with its
# default spelled one way: weight 700 for bold and "-" for regular, style and
# decoration "-" when absent or normal/none.
def face(attrs : String, style : Hash(String, String)) : String
  w = paint(attrs, style, "font-weight").try(&.strip.downcase)
  w = case w
      when nil, "", "normal", "400" then "-"
      when "bold"                   then "700"
      else                               w
      end
  st = paint(attrs, style, "font-style").try(&.strip.downcase)
  st = "-" if st.nil? || st.empty? || st == "normal"
  d = paint(attrs, style, "text-decoration").try(&.strip.downcase.squeeze(' '))
  d = "-" if d.nil? || d.empty? || d == "none"
  "fw=#{w} fs=#{st} td=#{d.tr(" ", "_")}"
end

def style_of(attrs : String) : Hash(String, String)
  style = {} of String => String
  (attrs[/\sstyle="([^"]*)"/, 1]? || "").split(';').each do |decl|
    name, _, value = decl.partition(':')
    style[name.strip.downcase] = value.strip unless name.strip.empty?
  end
  style
end

# A font-family spelled one way: each name lowercased, with its quotes and
# surrounding spaces taken off. CSS matches family names without case.
def family(f : String) : String
  # Entities first, so `&quot;Hack&quot;` is the quoted name it spells
  # (burl-support's break pass of lane-pumlfont, D2).
  dec(f).split(',').map { |n| n.strip.strip("'\"").strip.downcase }.join(',')
end

# What a <text> and a <g> may carry, as attributes and in style=. Everything
# here is read, except textLength and lengthAdjust, which are left out on
# purpose (see the header). Anything else is refused: a property the comparer
# does not read, such as the `font:` shorthand, letter-spacing, text-anchor, or
# a weight or fill set on a <g> for the texts in it, would otherwise read EQ
# whatever it said (burl-support's break pass of lane-pumlfont, D3;
# lane-pumlcmp's census of the 2,025 recorded fixtures and the shard's writer
# found nothing outside these lists).
TEXT_STYLE  = %w(fill stroke stroke-width stroke-dasharray font-family font-size font-weight font-style text-decoration)
TEXT_ATTRS  = TEXT_STYLE + %w(x y textLength lengthAdjust style)
GROUP_STYLE = %w(font-family font-size)
GROUP_ATTRS = GROUP_STYLE + %w(id class lengthAdjust transform style)

def unread(tag : String, attrs : String, style : Hash(String, String), names : Array(String), props : Array(String)) : Nil
  attrs.scan(/\s([^\s="']+)\s*=\s*(?:"[^"]*"|'[^']*')/) do |m|
    n = m[1]
    next if names.includes?(n) || (tag == "g" && n.starts_with?("data-"))
    raise Unsupported.new("#{n}= on a <#{tag}>, which is not read")
  end
  style.each_key do |k|
    raise Unsupported.new("#{k}: in a <#{tag}>'s style, which is not read") unless props.includes?(k)
  end
end

def prims(svg : String, uniq : Bool) : Array({String, Array(Float64)})
  r = [] of {String, Array(Float64)}
  link = nil.as(String?)
  # The font-family and font-size each open <g> sets, innermost last; nil
  # where a <g> sets none. 1.2026.10 writes the family once on a <g> and
  # leaves it off each <text>, and the shard writes it on every <text>.
  inherited = [] of {String?, String?}
  # A tag's attributes run to the first `>` outside quotes: 1.2026.8 writes a
  # `>` raw inside href, title and font-family (`title="a&lt;b>c"`).
  # A comment is not drawn, so a tag spelled inside one opens nothing: a
  # `<g font-family=...>` there would reach every text after it
  # (burl-support's break pass, D1).
  doc = svg.gsub(/<!--.*?-->/m, "")
  doc.scan(/<(rect|line|polygon|polyline|path|ellipse|circle|text|image|a|g)\b((?:[^>"]|"[^"]*")*)>(?:([^<]*)<\/text>)?|<\/(a|g)\s*>/) do |m|
    if m[0].starts_with?("</")
      if m[4] == "g"
        raise Unsupported.new("a </g> with no <g>") if inherited.empty?
        inherited.pop
        next
      end
      raise Unsupported.new("a </a> with no <a>") unless link
      link = nil
      next
    end
    a = m[2]
    # A <text> is read as its own characters only. An element inside one (a
    # <tspan>, <a>, <textPath>) would go unread, its font and characters with
    # it, so it is refused. Neither the jar nor the shard writes one
    # (lane-pumlcmp's census, 2026-11-17).
    if m[1] == "text" && m[3]?.nil? && !a.ends_with?('/')
      child = doc[m.end..][/\A[^<]*(<(?:[A-Za-z][\w:-]*|!\[CDATA\[|\?))/, 1]?
      raise Unsupported.new("a <text> holding #{child.nil? ? "no </text>" : child.starts_with?("<!") || child == "<?" ? child : "a #{child}>"}")
    end
    if m[1] == "g"
      next if a.ends_with?('/')
      gs = style_of(a)
      unread("g", a, gs, GROUP_ATTRS, GROUP_STYLE)
      inherited << {paint(a, gs, "font-family"), paint(a, gs, "font-size")}
      next
    end
    if m[1] == "a"
      raise Unsupported.new("an <a> inside an <a>") if link
      link = anchor(a)
      r << {"a #{link}", [] of Float64}
      next
    end
    nums = [] of Float64; keys = [] of String
    %w(x y width height x1 y1 x2 y2 cx cy r rx ry points d).each do |k|
      if v = a[/\s#{k}="([^"]*)"/, 1]?
        keys << k; v.scan(/-?\d+(?:\.\d+)?/) { |q| nums << q[0].to_f }
      end
    end
    style = style_of(a)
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
    if m[1] == "image"
      href = a[/\s(?:xlink:)?href="([^"]*)"/, 1]? || raise Unsupported.new("an <image> with no href")
      # How the pixels fill the box: absent and SVG's default, `xMidYMid meet`,
      # draw alike, and `none` stretches them (burl-support-2, 2026-11-08).
      par = a[/\spreserveAspectRatio="([^"]*)"/, 1]?.try(&.strip.squeeze(' '))
      par = "xMidYMid meet" if par.nil? || par == "xMidYMid"
      pk += " par=#{par.tr(" ", "_")} px=#{png_pixels(href)}"
    end
    if m[1] == "text"
      unread("text", a, style, TEXT_ATTRS, TEXT_STYLE)
      pk += " #{face(a, style)}"
      # Its own family and size, else the nearest enclosing <g>'s; a family
      # set nowhere is sans-serif, PlantUML's default. The size is a number,
      # compared at TOL like a coordinate.
      fam = paint(a, style, "font-family") || inherited.reverse_each.compact_map(&.[0]).first?
      size = paint(a, style, "font-size") || inherited.reverse_each.compact_map(&.[1]).first?
      pk += " ff=#{family(fam || "sans-serif")}"
      if size
        # A bare number or px, the unit a bare number means; any other unit
        # is refused, not read as its number (burl-support's break pass: 14pt
        # read as 14 was EQ to 14px).
        n = size[/\A\s*(-?\d*\.?\d+)\s*(?:px)?\s*\z/, 1]? || raise "unreadable font-size #{size.inspect}"
        nums << n.to_f
      end
      pk += " fz=#{size ? "#" : "-"}"
    end
    pk += " in=[#{link}]" if link
    r << {"#{m[1]} #{keys.join(",")} #{pk} #{dec(m[3]?.to_s)}", nums}
  end
  raise Unsupported.new("an <a> never closed") if link
  # An <a> has no numbers to tell two apart, so it is never collapsed.
  if uniq
    seen = Set({String, Array(Float64)}).new
    r = r.select { |p| p[0].starts_with?("a ") || seen.add?({p[0], p[1].map(&.round(2))}) }
  end
  r.sort_by { |p| {p[0], p[1].map(&.round(1))} }
end

# What this comparer cannot see the effect of: refuse it rather than ignore it.
#
# An element is read only if `prims` scans it or it draws nothing (<svg>,
# <defs>, <title>, <desc>, <metadata>), so any other is ERR: a <style> sheet or
# a <use> copy would draw unseen (burl-support's break pass of lane-pumlcmp, E1
# and E2). The list is drawn from the element names 1.2026.10's SVG writer
# (klimt/drawing/svg) and the shard's render/svg.cr spell, less <style> and
# <script>. Shadows (<filter> and its fe* children) and gradients
# (<linearGradient>, <stop>) are let through though not read: both writers
# draw them, so refusing them would refuse real pages. That neither is read is
# on plan 1354's backlog.
ELEMENTS = %w(rect line polygon polyline path ellipse circle text image a g svg defs title desc metadata
  filter feGaussianBlur feColorMatrix feOffset feBlend feComposite feFlood linearGradient stop)

def unsupported(svg : String, side : String)
  if m = svg.match(/<([A-Za-z][\w:-]*)\b(?:[^>"]|"[^"]*")*\stransform\s*=/)
    raise Unsupported.new("transform= on <#{m[1]}> in #{side}")
  end
  svg.gsub(/<!--.*?-->/m, "").scan(/<([A-Za-z][\w:-]*)/) do |e|
    raise Unsupported.new("a <#{e[1]}> in #{side}, which is not read") unless ELEMENTS.includes?(e[1])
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
    # An image's pixels printed as their count and an FNV-1a of their hex, not
    # thousands of digits; the comparison above read every one.
    short = ->(p : {String, Array(Float64)}) do
      p.to_s.gsub(/px=(\d+x\d+):([0-9a-f]+)/) do |_, md|
        hx = md[2]
        "px=#{md[1]}@#{hx.each_byte.reduce(0x811c9dc5_u32) { |acc, c| (acc ^ c) &* 16777619_u32 }.to_s(16)}"
      end
    end
    puts "DIFF root #{root(b)}/#{root(o)} n=#{pb.size}/#{po.size} first: burl=#{i ? short.call(pb[i]) : "-"} oracle=#{i ? short.call(po[i]) : "-"}"
  end
rescue ex : Unsupported
  puts "ERR unsupported: #{ex.message}"
  exit 3
rescue ex
  puts "ERR #{ex.class}: #{ex.message.to_s.gsub('\n', ' ')}"
  exit 3
end
