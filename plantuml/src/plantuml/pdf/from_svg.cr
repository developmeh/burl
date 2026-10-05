module PlantUML::PDF
  # The shard's own SVG as PDF content (§8.4 of ISO 32000-1): each
  # `rect`, `line`, `polygon`, `polyline`, `path`, `ellipse` and `text`
  # becomes the operators that draw the same shape, one PDF unit to one
  # SVG pixel, the y axis turned over. The SVG is the shard's, so the
  # vocabulary is closed (`render/svg.cr`, `render/heads.cr`): anything
  # outside it is refused by name rather than dropped.
  class FromSvg
    KAPPA = 0.5522847498 # a quarter circle as a cubic Bézier

    @width = 0.0
    @height = 0.0
    @ops = IO::Memory.new
    # Per embedded font (/F1 regular, /F2 italic): the glyphs used, and
    # each one's text for ToUnicode.
    @used = {"F1" => Set(Int32){0}, "F2" => Set(Int32){0}}
    @unicode = {"F1" => {} of Int32 => String, "F2" => {} of Int32 => String}

    def initialize(@svg : String)
      m = @svg.match(/viewBox="0 0 (\S+) (\S+)"/) || raise ArgumentError.new("an SVG with no viewBox")
      @width, @height = m[1].to_f, m[2].to_f
      @svg.scan(/<(rect|line|polygon|polyline|path|ellipse|text)\b([^>]*?)\/?>(?:([^<]*)<\/text>)?/) do |e|
        element(e[1], attributes(e[2]), e[3]?)
      end
    end

    private def attributes(raw : String) : Hash(String, String)
      a = {} of String => String
      raw.scan(/([\w:-]+)="([^"]*)"/) { |p| a[p[1]] = p[2] }
      a
    end

    private def style(a : Hash(String, String)) : Hash(String, String)
      s = {} of String => String
      (a["style"]? || "").split(';').each do |kv|
        k, _, v = kv.partition(':')
        s[k.strip] = v.strip unless k.strip.empty?
      end
      s
    end

    private def y(v : Float64) : Float64
      @height - v
    end

    private def f(v : Float64) : String
      PlantUML::Render::Svg.num(v)
    end

    private def rgb(c : String?) : String?
      return nil if c.nil? || c == "none"
      h = c.lchop('#')
      h = h.chars.map { |ch| "#{ch}#{ch}" }.join if h.size == 3
      raise NotDrawn.new("a colour #{c}") unless h.size == 6 && h.hexbytes?
      [h[0, 2], h[2, 2], h[4, 2]].map { |p| f(p.to_i(16) / 255.0) }.join(' ')
    end

    private def element(tag : String, a : Hash(String, String), body : String?) : Nil
      # The lifelines' invisible hit boxes draw nothing.
      return if a["fill-opacity"]?.try(&.to_f) == 0.0
      s = style(a)
      fill = rgb(a["fill"]? || (tag == "text" ? "#000000" : nil))
      stroke = rgb(s["stroke"]? || a["stroke"]?)
      # Neither filled nor stroked draws nothing (SequenceMessagePadding's
      # label rect); PDF's default paint would stroke it black.
      return if fill.nil? && stroke.nil?
      @ops << "q\n"
      fill.try { |c| @ops << c << " rg\n" }
      if stroke
        @ops << stroke << " RG " << f((s["stroke-width"]? || a["stroke-width"]? || "1").to_f) << " w\n"
        s["stroke-dasharray"]?.try { |d| @ops << "[" << d.split(',').map(&.strip).join(' ') << "] 0 d\n" }
      end
      paint = fill && stroke ? "B" : fill ? "f" : "S"
      case tag
      when "rect"     then rect(a, paint)
      when "line"     then @ops << pt(a["x1"], a["y1"]) << " m " << pt(a["x2"], a["y2"]) << " l S\n"
      when "polygon"  then points(a["points"], true, paint)
      when "polyline" then points(a["points"], false, paint)
      when "path"     then path(a["d"], paint)
      when "ellipse"  then ellipse(a, paint)
      when "text"     then text(a, body || "")
      end
      @ops << "Q\n"
    end

    private def pt(x : String, y_ : String) : String
      "#{f(x.to_f)} #{f(y(y_.to_f))}"
    end

    private def rect(a : Hash(String, String), paint : String) : Nil
      x0, y0, w, h = %w(x y width height).map { |k| a[k].to_f }
      r = {a["rx"]?.try(&.to_f) || 0.0, w / 2, h / 2}.min
      if r <= 0
        @ops << f(x0) << " " << f(y(y0 + h)) << " " << f(w) << " " << f(h) << " re " << paint << "\n"
        return
      end
      k = KAPPA * r
      l, rt, t, b = x0, x0 + w, y(y0), y(y0 + h)
      @ops << f(l + r) << " " << f(t) << " m " << f(rt - r) << " " << f(t) << " l "
      curve(rt - r + k, t, rt, t - r + k, rt, t - r)
      @ops << f(rt) << " " << f(b + r) << " l "
      curve(rt, b + r - k, rt - r + k, b, rt - r, b)
      @ops << f(l + r) << " " << f(b) << " l "
      curve(l + r - k, b, l, b + r - k, l, b + r)
      @ops << f(l) << " " << f(t - r) << " l "
      curve(l, t - r + k, l + r - k, t, l + r, t)
      @ops << "h " << paint << "\n"
    end

    private def curve(x1, y1, x2, y2, x3, y3) : Nil
      @ops << f(x1) << " " << f(y1) << " " << f(x2) << " " << f(y2) << " " << f(x3) << " " << f(y3) << " c "
    end

    private def points(raw : String, close : Bool, paint : String) : Nil
      raw.split(/[\s,]+/).reject(&.empty?).map(&.to_f).each_slice(2).with_index do |(px, py), i|
        @ops << f(px) << " " << f(y(py)) << (i == 0 ? " m " : " l ")
      end
      @ops << (close ? "h " : "") << paint << "\n"
    end

    # Absolute M, L, C and Z, the commands the shard writes.
    private def path(d : String, paint : String) : Nil
      tokens = d.scan(/[A-Za-z]|-?\d*\.?\d+(?:e-?\d+)?/).map(&.[0])
      i = 0
      command = ""
      while i < tokens.size
        if tokens[i] =~ /[A-Za-z]/
          command = tokens[i]
          i += 1
        end
        case command
        when "M", "L"
          @ops << f(tokens[i].to_f) << " " << f(y(tokens[i + 1].to_f)) << (command == "M" ? " m " : " l ")
          i += 2
        when "C"
          v = tokens[i, 6].map(&.to_f)
          curve(v[0], y(v[1]), v[2], y(v[3]), v[4], y(v[5]))
          i += 6
        when "Z", "z"
          @ops << "h "
        else
          raise NotDrawn.new("an SVG path command #{command}")
        end
      end
      @ops << paint << "\n"
    end

    private def ellipse(a : Hash(String, String), paint : String) : Nil
      cx, cy, rx, ry = %w(cx cy rx ry).map { |k| a[k].to_f }
      cy = y(cy)
      kx, ky = KAPPA * rx, KAPPA * ry
      @ops << f(cx + rx) << " " << f(cy) << " m "
      curve(cx + rx, cy + ky, cx + kx, cy + ry, cx, cy + ry)
      curve(cx - kx, cy + ry, cx - rx, cy + ky, cx - rx, cy)
      curve(cx - rx, cy - ky, cx - kx, cy - ry, cx, cy - ry)
      curve(cx + kx, cy - ry, cx + rx, cy - ky, cx + rx, cy)
      @ops << "h " << paint << "\n"
    end

    # Glyph by glyph in Noto Sans, at the SVG's x and baseline, spread to
    # its `textLength` as `lengthAdjust="spacing"` spreads it.
    private def text(a : Hash(String, String), body : String) : Nil
      bold = a["font-weight"]?.try { |w| w != "400" && w != "normal" } || false
      italic = a["font-style"]?.try(&.!=("normal")) || false
      raise NotDrawn.new("#{a["font-family"]} text") unless a["font-family"]?.in?(nil, "sans-serif")
      chars = unescape(body)
      return if chars.empty?
      fid = italic ? "F2" : "F1"
      font = italic ? NOTO_SANS_ITALIC : NOTO_SANS
      size = a["font-size"].to_f
      gids = chars.chars.map do |c|
        g = font.gid(c.ord)
        raise NotDrawn.new("a character Noto Sans lacks: U+#{c.ord.to_s(16).upcase.rjust(4, '0')}") if g == 0
        @used[fid] << g
        @unicode[fid][g] ||= c.to_s
        g
      end
      natural = gids.sum { |g| font.advance(g) } * size / font.units_per_em
      spacing = (want = a["textLength"]?.try(&.to_f)) && gids.size > 1 ? (want - natural) / (gids.size - 1) : 0.0
      @ops << "BT /" << fid << " " << f(size) << " Tf " << f(spacing) << " Tc "
      if bold
        # Synthetic bold, as Java measures it (+size/32 per glyph, which
        # the spread to `textLength` already gives): each glyph filled and
        # stroked size/32 wide. Measured 2026-10-05 over the 15 bold
        # fixtures against rsvg-convert, which draws the variable font's
        # bold instance: 0.106% of pixels differ, 0.154% unstroked; resvg
        # draws no bold at all, and the two disagree by 0.147%.
        @ops << "2 Tr " << f(size / 32) << " w " << (rgb(a["fill"]? || "#000000") || "0 0 0") << " RG "
      end
      @ops << pt(a["x"], a["y"]) << " Td <"
      gids.each { |g| @ops << g.to_s(16).rjust(4, '0') }
      @ops << "> Tj ET\n"
    end

    private def unescape(s : String) : String
      s.gsub(/&#(\d+);/) { $1.to_i.chr.to_s }
        .gsub("&lt;", "<").gsub("&gt;", ">").gsub("&quot;", "\"").gsub("&apos;", "'").gsub("&amp;", "&")
    end

    def pdf : Bytes
      doc = Document.new
      catalog = doc.reserve
      pages = doc.reserve
      content = doc.stream("", @ops.to_slice)
      fonts = "/F1 #{font(doc, NOTO_SANS, "F1", "BURLAA+NotoSans")} 0 R"
      fonts += " /F2 #{font(doc, NOTO_SANS_ITALIC, "F2", "BURLAB+NotoSans-Italic")} 0 R" if @used["F2"].size > 1
      page = doc.add("<< /Type /Page /Parent #{pages} 0 R /MediaBox [0 0 #{f(@width)} #{f(@height)}] " \
                     "/Contents #{content} 0 R /Resources << /Font << #{fonts} >> >> >>")
      doc.set(pages, "<< /Type /Pages /Kids [#{page} 0 R] /Count 1 >>")
      doc.set(catalog, "<< /Type /Catalog /Pages #{pages} 0 R >>")
      doc.bytes(catalog)
    end

    # Noto Sans as a CID font (§9.7): glyph ids as two-byte codes
    # (`Identity-H`), widths from `hmtx`, the embedded subset, and a
    # ToUnicode map so the text can be read back out.
    private def font(doc : Document, font : TTF, fid : String, name : String) : Int32
      used = @used[fid]
      upem = font.units_per_em
      scale = ->(v : Int32) { (v * 1000 / upem).round.to_i }
      sub = font.subset(font.closure(used))
      file = doc.stream("/Length1 #{sub.size}", sub)
      x0, y0, x1, y1 = font.bbox
      # Flags: non-symbolic (32), and italic (64) for the italic face, whose
      # `post` italicAngle is -12 (the pruned copy drops `post`).
      italic = font.same?(NOTO_SANS_ITALIC)
      desc = doc.add("<< /Type /FontDescriptor /FontName /#{name} /Flags #{italic ? 96 : 32} " \
                     "/FontBBox [#{scale.call(x0)} #{scale.call(y0)} #{scale.call(x1)} #{scale.call(y1)}] " \
                     "/ItalicAngle #{italic ? -12 : 0} /Ascent #{scale.call(font.ascent)} /Descent #{scale.call(font.descent)} " \
                     "/CapHeight #{scale.call(font.ascent)} /StemV 80 /FontFile2 #{file} 0 R >>")
      widths = used.to_a.sort!.map { |g| "#{g} [#{scale.call(font.advance(g))}]" }.join(' ')
      cid = doc.add("<< /Type /Font /Subtype /CIDFontType2 /BaseFont /#{name} " \
                    "/CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> " \
                    "/FontDescriptor #{desc} 0 R /CIDToGIDMap /Identity /W [#{widths}] >>")
      to_unicode = doc.stream("", to_unicode_cmap(@unicode[fid]).to_slice)
      doc.add("<< /Type /Font /Subtype /Type0 /BaseFont /#{name} /Encoding /Identity-H " \
              "/DescendantFonts [#{cid} 0 R] /ToUnicode #{to_unicode} 0 R >>")
    end

    private def to_unicode_cmap(unicode : Hash(Int32, String)) : String
      String.build do |io|
        io << "/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap\n"
        io << "/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n"
        io << "/CMapName /Adobe-Identity-UCS def\n/CMapType 2 def\n"
        io << "1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n"
        io << unicode.size << " beginbfchar\n"
        unicode.to_a.sort_by!(&.[0]).each do |g, s|
          io << "<" << g.to_s(16).rjust(4, '0') << "> <"
          s.to_utf16.each { |u| io << u.to_s(16).rjust(4, '0') }
          io << ">\n"
        end
        io << "endbfchar\nendcmap\nCMapName currentdict /CMap defineresource pop\nend\nend\n"
      end
    end
  end
end
