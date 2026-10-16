module PlantUML::PDF
  # A TrueType font, read far enough to place glyphs and to embed a
  # subset of them: `cmap` for codepoints, `hmtx` for advances, `loca`
  # and `glyf` for outlines, and the Noto faces' `GDEF`, `GSUB` and `GPOS`
  # for shaping (`tools/font_outlines.cr` keeps just those).
  class TTF
    BE = IO::ByteFormat::BigEndian

    @tables = {} of String => {Int32, Int32}
    @cmap : Hash(Int32, Int32)? = nil

    def initialize(@bytes : Bytes)
      u16(4).times do |i|
        rec = 12 + 16 * i
        @tables[String.new(@bytes[rec, 4])] = {u32(rec + 8), u32(rec + 12)}
      end
    end

    private def u16(o : Int32) : Int32
      BE.decode(UInt16, @bytes[o, 2]).to_i
    end

    private def i16(o : Int32) : Int32
      BE.decode(Int16, @bytes[o, 2]).to_i
    end

    private def u32(o : Int32) : Int32
      BE.decode(UInt32, @bytes[o, 4]).to_i
    end

    private def at(tag : String) : Int32
      (@tables[tag]? || raise ArgumentError.new("no #{tag} table"))[0]
    end

    private def table(tag : String) : Bytes
      off, len = @tables[tag]
      @bytes[off, len]
    end

    # A table's bytes, or nil when the font has none (the shaper reads
    # `GDEF`, `GSUB` and `GPOS`, `shape.cr`).
    def table?(tag : String) : Bytes?
      table(tag) if @tables.has_key?(tag)
    end

    def units_per_em : Int32
      u16(at("head") + 18)
    end

    def ascent : Int32
      i16(at("hhea") + 4)
    end

    def descent : Int32
      i16(at("hhea") + 6)
    end

    # The font's bounding box, in font units: xMin, yMin, xMax, yMax.
    def bbox : {Int32, Int32, Int32, Int32}
      h = at("head")
      {i16(h + 36), i16(h + 38), i16(h + 40), i16(h + 42)}
    end

    def num_glyphs : Int32
      u16(at("maxp") + 4)
    end

    private def num_hmetrics : Int32
      u16(at("hhea") + 34)
    end

    private def long_loca? : Bool
      i16(at("head") + 50) == 1
    end

    # The advance of a glyph, in font units.
    def advance(gid : Int32) : Int32
      i = gid < num_hmetrics ? gid : num_hmetrics - 1
      u16(at("hmtx") + 4 * i)
    end

    # The glyph for a codepoint; 0 (`.notdef`) for one the font lacks.
    def gid(codepoint : Int32) : Int32
      (@cmap ||= read_cmap)[codepoint]? || 0
    end

    private def glyph_range(gid : Int32) : {Int32, Int32}
      o = at("loca")
      long_loca? ? {u32(o + 4 * gid), u32(o + 4 * gid + 4)} : {u16(o + 2 * gid) * 2, u16(o + 2 * gid + 2) * 2}
    end

    # Formats 4 and 12, the first match winning, as a viewer reads them.
    private def read_cmap : Hash(Int32, Int32)
      base = at("cmap")
      map = {} of Int32 => Int32
      u16(base + 2).times do |i|
        sub = base + u32(base + 8 + 8 * i)
        case u16(sub)
        when  4 then cmap4(sub, map)
        when 12 then cmap12(sub, map)
        end
      end
      map
    end

    private def cmap4(sub : Int32, map : Hash(Int32, Int32)) : Nil
      segs = u16(sub + 6) // 2
      ends = sub + 14
      starts = ends + 2 * segs + 2
      deltas = starts + 2 * segs
      ranges = deltas + 2 * segs
      segs.times do |s|
        first, last = u16(starts + 2 * s), u16(ends + 2 * s)
        delta, range = i16(deltas + 2 * s), u16(ranges + 2 * s)
        (first..last).each do |c|
          next if c == 0xFFFF
          g = if range == 0
                (c + delta) & 0xFFFF
              else
                raw = u16(ranges + 2 * s + range + 2 * (c - first))
                raw == 0 ? 0 : (raw + delta) & 0xFFFF
              end
          map[c] = g unless map.has_key?(c)
        end
      end
    end

    private def cmap12(sub : Int32, map : Hash(Int32, Int32)) : Nil
      u32(sub + 12).times do |g|
        rec = sub + 16 + 12 * g
        first, last, gid = u32(rec), u32(rec + 4), u32(rec + 8)
        (first..last).each { |c| map[c] = gid + (c - first) unless map.has_key?(c) }
      end
    end

    # A glyph's `glyf` record, empty for a glyph with no outline (the
    # PNG rasteriser reads its contours, `png/glyph.cr`).
    def glyph(gid : Int32) : Bytes
      a, b = glyph_range(gid)
      table("glyf")[a, {b - a, 0}.max]
    end

    # How many bytes a glyph's outline takes: 0 for an empty one.
    def outline_size(gid : Int32) : Int32
      a, b = glyph_range(gid)
      b - a
    end

    # The glyphs `gids` draw with, a composite's components included.
    def closure(gids : Set(Int32)) : Set(Int32)
      seen = gids.dup
      todo = gids.to_a
      glyf = at("glyf")
      until todo.empty?
        a, b = glyph_range(todo.pop)
        next if b <= a || i16(glyf + a) >= 0
        o = glyf + a + 10
        loop do
          flags = u16(o)
          component = u16(o + 2)
          todo << component if seen.add?(component)
          o += 4 + (flags & 0x1 != 0 ? 4 : 2)
          o += flags & 0x8 != 0 ? 2 : flags & 0x40 != 0 ? 4 : flags & 0x80 != 0 ? 8 : 0
          break if flags & 0x20 == 0
        end
      end
      seen
    end

    # A TrueType font holding the outlines of `keep` only. Glyph ids are
    # kept, so a PDF can name glyphs by their ids (`CIDToGIDMap
    # /Identity`); `loca`, `hmtx` and the glyph count end at the
    # highest kept id.
    def subset(keep : Set(Int32)) : Bytes
      count = keep.max + 1
      glyf = IO::Memory.new
      loca = IO::Memory.new
      count.times do |g|
        loca.write_bytes(glyf.size.to_u32, BE)
        next unless keep.includes?(g)
        a, b = glyph_range(g)
        glyf.write(table("glyf")[a, b - a]) if b > a
        glyf.write(Bytes.new((4 - glyf.size % 4) % 4))
      end
      loca.write_bytes(glyf.size.to_u32, BE)
      head = table("head").dup
      head[8, 4].fill(0_u8)
      head[50], head[51] = 0_u8, 1_u8
      metrics = {count, num_hmetrics}.min
      hhea = table("hhea").dup
      hhea[34], hhea[35] = (metrics >> 8).to_u8, (metrics & 0xFF).to_u8
      maxp = table("maxp").dup
      maxp[4], maxp[5] = (count >> 8).to_u8, (count & 0xFF).to_u8
      hmtx = table("hmtx")[0, 4 * metrics + 2 * (count - metrics)]
      assemble({"glyf" => glyf.to_slice, "head" => head, "hhea" => hhea,
                "hmtx" => hmtx, "loca" => loca.to_slice, "maxp" => maxp})
    end

    private def assemble(parts : Hash(String, Bytes)) : Bytes
      io = IO::Memory.new
      tags = parts.keys.sort!
      io.write_bytes(0x00010000_u32, BE)
      io.write_bytes(tags.size.to_u16, BE)
      3.times { io.write_bytes(0_u16, BE) }
      offset = 12 + 16 * tags.size
      tags.each do |tag|
        d = parts[tag]
        io.write(tag.to_slice)
        io.write_bytes(checksum(d), BE)
        io.write_bytes(offset.to_u32, BE)
        io.write_bytes(d.size.to_u32, BE)
        offset += (d.size + 3) & ~3
      end
      tags.each { |tag| io.write(parts[tag]); io.write(Bytes.new((4 - parts[tag].size % 4) % 4)) }
      io.to_slice
    end

    private def checksum(d : Bytes) : UInt32
      s = 0_u32
      (0...d.size).step(4) do |i|
        w = 0_u32
        4.times { |k| w = (w << 8) | (i + k < d.size ? d[i + k] : 0_u8).to_u32 }
        s = s &+ w
      end
      s
    end
  end
end
