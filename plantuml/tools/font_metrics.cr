# Generates `src/plantuml/render/font_tables.cr` and `font_tables_italic.cr`:
# the advance widths of the fonts the oracle measures with, read straight
# out of the font files: Noto Sans, its italic (a participant's stereotype,
# `«X»`, is set in it; measured 2026-10-11 against 8 of the oracle's
# `textLength`s, all within 0.0002, where the upright advances miss by up
# to 17.4), and Hack.
#
#     crystal run tools/font_metrics.cr -- NotoSans.ttf Hack-Regular.ttf > src/plantuml/render/font_tables.cr
#     crystal run tools/font_metrics.cr -- --italic NotoSans-Italic.ttf > src/plantuml/render/font_tables_italic.cr
#
# Plan 318, decision E (Paul, 2026-10-04: "Generated width tables"). The
# oracle sums `hmtx` advances, with no kerning and no ligatures, so a
# table of advances per codepoint is all a measure needs. Only metrics
# are taken -- no outlines. `plantumlChecks.plantuml-oracle` reruns this over
# the pinned fonts and fails if the committed file differs, so the
# tables cannot drift from the fonts the oracle uses.
#
# A variable font's `hmtx` is its default instance, which is what the
# oracle measures with (its bold is synthetic: see `metrics.cr`).

# A TrueType or OpenType (CFF) font, read just far enough for metrics. A
# CFF font keeps its advances in `hmtx` as TrueType does, so nothing here
# reads outlines of either kind.
class TTF
  getter upem : Int32 = 0
  getter ascent : Int32 = 0
  getter descent : Int32 = 0
  getter version : String = ""
  getter family : String = ""
  getter full_name : String = ""
  @tables = {} of String => {Int32, Int32}
  @advances = [] of Int32

  # `base` is where the font's table directory starts: 0 in a single font,
  # the face's offset in a collection. Table offsets are from the file's
  # start either way.
  def initialize(@bytes : Bytes, base : Int32 = 0)
    count = u16(base + 4)
    count.times do |i|
      rec = base + 12 + 16 * i
      @tables[String.new(@bytes[rec, 4])] = {u32(rec + 8).to_i32, u32(rec + 12).to_i32}
    end
    read_head
    read_hhea_hmtx
    read_name
  end

  # The face named `full_name` (name record 4, the name Java reports for a
  # composite's slot) in a font collection (`.ttc`), or the font itself.
  def self.face(bytes : Bytes, full_name : String) : TTF
    if String.new(bytes[0, 4]) == "ttcf"
      count = (bytes[8].to_i32 << 24) | (bytes[9].to_i32 << 16) | (bytes[10].to_i32 << 8) | bytes[11].to_i32
      faces = (0...count).map do |i|
        at = 12 + 4 * i
        TTF.new(bytes, (bytes[at].to_i32 << 24) | (bytes[at + 1].to_i32 << 16) | (bytes[at + 2].to_i32 << 8) | bytes[at + 3].to_i32)
      end
      faces.find(&.full_name.==(full_name)) || raise "no face #{full_name.inspect} in the collection (#{faces.map(&.full_name).join(", ")})"
    else
      font = TTF.new(bytes)
      font.full_name == full_name ? font : raise "the font is #{font.full_name.inspect}, not #{full_name.inspect}"
    end
  end

  private def u16(at : Int32) : Int32
    (@bytes[at].to_i32 << 8) | @bytes[at + 1].to_i32
  end

  private def i16(at : Int32) : Int32
    v = u16(at)
    v >= 0x8000 ? v - 0x10000 : v
  end

  private def u32(at : Int32) : UInt32
    (@bytes[at].to_u32 << 24) | (@bytes[at + 1].to_u32 << 16) | (@bytes[at + 2].to_u32 << 8) | @bytes[at + 3].to_u32
  end

  private def table(tag : String) : Int32
    (@tables[tag]? || raise "no #{tag} table").first
  end

  private def read_head : Nil
    @upem = u16(table("head") + 18)
  end

  private def read_hhea_hmtx : Nil
    hhea = table("hhea")
    @ascent = i16(hhea + 4)
    @descent = -i16(hhea + 6)
    metrics = u16(hhea + 34)
    hmtx = table("hmtx")
    @advances = (0...metrics).map { |g| u16(hmtx + 4 * g) }
  end

  def advance(glyph : Int32) : Int32
    @advances[glyph]? || @advances.last
  end

  # Name records 1 (family), 4 (full name) and 5 (version), from the
  # Windows Unicode platform in US English, which every font here carries.
  # Noto Sans CJK also names itself in Japanese, Korean and Chinese.
  private def read_name : Nil
    name = table("name")
    count = u16(name + 2)
    strings = name + u16(name + 4)
    count.times do |i|
      rec = name + 6 + 12 * i
      next unless u16(rec) == 3 && u16(rec + 2) == 1 && u16(rec + 4) == 0x409
      text = String.new(@bytes[strings + u16(rec + 10), u16(rec + 8)], "UTF-16BE")
      case u16(rec + 6)
      when 1 then @family = text
      when 4 then @full_name = text
      when 5 then @version = text
      end
    end
  end

  # Codepoint to glyph, from the format-12 subtable if there is one,
  # else format 4.
  def cmap : Hash(Int32, Int32)
    cmap = table("cmap")
    subtables = (0...u16(cmap + 2)).map do |i|
      rec = cmap + 4 + 8 * i
      at = cmap + u32(rec + 4).to_i32
      {u16(rec), u16(rec + 2), u16(at), at}
    end
    if t = subtables.find { |p, e, f, _| p == 3 && e == 10 && f == 12 }
      format12(t[3])
    elsif t = subtables.find { |p, e, f, _| p == 3 && e == 1 && f == 4 }
      format4(t[3])
    else
      raise "no Windows Unicode cmap of format 4 or 12"
    end
  end

  private def format12(at : Int32) : Hash(Int32, Int32)
    map = {} of Int32 => Int32
    u32(at + 12).times do |i|
      g = at + 16 + 12 * i.to_i32
      start, stop, glyph = u32(g).to_i32, u32(g + 4).to_i32, u32(g + 8).to_i32
      (start..stop).each { |c| map[c] = glyph + (c - start) }
    end
    map
  end

  private def format4(at : Int32) : Hash(Int32, Int32)
    map = {} of Int32 => Int32
    segs = u16(at + 6) // 2
    ends, starts = at + 14, at + 16 + 2 * segs
    deltas, offsets = starts + 2 * segs, starts + 4 * segs
    segs.times do |s|
      start, stop = u16(starts + 2 * s), u16(ends + 2 * s)
      delta, offset = u16(deltas + 2 * s), u16(offsets + 2 * s)
      (start..stop).each do |c|
        next if c == 0xFFFF
        glyph = if offset == 0
                  (c + delta) & 0xFFFF
                else
                  g = u16(offsets + 2 * s + offset + 2 * (c - start))
                  g == 0 ? 0 : (g + delta) & 0xFFFF
                end
        map[c] = glyph unless glyph == 0
      end
    end
    map
  end
