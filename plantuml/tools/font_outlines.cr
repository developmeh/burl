# Generates `src/plantuml/pdf/fonts/`: the two fonts the SVG is measured
# with, pruned to what a PDF needs to embed them, and their licences.
#
#     crystal run tools/font_outlines.cr -- NotoSans.ttf NotoSans-Italic.ttf Hack-Regular.ttf NOTO_LICENSE src/plantuml/pdf/fonts
#
# Plan 318, slice 9 (Paul, 2026-10-04, ruling M: "Own layout, Noto
# embedded"; 2026-10-05: "Commit generated data"). A font keeps `head`,
# `hhea`, `hmtx`, `maxp`, `cmap`, `loca` and `glyf`: the default
# instance's outlines and metrics, which is what the width tables
# measure (`font_metrics.cr`). Noto Sans's variation tables (`gvar`,
# 998,112 bytes) and every table a PDF viewer does not read go. Measured
# 2026-10-05 from the pinned files: 291,235 bytes of NotoSans.ttf's
# 1,581,884 kept, and 272,676 of Hack-Regular.ttf's 309,408. Noto Sans
# Italic (Paul, 2026-10-05: "Embed real italic") keeps 308,914 of its
# 1,857,984; the SVG's italic text is drawn in it, as a renderer with
# the face draws it. It shares Noto Sans's licence.
#
# The licences travel with the fonts: Noto's OFL 1.1 verbatim from its
# source's `fonts/LICENSE`, and Hack's from its own `name` table (ID 0,
# the copyright, and 13, the licence text: MIT and the Bitstream Vera
# licence). `plantumlChecks.plantuml-oracle` reruns this over the pinned files
# and fails if anything committed differs.

KEEP = %w(cmap glyf head hhea hmtx loca maxp)

# The Noto faces also keep their layout tables: the PDF and PNG shape a
# run that Java shapes, from the face's own `GDEF`, `GSUB` and `GPOS`
# (plan 318 slice C, formal-spec 10; `src/plantuml/pdf/shape.cr`). Hack is
# not shaped (monospace text is refused in the PDF and PNG).
SHAPED = KEEP + %w(GDEF GPOS GSUB)

def u16(b : Bytes, o : Int32) : Int32
  IO::ByteFormat::BigEndian.decode(UInt16, b[o, 2]).to_i
end

def u32(b : Bytes, o : Int32) : Int32
  IO::ByteFormat::BigEndian.decode(UInt32, b[o, 4]).to_i
end

def tables(b : Bytes) : Hash(String, Bytes)
  t = {} of String => Bytes
  u16(b, 4).times do |i|
    rec = 12 + 16 * i
    t[String.new(b[rec, 4])] = b[u32(b, rec + 8), u32(b, rec + 12)]
  end
  t
end

def checksum(d : Bytes) : UInt32
  s = 0_u32
  (0...d.size).step(4) do |i|
    w = 0_u32
    4.times { |k| w = (w << 8) | (i + k < d.size ? d[i + k] : 0_u8).to_u32 }
    s = s &+ w
  end
  s
end

# The same tables, in tag order, each padded to four bytes, `head`'s
# checksum adjustment zeroed (nothing reads it, and it would change with
# every table that is dropped).
def pruned(b : Bytes, keep : Array(String) = KEEP) : Bytes
  t = tables(b)
  head = t["head"].dup
  head[8, 4].fill(0_u8)
  t["head"] = head
  tags = keep.sort.select { |k| t.has_key?(k) || abort "no #{k} table" }
  io = IO::Memory.new
  io.write_bytes(0x00010000_u32, IO::ByteFormat::BigEndian)
  io.write_bytes(tags.size.to_u16, IO::ByteFormat::BigEndian)
  3.times { io.write_bytes(0_u16, IO::ByteFormat::BigEndian) }
  offset = 12 + 16 * tags.size
  tags.each do |tag|
    d = t[tag]
    io.write(tag.to_slice)
    io.write_bytes(checksum(d), IO::ByteFormat::BigEndian)
    io.write_bytes(offset.to_u32, IO::ByteFormat::BigEndian)
    io.write_bytes(d.size.to_u32, IO::ByteFormat::BigEndian)
    offset += (d.size + 3) & ~3
  end
  tags.each { |tag| io.write(t[tag]); io.write(Bytes.new((4 - t[tag].size % 4) % 4)) }
  io.to_slice
end

# A `name` record's text (Windows, US English), or nil.
def name(b : Bytes, id : Int32) : String?
  n = tables(b)["name"]
  strs = u16(n, 4)
  u16(n, 2).times do |i|
    r = 6 + 12 * i
    next unless u16(n, r) == 3 && u16(n, r + 4) == 0x409 && u16(n, r + 6) == id
    raw = n[strs + u16(n, r + 10), u16(n, r + 8)]
    return String.build { |io| (0...raw.size).step(2) { |k| io << u16(raw, k).chr } }
  end
  nil
end

abort "usage: font_outlines.cr NotoSans.ttf NotoSans-Italic.ttf Hack-Regular.ttf NOTO_LICENSE OUTDIR" unless ARGV.size == 5
sans = File.read(ARGV[0]).to_slice
italic = File.read(ARGV[1]).to_slice
mono = File.read(ARGV[2]).to_slice
out_dir = ARGV[4]
Dir.mkdir_p(out_dir)
File.write(File.join(out_dir, "NotoSans.pruned.ttf"), pruned(sans, SHAPED))
File.write(File.join(out_dir, "NotoSans-Italic.pruned.ttf"), pruned(italic, SHAPED))
File.write(File.join(out_dir, "Hack-Regular.pruned.ttf"), pruned(mono))
File.write(File.join(out_dir, "LICENSE-NotoSans.txt"), File.read(ARGV[3]))
hack = [name(mono, 0), name(mono, 13)].compact.join("\n\n")
File.write(File.join(out_dir, "LICENSE-Hack.txt"), hack.ends_with?('\n') ? hack : hack + "\n")
