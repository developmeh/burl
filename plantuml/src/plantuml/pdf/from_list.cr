module PlantUML::PDF
  # A page's display list (`Render::DL::Document`) as PDF content (§8.4
  # of ISO 32000-1): each rect, line, polygon, polyline, path, ellipse
  # and text run becomes the operators that draw the same shape, one PDF
  # unit to one SVG pixel, the y axis turned over. Every coordinate is
  # first rounded to the four decimals the SVG prints (`q`), so the PDF
  # draws exactly what the shard's SVG says, as it did when it read that
  # SVG back (slice DL: byte-identical PDFs before and after).
  class FromList
    alias DL = PlantUML::Render::DL

    KAPPA = 0.5522847498 # a quarter circle as a cubic Bézier

    @width = 0.0
    @height = 0.0
    @ops = IO::Memory.new
    # Per embedded font (/F1 regular, /F2 italic, /F3 monospace): the
    # glyphs used, and each one's text for ToUnicode.
    @used = {"F1" => Set(Int32){0}, "F2" => Set(Int32){0}, "F3" => Set(Int32){0}}
    @unicode = {"F1" => {} of Int32 => String, "F2" => {} of Int32 => String, "F3" => {} of Int32 => String}

    # Noto Sans's underline, from the pinned font's `post` table
    # (noto-fonts 2026.07.01: underlinePosition -100, underlineThickness 50,
    # per 1000; read 2026-10-11, since the pruned copy drops `post`): the
    # line is centred 0.1 em under the baseline, 0.05 em thick, across the
    # run's width, as an SVG renderer draws `text-decoration="underline"`
    # (`sequenceParticipant underline`, 07 T76).
    UNDERLINE_OFFSET    =  0.1
    UNDERLINE_THICKNESS = 0.05

    def initialize(doc : DL::Document)
      @width, @height = doc.width.to_f, doc.height.to_f
      background(doc)
      doc.each_shape { |p| element(p) }
    end

    # The SVG's `background:` paints the whole canvas: white, which a PDF
    # page already is, unless a skinparam set it (`monochrome reverse`
    # makes it black and draws no rect; any other colour draws one too,
    # which paints over this with the same colour).
    private def background(doc : DL::Document) : Nil
      return unless (bg = doc.background) && bg.value != "#FFFFFF"
      return unless fill = rgb(bg)
      @ops << "q\n" << fill << " rg 0 0 " << f(@width) << " " << f(@height) << " re f\nQ\n"
    end

    # A value as the SVG prints it.
    private def q(v : Float64) : Float64
      PlantUML::Render::DL.num(v).to_f
    end

    private def y(v : Float64) : Float64
      @height - q(v)
    end

    private def f(v : Float64) : String
      PlantUML::Render::DL.num(v)
    end

    # A `DL::Colour` is always `#` and six hex digits, or `none` (slice 8).
    private def rgb(colour : DL::Colour?) : String?
      return nil if colour.nil? || colour.none?
      h = colour.value[1..]
      [h[0, 2], h[2, 2], h[4, 2]].map { |p| f(p.to_i(16) / 255.0) }.join(' ')
    end

    private def element(p : DL::Prim) : Nil
      # How 1.2026.8 embeds a sprite in a PDF is unmeasured.
      raise NotDrawn.new(p.refusal) if p.is_a?(DL::Image)
      if p.is_a?(DL::Text)
        @ops << "q\n"
        text(p)
        @ops << "Q\n"
        return
      end
      paint = case p
              when DL::Rect, DL::Line, DL::Poly, DL::Path, DL::Ellipse then p.paint
              else                                                          raise NotDrawn.new("a #{p.class}")
              end
      # The lifelines' invisible hit boxes draw nothing.
      return if paint.fill_opacity == 0.0
      fill = rgb(paint.fill)
      s = paint.stroke
      stroke = rgb(s.try(&.colour))
      # Neither filled nor stroked draws nothing (SequenceMessagePadding's
      # label rect); PDF's default paint would stroke it black.
      return if fill.nil? && stroke.nil?
      @ops << "q\n"
      fill.try { |c| @ops << c << " rg\n" }
      if stroke && s
        @ops << stroke << " RG " << f(q(s.width)) << " w\n"
        s.dash.try { |d| @ops << "[" << d.join(' ') { |v| f(v) } << "] 0 d\n" }
      end
      op = fill && stroke ? "B" : fill ? "f" : "S"
      raise NotDrawn.new(p.refusal) if p.is_a?(DL::Icon) && p.arc?
      case p
      when DL::Rect    then rect(p, op)
      when DL::Line    then @ops << pt(p.x1, p.y1) << " m " << pt(p.x2, p.y2) << " l S\n"
      when DL::Poly    then points(p.points, p.closed?, op)
      when DL::Path    then path(p.segments, op)
      when DL::Ellipse then ellipse(p, op)
      end
      @ops << "Q\n"
    end

    private def pt(x : Float64, y_ : Float64) : String
      "#{f(q(x))} #{f(y(y_))}"
    end

    private def rect(r : DL::Rect, paint : String) : Nil
      x0, y0, w, h = q(r.x), q(r.y), q(r.w), q(r.h)
      rad = {r.rx.try { |v| q(v) } || 0.0, w / 2, h / 2}.min
      if rad <= 0
        @ops << f(x0) << " " << f(@height - (y0 + h)) << " " << f(w) << " " << f(h) << " re " << paint << "\n"
        return
      end
      k = KAPPA * rad
      l, rt, t, b = x0, x0 + w, @height - y0, @height - (y0 + h)
      @ops << f(l + rad) << " " << f(t) << " m " << f(rt - rad) << " " << f(t) << " l "
      curve(rt - rad + k, t, rt, t - rad + k, rt, t - rad)
      @ops << f(rt) << " " << f(b + rad) << " l "
      curve(rt, b + rad - k, rt - rad + k, b, rt - rad, b)
      @ops << f(l + rad) << " " << f(b) << " l "
      curve(l + rad - k, b, l, b + rad - k, l, b + rad)
      @ops << f(l) << " " << f(t - rad) << " l "
      curve(l, t - rad + k, l + rad - k, t, l + rad, t)
      @ops << "h " << paint << "\n"
    end

    private def curve(x1, y1, x2, y2, x3, y3) : Nil
      @ops << f(x1) << " " << f(y1) << " " << f(x2) << " " << f(y2) << " " << f(x3) << " " << f(y3) << " c "
    end

    private def points(pts : Array(DL::Point), close : Bool, paint : String) : Nil
      pts.each_with_index do |(px, py), i|
        @ops << f(q(px)) << " " << f(y(py)) << (i == 0 ? " m " : " l ")
      end
      @ops << (close ? "h " : "") << paint << "\n"
    end

    # Absolute M, L, C and Z, the commands the shard draws.
    private def path(segments : Array(DL::Segment), paint : String) : Nil
      segments.each do |s|
        a = s.args
        case s.op
        when 'M', 'L'
          @ops << f(q(a[0])) << " " << f(y(a[1])) << (s.op == 'M' ? " m " : " l ")
        when 'C'
          curve(q(a[0]), y(a[1]), q(a[2]), y(a[3]), q(a[4]), y(a[5]))
        when 'Z'
          @ops << "h "
        else
          raise NotDrawn.new("a path command #{s.op}")
        end
      end
      @ops << paint << "\n"
    end

    private def ellipse(e : DL::Ellipse, paint : String) : Nil
      cx, cy, rx, ry = q(e.cx), y(e.cy), q(e.rx), q(e.ry)
      kx, ky = KAPPA * rx, KAPPA * ry
      @ops << f(cx + rx) << " " << f(cy) << " m "
      curve(cx + rx, cy + ky, cx + kx, cy + ry, cx, cy + ry)
      curve(cx - kx, cy + ry, cx - rx, cy + ky, cx - rx, cy)
      curve(cx - rx, cy - ky, cx - kx, cy - ry, cx, cy - ry)
      curve(cx + kx, cy - ry, cx + rx, cy - ky, cx + rx, cy)
      @ops << "h " << paint << "\n"
    end

    # Glyph by glyph in Noto Sans, or Hack for `monospace`, at the run's x
    # and baseline, spread to its width as SVG's `lengthAdjust="spacing"`
    # spreads it.
    private def text(t : DL::Text) : Nil
      mono = t.family == "monospace"
      raise NotDrawn.new("#{t.family} text") unless mono || t.family == "sans-serif"
      if (d = t.decoration) && d != "underline"
        raise NotDrawn.new("text-decoration #{d}")
      end
      italic = t.style.try(&.!=("normal")) || false
      # The only monospace text drawn is the banner's, regular and upright.
      raise NotDrawn.new("styled monospace text") if mono && (italic || t.bold? || t.decoration)
      fill = rgb(t.fill) || "0 0 0"
      @ops << fill << " rg\n"
      chars = t.text
      return if chars.empty?
      fid = mono ? "F3" : italic ? "F2" : "F1"
      font = mono ? HACK : italic ? NOTO_SANS_ITALIC : NOTO_SANS
      size = q(t.size)
      # Java shapes a Hack run that passes its gate with Hack's own tables,
      # which nobody has measured (formal-spec 10, Open question 2).
      if mono && (trig = Shape.trigger(chars))
        raise NotDrawn.new("monospace text Java shapes, #{Shape.codepoint(trig)} (Hack's shaping is not measured)")
      end
      return if shaped(t, chars, fid, font, size, fill)
      gids = chars.chars.map do |c|
        g = font.gid(c.ord)
        raise NotDrawn.new("a character #{mono ? "Hack" : "Noto Sans"} lacks: U+#{c.ord.to_s(16).upcase.rjust(4, '0')}") if g == 0
        @used[fid] << g
        @unicode[fid][g] ||= c.to_s
        g
      end
      natural = gids.sum { |g| font.advance(g) } * size / font.units_per_em
      spacing = (want = t.width) && gids.size > 1 ? (q(want) - natural) / (gids.size - 1) : 0.0
      @ops << "BT /" << fid << " " << f(size) << " Tf " << f(spacing) << " Tc "
      if t.bold?
        # Synthetic bold, as Java measures it (+size/32 per glyph, which
        # the spread to the run's width already gives): each glyph filled
        # and stroked size/32 wide. Measured 2026-10-05 over the 15 bold
        # fixtures against rsvg-convert, which draws the variable font's
        # bold instance: 0.106% of pixels differ, 0.154% unstroked; resvg
        # draws no bold at all, and the two disagree by 0.147%.
        @ops << "2 Tr " << f(size / 32) << " w " << fill << " RG "
      end
      @ops << pt(t.x, t.y) << " Td <"
      gids.each { |g| @ops << g.to_s(16).rjust(4, '0') }
      @ops << "> Tj ET\n"
      underline(t, size, (want = t.width) ? q(want) : natural) if t.decoration == "underline"
    end

    # A run Java shapes (formal-spec 10, S3-S7), each glyph placed where
    # `Shape` puts it, with Java's bold. False, having drawn nothing, for
    # a run Java draws glyph by glyph; a run the shaper cannot place as
    # Java does is refused by name.
    private def shaped(t : DL::Text, chars : String, fid : String, font : TTF, size : Float64, fill : String) : Bool
      return false unless Shape.shaped?(chars)
      chars.each_char do |c|
        raise NotDrawn.new("a character Noto Sans lacks: #{Shape.codepoint(c)}") if font.gid(c.ord) == 0
      end
      em = size / font.units_per_em
      want = (w = t.width) ? q(w) : nil
      run, placed = begin
        r = Shape.glyphs(font, chars, t.bold? ? font.units_per_em / 32.0 : 0.0) || return false
        {r, Shape.place(r, em, want)}
      rescue e : Shape::Refused
        raise NotDrawn.new(e.message || "a run Java shapes")
      end
      @ops << "BT /" << fid << " " << f(size) << " Tf "
      @ops << "2 Tr " << f(size / 32) << " w " << fill << " RG " if t.bold?
      placed.each do |(g, dx, dy)|
        @used[fid] << g.gid
        @unicode[fid][g.gid] ||= g.text unless g.text.empty?
        @ops << "1 0 0 1 " << pt(t.x + dx, t.y + dy) << " Tm <" << g.gid.to_s(16).rjust(4, '0') << "> Tj "
      end
      @ops << "ET\n"
      underline(t, size, want || run.advance * em) if t.decoration == "underline"
      true
    end

    private def underline(t : DL::Text, size : Float64, width : Float64) : Nil
      thick = size * UNDERLINE_THICKNESS
      bottom = y(t.y + size * UNDERLINE_OFFSET + thick / 2)
      @ops << f(q(t.x)) << " " << f(bottom) << " " << f(width) << " " << f(thick) << " re f\n"
    end

    def pdf : Bytes
      doc = Document.new
      catalog = doc.reserve
      pages = doc.reserve
      content = doc.stream("", @ops.to_slice)
      fonts = "/F1 #{font(doc, NOTO_SANS, "F1", "BURLAA+NotoSans")} 0 R"
      fonts += " /F2 #{font(doc, NOTO_SANS_ITALIC, "F2", "BURLAB+NotoSans-Italic")} 0 R" if @used["F2"].size > 1
      fonts += " /F3 #{font(doc, HACK, "F3", "BURLAC+Hack")} 0 R" if @used["F3"].size > 1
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
      # `post` italicAngle is -12 (the pruned copy drops `post`), and
      # fixed-pitch (1) for Hack.
      italic = font.same?(NOTO_SANS_ITALIC)
      flags = (italic ? 96 : 32) | (font.same?(HACK) ? 1 : 0)
      desc = doc.add("<< /Type /FontDescriptor /FontName /#{name} /Flags #{flags} " \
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