end

# The table as text: one line per run of consecutive codepoints, the
# first codepoint in hex and then each advance in font units, at most 16
# to a line.
def runs(font : TTF) : Array(String)
  cmap = font.cmap
  cps = cmap.keys.sort
  lines = [] of String
  i = 0
  while i < cps.size
    j = i
    while j + 1 < cps.size && cps[j + 1] == cps[j] + 1 && j + 1 - i < 16
      j += 1
    end
    advances = cps[i..j].map { |c| font.advance(cmap[c]) }
    lines << "#{cps[i].to_s(16).rjust(4, '0')} #{advances.join(' ')}"
    i = j + 1
  end
  lines
end

def table(const : String, font : TTF) : String
  String.build do |io|
    io << "  # #{font.family}, #{font.version}: #{font.upem} units per em, ascent #{font.ascent}, descent #{font.descent}, .notdef #{font.advance(0)}.\n"
    io << "  #{const} = FontMetrics.new(#{font.family.inspect}, #{font.upem}, #{font.ascent}, #{font.descent}, #{font.advance(0)}, <<-TABLE)\n"
    runs(font).each { |l| io << "    " << l << '\n' }
    io << "    TABLE\n"
  end
end

HEADER = <<-HEAD
  # GENERATED by tools/font_metrics.cr from the fonts the oracle measures
  # with. Do not edit: plantumlChecks.plantuml-oracle regenerates it from the
  # pinned fonts and fails on any difference.
  #
  # Each table line is a run of consecutive codepoints: the first in hex,
  # then each one's advance in font units.
  module PlantUML::Render
  HEAD

# `--fallback DUMP CJK-Regular.ttc CJK-Bold.ttc NotoEmoji.ttf
# NotoSansSymbols2-Regular.otf` writes `font_tables_fallback.cr`: for each
# glyph Noto Sans lacks that the oracle draws from Noto Sans CJK KR, Noto
# Emoji (plan 318, note 1183) or Noto Sans Symbols 2 (C4's legend swatch,
# U+25AF, measured off the oracle's JVM in both styles by
# lane-puml-c4legend, 2026-11-08), the face and its advance. DUMP is `tools/oracle-composite/Fallback.java`'s
# output, read off the oracle's JVM, because fontconfig's order decides
# the face and the fonts' cmaps alone cannot. A glyph the oracle draws
# from any other face is left out, so the measure keeps refusing it.
#
# Italic falls back exactly as plain does, and bold italic as bold, so the
# table holds `plain` and `bold` only; a dump where that stops being true
# is refused rather than written. A `blank` line lists a face's bold
# glyphs that have no outline, for each face Java emboldens; the measure
# refuses one of them in bold. Runs of codepoints with one face and
# one advance are written `first-last=advance` (or `cp=advance`), sixteen
# to a line, which keeps the table under burl-shape's 500 lines: at
# twelve, Noto Sans Symbols 2's runs took it to 549 (lane-puml-c4legend,
# 2026-11-08).
FALLBACK_FACES = ["Noto Sans CJK KR", "Noto Sans CJK KR Bold", "Noto Emoji Regular", "Noto Sans Symbols 2 Regular"]

