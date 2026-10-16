module PlantUML::PDF
  module Shape
    # The parsed layout tables of one face, read once.
    class Tables
      @@cache = {} of UInt64 => Tables

      def self.for(font : TTF) : Tables
        @@cache[font.object_id] ||= new(font)
      end

      getter gdef : Bytes
      getter gsub : Bytes
      getter gpos : Bytes

      def initialize(font : TTF)
        @gdef = font.table?("GDEF") || raise Refused.new("a face with no GDEF")
        @gsub = font.table?("GSUB") || raise Refused.new("a face with no GSUB")
        @gpos = font.table?("GPOS") || raise Refused.new("a face with no GPOS")
      end

      def self.u16(b : Bytes, o : Int32) : Int32
        (b[o].to_i << 8) | b[o + 1].to_i
      end

      def self.i16(b : Bytes, o : Int32) : Int32
        v = u16(b, o)
        v >= 0x8000 ? v - 0x10000 : v
      end

      def self.u32(b : Bytes, o : Int32) : Int32
        (u16(b, o) << 16) | u16(b, o + 2)
      end

      # A Coverage table's index for `gid`, or nil.
      def self.coverage(b : Bytes, o : Int32, gid : Int32) : Int32?
        case u16(b, o)
        when 1
          n = u16(b, o + 2)
          lo, hi = 0, n - 1
          while lo <= hi
            mid = (lo + hi) // 2
            g = u16(b, o + 4 + 2 * mid)
            return mid if g == gid
            g < gid ? (lo = mid + 1) : (hi = mid - 1)
          end
          nil
        when 2
          n = u16(b, o + 2)
          lo, hi = 0, n - 1
          while lo <= hi
            mid = (lo + hi) // 2
            r = o + 4 + 6 * mid
            first, last = u16(b, r), u16(b, r + 2)
            return u16(b, r + 4) + gid - first if first <= gid <= last
            last < gid ? (lo = mid + 1) : (hi = mid - 1)
          end
          nil
        else raise Refused.new("a Coverage format #{u16(b, o)}")
        end
      end

      # A ClassDef table's class for `gid` (0 when unlisted).
      def self.class_def(b : Bytes, o : Int32, gid : Int32) : Int32
        case u16(b, o)
        when 1
          first, n = u16(b, o + 2), u16(b, o + 4)
          first <= gid < first + n ? u16(b, o + 6 + 2 * (gid - first)) : 0
        when 2
          n = u16(b, o + 2)
          lo, hi = 0, n - 1
          while lo <= hi
            mid = (lo + hi) // 2
            r = o + 4 + 6 * mid
            first, last = u16(b, r), u16(b, r + 2)
            return u16(b, r + 4) if first <= gid <= last
            last < gid ? (lo = mid + 1) : (hi = mid - 1)
          end
          0
        else raise Refused.new("a ClassDef format #{u16(b, o)}")
        end
      end

      # HarfBuzz's glyph props from GDEF: base 0x02, ligature 0x04, mark
      # 0x08 with its mark attachment class above, as `LookupFlag` reads them.
      def glyph_props(gid : Int32) : Int32
        cd = Tables.u16(@gdef, 4)
        klass = cd == 0 ? 0 : Tables.class_def(@gdef, cd, gid)
        case klass
        when 1 then 0x02
        when 2 then 0x04
        when 3
          ma = Tables.u16(@gdef, 10)
          0x08 | ((ma == 0 ? 0 : Tables.class_def(@gdef, ma, gid)) << 8)
        else 0
        end
      end

      def mark_set_covers?(set : Int32, gid : Int32) : Bool
        return false if Tables.u32(@gdef, 0) < 0x00010002
        sets = Tables.u16(@gdef, 12)
        return false if sets == 0 || set >= Tables.u16(@gdef, sets + 2)
        !Tables.coverage(@gdef, sets + Tables.u32(@gdef, sets + 4 + 4 * set), gid).nil?
      end

      # The lookups of `features` in the script's default language system
      # (`DFLT` when the font has no such script), in index order: HarfBuzz
      # applies one stage's lookups that way.
      def lookups(table : Bytes, script_tag : String, features : Array(String)) : Array(Int32)
        sl = Tables.u16(table, 4)
        fl = Tables.u16(table, 6)
        script = nil
        dflt = nil
        Tables.u16(table, sl).times do |i|
          r = sl + 2 + 6 * i
          tag = String.new(table[r, 4])
          script = sl + Tables.u16(table, r + 4) if tag == script_tag
          dflt = sl + Tables.u16(table, r + 4) if tag == "DFLT"
        end
        s = script || dflt || return [] of Int32
        ls = Tables.u16(table, s)
        return [] of Int32 if ls == 0
        lang = s + ls
        found = [] of Int32
        indices = (0...Tables.u16(table, lang + 4)).map { |k| Tables.u16(table, lang + 6 + 2 * k) }
        req = Tables.u16(table, lang + 2)
        indices << req unless req == 0xFFFF
        indices.each do |fi|
          r = fl + 2 + 6 * fi
          next unless features.includes?(String.new(table[r, 4]))
          f = fl + Tables.u16(table, r + 4)
          Tables.u16(table, f + 2).times { |k| found << Tables.u16(table, f + 4 + 2 * k) }
        end
        found.uniq.sort!
      end

      # A lookup: its type, its flag (the mark filtering set in the high
      # half, as HarfBuzz keeps `lookup_props`), and its subtables'
      # offsets, extension lookups unwrapped.
      def lookup(table : Bytes, index : Int32, ext_type : Int32) : {Int32, Int32, Array(Int32)}
        ll = Tables.u16(table, 8)
        l = ll + Tables.u16(table, ll + 2 + 2 * index)
        type = Tables.u16(table, l)
        flag = Tables.u16(table, l + 2)
        n = Tables.u16(table, l + 4)
        subs = (0...n).map { |k| l + Tables.u16(table, l + 6 + 2 * k) }
        props = flag
        props |= Tables.u16(table, l + 6 + 2 * n) << 16 if flag & 0x10 != 0
        if type == ext_type
          type = Tables.u16(table, subs[0] + 2)
          subs = subs.map { |o| o + Tables.u32(table, o + 4) }
        end
        {type, props, subs}
      end
    end
  end
end
