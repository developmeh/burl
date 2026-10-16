# The shaper against HarfBuzz itself (plan 318 slice C, formal-spec 10
# T7): the same lines, shaped by `PDF::Shape.harfbuzz` and by the
# `hb-shape` of the HarfBuzz the oracle's JVM links (13.2.1), written in
# one form so `diff` can compare them.
#
#     crystal run tools/shape_diff.cr -- shard regular latn < lines > shard.out
#     crystal run tools/shape_diff.cr -- text < lines > lines.utf8
#     hb-shape --features=-kern,-liga --language=dflt --script=latn \
#       --font-size=1000 --no-glyph-names --text-file=lines.utf8 NotoSans.ttf \
#       | crystal run tools/shape_diff.cr -- hb > hb.out
#
# A line of input is the text, with `\uXXXX` escapes (and `\U00XXXXXX`).
# A line of output is each glyph as `gid@x,y`, in font units from the
# run's start, then `adv=` the run's advance.
require "../src/plantuml/pdf"

def unescape(t : String) : String
  t.gsub(/\\U([0-9A-Fa-f]{8})|\\u([0-9A-Fa-f]{4})/) { |_, m| (m[1]? || m[2]).to_i(16).chr.to_s }
end

case ARGV[0]?
when "shard"
  font = ARGV[1] == "italic" ? PlantUML::PDF::NOTO_SANS_ITALIC : PlantUML::PDF::NOTO_SANS
  script = {"latn" => 25, "grek" => 14, "cyrl" => 8, "zyyy" => 0}[ARGV[2]]
  STDIN.each_line do |line|
    begin
      run = PlantUML::PDF::Shape.harfbuzz(font, unescape(line), script)
      puts run.glyphs.map { |g| "#{g.gid}@#{g.x.to_i},#{g.y.to_i}" }.join(" ") + " adv=#{run.advance.to_i}"
    rescue e : PlantUML::PDF::Shape::Refused
      puts "REFUSED #{e.message}"
    end
  end
when "java"
  # `style size text` lines, as tools/java2d-shape/Dump.java reads them:
  # each glyph where the PDF and PNG place it, in pixels from the run's
  # start (y down, as Java prints it), whether the run was shaped (S) or
  # drawn glyph by glyph (U), and the end advance. Units become pixels by
  # the measure's FreeType 16.16 scale, as Java's do.
  STDIN.each_line do |line|
    next if line.blank? || line.starts_with?('#')
    style, size, raw = line.split(' ', 3)
    text = unescape(raw).gsub('_', ' ')
    font = style == "italic" ? PlantUML::PDF::NOTO_SANS_ITALIC : PlantUML::PDF::NOTO_SANS
    s = (size.to_f * 64 * 65536 / font.units_per_em).round / (64.0 * 65536)
    extra = style == "bold" ? font.units_per_em / 32.0 : 0.0
    begin
      cells, flag, adv = if run = PlantUML::PDF::Shape.glyphs(font, text, extra)
                           {run.glyphs.map { |g| {g.gid, g.x * s, -g.y * s} }, "S", run.advance * s}
                         else
                           pen = 0.0
                           cs = text.chars.map do |c|
                             g = font.gid(c.ord)
                             cell = {g, pen, 0.0}
                             pen += font.advance(g) * s
                             pen += extra * s unless c.mark? || c.whitespace?
                             cell
                           end
                           {cs, "U", pen}
                         end
      puts "#{line.chomp} | #{flag} " + cells.map { |(g, x, y)| "#{g}@#{"%.4f" % x},#{"%.4f" % (y == 0 ? 0.0 : y)}" }.join(" ") + " end=#{"%.4f" % adv}"
    rescue e : PlantUML::PDF::Shape::Refused
      puts "#{line.chomp} | REFUSED #{e.message}"
    end
  end
when "text"
  STDIN.each_line { |line| puts unescape(line) }
when "hb"
  STDIN.each_line do |line|
    pen = 0
    cells = line.strip.lchop('[').rchop(']').split('|').map do |cell|
      m = cell.match(/^(\d+)=\d+(?:@(-?\d+),(-?\d+))?\+(-?\d+)$/) || abort "unread: #{cell}"
      x = pen + (m[2]?.try(&.to_i) || 0)
      y = m[3]?.try(&.to_i) || 0
      pen += m[4].to_i
      "#{m[1]}@#{x},#{y}"
    end
    puts cells.join(" ") + " adv=#{pen}"
  end
else
  abort "usage: shape_diff.cr shard regular|italic latn|grek|cyrl|zyyy, or hb"
end
