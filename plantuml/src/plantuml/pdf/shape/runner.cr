module PlantUML::PDF
  module Shape
    # One glyph while a run is shaped.
    class Item
      property cp : Int32
      property gid : Int32 = 0
      property props : Int32 = 0
      property lig_id : Int32 = 0
      property lig_comp : Int32 = 0
      property multiplied : Bool = false
      property text : String
      property advance : Float64 = 0.0
      property attach : Int32? = nil
      property dx : Int32 = 0
      property dy : Int32 = 0

      def initialize(@cp, @text)
      end

      def mark? : Bool
        @props & 0x08 != 0
      end

      def unicode_mark? : Bool
        @cp >= 0 && @cp.unsafe_chr.mark?
      end

      def ccc : Int32
        unicode_mark? ? Unicode.shape_ccc(@cp) : 0
      end

      def dup_item : Item
        i = Item.new(@cp, @text)
        i.gid, i.props, i.lig_id, i.lig_comp, i.multiplied = @gid, @props, @lig_id, @lig_comp, @multiplied
        i
      end
    end

    # One script run through HarfBuzz's pipeline, as `hb_shape_full` runs
    # the default shaper with `-kern` and `-liga`.
    class Runner
      MAX_COMBINING_MARKS = 32

      @buf : Array(Item)

      def initialize(@font : TTF, @t : Tables, text : String, script : Int32, @extra : Float64)
        @tag = case script
               when GREEK    then "grek"
               when CYRILLIC then "cyrl"
               when LATIN    then "latn"
               else               "DFLT"
               end
        @buf = text.chars.map { |c| Item.new(c.ord, c.to_s) }
      end

      def shape : Run
        normalise
        @buf.each do |i|
          i.gid = @font.gid(i.cp)
          i.props = @t.glyph_props(i.gid)
        end
        @t.lookups(@t.gsub, @tag, %w(ccmp locl rlig calt clig rclt rvrn)).each { |l| substitute(l) }
        @buf.each { |i| i.advance = @font.advance(i.gid).to_f }
        @t.lookups(@t.gpos, @tag, %w(mark mkmk curs dist abvm blwm)).each { |l| position(l) }
        # Marks take no advance (HarfBuzz's default shaper zeroes them by
        # GDEF, late); Java's bold adds `extra` to the rest but spaces.
        @buf.each do |i|
          if i.mark?
            i.advance = 0.0
          elsif !i.text.empty? && !i.text.each_char.all?(&.whitespace?)
            i.advance += @extra
          end
        end
        xs = [] of Float64
        pen = 0.0
        @buf.each { |i| xs << pen; pen += i.advance }
        ys = Array.new(@buf.size, 0.0)
        @buf.each_with_index do |i, k|
          if a = i.attach
            xs[k] = xs[a] + i.dx
            ys[k] = ys[a] + i.dy
          end
        end
        Run.new(@buf.map_with_index { |i, k| Glyph.new(i.gid, xs[k], ys[k], i.mark?, i.text) }, pen)
      end

      # -- normalisation (`_hb_ot_shape_normalize`, COMPOSED_DIACRITICS) --

      private def has?(cp : Int32) : Bool
        @font.gid(cp) != 0
      end

      # Appends `cp`'s decomposition to `acc` as far as the font maps its
      # parts; the number of characters written, 0 when it does not.
      private def decompose(acc : Array(Item), cp : Int32, text : String) : Int32
        ab = Unicode.shape_decompose(cp) || return 0
        a, b = ab
        return 0 if b != 0 && !has?(b)
        if (n = decompose(acc, a, text)) > 0
          acc << Item.new(b, "") if b != 0
          return b != 0 ? n + 1 : n
        end
        return 0 unless has?(a)
        acc << Item.new(a, text)
        acc << Item.new(b, "") if b != 0
        b != 0 ? 2 : 1
      end

      private def normalise : Nil
        acc = [] of Item
        all_simple = true
        i = 0
        count = @buf.size
        while i < count
          e = i + 1
          while e < count && !@buf[e].unicode_mark?
            e += 1
          end
          e -= 1 if e < count
          # Simple characters the font maps pass through unchanged.
          while i < e
            acc << @buf[i]
            i += 1
          end
          break if i == count
          all_simple = false
          e = i + 1
          while e < count && @buf[e].unicode_mark?
            e += 1
          end
          while i < e
            item = @buf[i]
            if decompose(acc, item.cp, item.text) == 0
              acc << item
            end
            i += 1
          end
        end
        @buf = acc
        return if all_simple
        # Reorder each run of marks by combining class, stably.
        k = 0
        while k < @buf.size
          if @buf[k].ccc == 0
            k += 1
            next
          end
          e = k + 1
          while e < @buf.size && @buf[e].ccc != 0
            e += 1
          end
          if e - k <= MAX_COMBINING_MARKS
            sorted = @buf[k...e].each_with_index.to_a.sort_by! { |(it, n)| {it.ccc, n} }.map(&.[0])
            sorted.each_with_index { |it, n| @buf[k + n] = it }
          end
          k = e
        end
        # Recompose: a mark with its starter, when nothing between blocks
        # it and the font maps the composite.
        acc = [@buf[0]]
        starter = 0
        (1...@buf.size).each do |n|
          cur = @buf[n]
          if cur.unicode_mark? && (starter == acc.size - 1 || acc.last.ccc < cur.ccc) &&
             (composed = Unicode.shape_compose(acc[starter].cp, cur.cp)) && has?(composed)
            acc[starter].cp = composed
            acc[starter].text += cur.text
            next
          end
          acc << cur
          starter = acc.size - 1 if acc.last.ccc == 0
        end
        @buf = acc
      end

      # -- GSUB --

      # Whether `item` takes part in a lookup with these props
      # (`check_glyph_property`).
      private def eligible?(item : Item, props : Int32) : Bool
        return false if item.props & props & 0x0E != 0
        if item.mark?
          return @t.mark_set_covers?(props >> 16, item.gid) if props & 0x10 != 0
          return (props & 0xFF00) == (item.props & 0xFF00) if props & 0xFF00 != 0
        end
        true
      end

      # The next index after `from` (`step` +1) or before it (-1) that a
      # lookup with `props` does not skip, or nil.
      private def step(from : Int32, by : Int32, props : Int32) : Int32?
        j = from + by
        while 0 <= j < @buf.size
          return j if eligible?(@buf[j], props)
          j += by
        end
        nil
      end

      private def substitute(index : Int32) : Nil
        type, props, subs = @t.lookup(@t.gsub, index, 7)
        i = 0
        while i < @buf.size
          if eligible?(@buf[i], props)
            if adv = apply_gsub(type, props, subs, i)
              i = adv
              next
            end
          end
          i += 1
        end
      end

      # Applies the first subtable that matches at `i`; the index to carry
      # on from, or nil when none did.
      private def apply_gsub(type : Int32, props : Int32, subs : Array(Int32), i : Int32) : Int32?
        b = @t.gsub
        subs.each do |s|
          case type
          when 1
            cov = Tables.coverage(b, s + Tables.u16(b, s + 2), @buf[i].gid) || next
            g = Tables.u16(b, s) == 1 ? (@buf[i].gid + Tables.i16(b, s + 4)) & 0xFFFF : Tables.u16(b, s + 6 + 2 * cov)
            replace(i, g)
            return i + 1
          when 2
            cov = Tables.coverage(b, s + Tables.u16(b, s + 2), @buf[i].gid) || next
            seq = s + Tables.u16(b, s + 6 + 2 * cov)
            n = Tables.u16(b, seq)
            raise Refused.new("a glyph substituted by nothing") if n == 0
            if n == 1
              replace(i, Tables.u16(b, seq + 2))
              return i + 1
            end
            orig = @buf[i]
            parts = (0...n).map do |k|
              it = orig.dup_item
              it.gid = Tables.u16(b, seq + 2 + 2 * k)
              it.props = @t.glyph_props(it.gid)
              it.lig_id, it.lig_comp, it.multiplied = 0, k & 0x0F, true
              it.text = k == 0 ? orig.text : ""
              it
            end
            @buf[i, 1] = parts
            return i + n
          when 4
            cov = Tables.coverage(b, s + Tables.u16(b, s + 2), @buf[i].gid) || next
            set = s + Tables.u16(b, s + 6 + 2 * cov)
            Tables.u16(b, set).times do |k|
              lig = set + Tables.u16(b, set + 2 + 2 * k)
              comps = Tables.u16(b, lig + 2)
              positions = [i]
              ok = true
              (comps - 1).times do |c|
                j = step(positions.last, 1, props)
                if j.nil? || @buf[j].gid != Tables.u16(b, lig + 4 + 2 * c)
                  ok = false
                  break
                end
                positions << j
              end
              next unless ok
              return ligate(positions, Tables.u16(b, lig))
            end
          when 6
            raise Refused.new("a chaining context format #{Tables.u16(b, s)}") unless Tables.u16(b, s) == 3
            if adv = chain3(b, s, props, i)
              return adv
            end
          else
            raise Refused.new("a GSUB lookup of type #{type}")
          end
        end
        nil
      end

      private def replace(i : Int32, gid : Int32) : Nil
        @buf[i].gid = gid
        @buf[i].props = @t.glyph_props(gid)
      end

      # `ligate_input`: the first component becomes the ligature, the
      # others go, and what was skipped between them stays in order.
      private def ligate(positions : Array(Int32), gid : Int32) : Int32
        first = @buf[positions[0]]
        rest_marks = positions[1..].all? { |p| @buf[p].mark? }
        base_lig = first.props & 0x02 != 0 && rest_marks
        mark_lig = first.mark? && rest_marks
        ligature = !base_lig && !mark_lig
        text = positions.map { |p| @buf[p].text }.join
        lig_id = ligature ? (@buf.max_of(&.lig_id) + 1) : 0
        kept = [] of Item
        comp = 1
        (positions[0] + 1..positions.last).each do |p|
          if positions.includes?(p)
            comp += 1
          else
            it = @buf[p]
            if ligature && it.mark?
              it.lig_id = lig_id
              it.lig_comp = comp
            end
            kept << it
          end
        end
        first.gid = gid
        first.props = ligature ? 0x04 : @t.glyph_props(gid)
        first.lig_id = lig_id
        first.lig_comp = 0
        first.text = text
        @buf[positions[0]..positions.last] = [first] + kept
        positions[0] + 1 + kept.size
      end

      # ChainContextSubstFormat3 (the only chaining form these fonts use).
      private def chain3(b : Bytes, s : Int32, props : Int32, i : Int32) : Int32?
        o = s + 2
        back = (0...Tables.u16(b, o)).map { |k| s + Tables.u16(b, o + 2 + 2 * k) }
        o += 2 + 2 * back.size
        input = (0...Tables.u16(b, o)).map { |k| s + Tables.u16(b, o + 2 + 2 * k) }
        o += 2 + 2 * input.size
        ahead = (0...Tables.u16(b, o)).map { |k| s + Tables.u16(b, o + 2 + 2 * k) }
        o += 2 + 2 * ahead.size
        records = (0...Tables.u16(b, o)).map { |k| {Tables.u16(b, o + 2 + 4 * k), Tables.u16(b, o + 4 + 4 * k)} }
        return nil if input.empty? || Tables.coverage(b, input[0], @buf[i].gid).nil?
        positions = [i]
        input[1..].each do |cov|
          j = step(positions.last, 1, props) || return nil
          return nil if Tables.coverage(b, cov, @buf[j].gid).nil?
          positions << j
        end
        j = i
        back.each do |cov|
          j = step(j, -1, props) || return nil
          return nil if Tables.coverage(b, cov, @buf[j].gid).nil?
        end
        j = positions.last
        ahead.each do |cov|
          j = step(j, 1, props) || return nil
          return nil if Tables.coverage(b, cov, @buf[j].gid).nil?
        end
        records.each do |(seq, li)|
          type, nprops, nsubs = @t.lookup(@t.gsub, li, 7)
          raise Refused.new("a nested lookup of type #{type}") unless type == 1
          apply_gsub(type, nprops, nsubs, positions[seq])
        end
        positions.last + 1
      end

      # -- GPOS --

      private def position(index : Int32) : Nil
        type, props, subs = @t.lookup(@t.gpos, index, 9)
        @buf.each_index do |i|
          next unless eligible?(@buf[i], props)
          subs.each do |s|
            break if attach(type, props, s, i)
          end
        end
      end

      private def anchor(b : Bytes, o : Int32) : {Int32, Int32}
        raise Refused.new("an Anchor format #{Tables.u16(b, o)}") unless 1 <= Tables.u16(b, o) <= 3
        {Tables.i16(b, o + 2), Tables.i16(b, o + 4)}
      end

      # Mark-to-base (4), mark-to-ligature (5) and mark-to-mark (6), each
      # format 1: the mark goes where its anchor meets the target's.
      private def attach(type : Int32, props : Int32, s : Int32, i : Int32) : Bool
        b = @t.gpos
        raise Refused.new("a GPOS lookup of type #{type}") unless 4 <= type <= 6
        raise Refused.new("a GPOS subtable format #{Tables.u16(b, s)}") unless Tables.u16(b, s) == 1
        cur = @buf[i]
        mark_index = Tables.coverage(b, s + Tables.u16(b, s + 2), cur.gid) || return false
        classes = Tables.u16(b, s + 6)
        marks = s + Tables.u16(b, s + 8)
        targets = s + Tables.u16(b, s + 10)
        klass = Tables.u16(b, marks + 2 + 4 * mark_index)
        mark_anchor = anchor(b, marks + Tables.u16(b, marks + 4 + 4 * mark_index))
        j = target(type, props, i) || return false
        tgt = @buf[j]
        index = Tables.coverage(b, s + Tables.u16(b, s + 4), tgt.gid) || return false
        # A base or mark2 record's anchors are offsets from its array; a
        # ligature component's, from its LigatureAttach table.
        if type == 5
          rel = targets + Tables.u16(b, targets + 2 + 2 * index)
          n = Tables.u16(b, rel)
          return false if n == 0
          comp = tgt.lig_id != 0 && tgt.lig_id == cur.lig_id && cur.lig_comp > 0 ? {n, cur.lig_comp}.min - 1 : n - 1
          rec = rel + 2 + 2 * classes * comp
        else
          rel = targets
          rec = targets + 2 + 2 * classes * index
        end
        off = Tables.u16(b, rec + 2 * klass)
        return false if off == 0
        bx, by = anchor(b, rel + off)
        cur.attach = j
        cur.dx = bx - mark_anchor[0]
        cur.dy = by - mark_anchor[1]
        true
      end

      # The glyph a mark attaches to, as HarfBuzz's MarkBasePos,
      # MarkLigPos and MarkMarkPos search for it.
      private def target(type : Int32, props : Int32, i : Int32) : Int32?
        if type == 6
          j = step(i, -1, props & ~0x0E) || return nil
          prev = @buf[j]
          return nil unless prev.mark?
          cur = @buf[i]
          if cur.lig_id == prev.lig_id
            return j if cur.lig_id == 0 || cur.lig_comp == prev.lig_comp
          elsif (cur.lig_id > 0 && cur.lig_comp == 0) || (prev.lig_id > 0 && prev.lig_comp == 0)
            return j
          end
          return nil
        end
        j = i
        loop do
          j = step(j, -1, 0x08) || return nil
          it = @buf[j]
          # Only the first of a multiple substitution's glyphs takes marks.
          break if !it.multiplied || it.lig_comp == 0 || j == 0 || @buf[j - 1].mark? ||
                   !@buf[j - 1].multiplied || it.lig_id != @buf[j - 1].lig_id ||
                   it.lig_comp != @buf[j - 1].lig_comp + 1
        end
        j
      end
    end
  end
end