def fallback(dump : String, files : Array(String)) : String
  faces = FALLBACK_FACES.zip(files).map { |name, path| TTF.face(File.read(path).to_slice, name) }
  cmaps = faces.map(&.cmap)
  styles = Hash(String, Hash(Int32, Int32)).new { |h, k| h[k] = {} of Int32 => Int32 }
  # Bold glyphs with no outline, per face: the measure refuses one in bold
  # where Java emboldens the face (`blank` in Fallback.java).
  blanks = Hash(Int32, Array(Int32)).new { |h, k| h[k] = [] of Int32 }
  File.each_line(dump) do |line|
    style, cp, face = line.split(' ', 3)
    next unless i = FALLBACK_FACES.index(face)
    next blanks[i] << cp.to_i(16) if style == "blank"
    styles[style][cp.to_i(16)] = i
  end
  {"italic" => "plain", "bold-italic" => "bold"}.each do |s, like|
    abort "#{s} falls back unlike #{like}; the table holds #{like} only" unless styles[s] == styles[like]
  end
  String.build do |io|
    faces.each do |f|
      io << "  # #{f.full_name}, #{f.version}: #{f.upem} units per em.\n"
    end
    io << "  FALLBACK = FallbackTable.new([\n"
    faces.each do |f|
      io << "    FallbackFace.new(#{f.full_name.inspect}, #{f.upem}, real_bold: #{f.full_name.ends_with?(" Bold")}),\n"
    end
    io << "  ], <<-TABLE)\n"
    {"plain", "bold"}.each do |style|
      map = styles[style]
      faces.each_index do |i|
        cps = map.select { |_, f| f == i }.keys.sort
        next if cps.empty?
        advs = cps.map { |c| faces[i].advance(cmaps[i][c]? || abort "#{FALLBACK_FACES[i]} has no glyph for U+#{c.to_s(16)}") }
        tokens = [] of String
        j = 0
        while j < cps.size
          k = j
          while k + 1 < cps.size && cps[k + 1] == cps[k] + 1 && advs[k + 1] == advs[j]
            k += 1
          end
          tokens << (k == j ? "#{cps[j].to_s(16)}=#{advs[j]}" : "#{cps[j].to_s(16)}-#{cps[k].to_s(16)}=#{advs[j]}")
          j = k + 1
        end
        tokens.each_slice(16) { |s| io << "    " << style << ' ' << i << ' ' << s.join(' ') << '\n' }
      end
    end
    faces.each_with_index do |f, i|
      next if f.full_name.ends_with?(" Bold") || blanks[i].empty?
      cps = blanks[i].sort
      runs = cps.chunk_while { |a, b| b == a + 1 }.map { |r| r.size == 1 ? r[0].to_s(16) : "#{r[0].to_s(16)}-#{r[-1].to_s(16)}" }
      runs.each_slice(16) { |s| io << "    blank " << i << ' ' << s.join(' ') << '\n' }
    end
    io << "    TABLE\n"
  end
end

FALLBACK_HEADER = <<-HEAD
  # GENERATED by tools/font_metrics.cr --fallback from the oracle's own JVM
  # (tools/oracle-composite/Fallback.java) and the faces' files. Do not edit:
  # plantumlChecks.plantuml-oracle-composite regenerates it and fails on any
  # difference.
  #
  # Each table line is a style (plain, bold), a face's index in the list
  # below, and runs of codepoints with that face and one advance, in that
  # face's units: `first-last=advance` or `codepoint=advance`, codepoints
  # in hex and advances in decimal. A `blank` line is a face's index and
  # the codepoints whose bold glyph there has no outline, `first-last` or
  # `codepoint`, for a face Java emboldens.
  module PlantUML::Render
  HEAD

if ARGV.size == 6 && ARGV[0] == "--fallback"
  puts FALLBACK_HEADER
  puts fallback(ARGV[1], ARGV[2..])
  puts "end"
  exit
end

# The italic face is a file of its own, `font_tables_italic.cr`, so that
# neither generated file passes burl-shape's 500-line limit.
if ARGV.size == 2 && ARGV[0] == "--italic"
  puts HEADER
  puts table("NOTO_SANS_ITALIC", TTF.new(File.read(ARGV[1]).to_slice))
  puts "end"
  exit
end
abort "usage: font_metrics.cr NotoSans.ttf Hack-Regular.ttf | --italic NotoSans-Italic.ttf" unless ARGV.size == 2
sans = TTF.new(File.read(ARGV[0]).to_slice)
mono = TTF.new(File.read(ARGV[1]).to_slice)
puts HEADER
puts table("NOTO_SANS", sans)
puts
puts table("HACK", mono)
puts "end"
