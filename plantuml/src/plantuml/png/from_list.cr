module PlantUML::PNG
  # A page's display list (`Render::DL::Document`) as pixels: each shape
  # filled, then stroked, in list order, over the page's background;
  # each text run's glyph outlines filled. The same primitives the SVG is
  # written from (slice DL), so nothing reads SVG on the way.
  #
  # The image is the canvas minus one pixel each way, as the oracle
  # writes it (measured 2026-10-05 and 2026-10-11 on 1.2026.3: p02's
  # 117x138 SVG is a 116x137 PNG, the dropped row and column white), at
  # `scale` pixels to the canvas unit. The CLI draws at 1; the raster
  # check draws at 8 to compare with an SVG rasteriser at the same zoom.
  class FromList
    alias DL = PlantUML::Render::DL

    KAPPA = 0.5522847498 # a quarter circle as a cubic Bézier

    getter canvas : Canvas

    def initialize(doc : DL::Document, @scale : Float64 = 1.0)
      w = ((doc.width - 1) * @scale).round.to_i
      h = ((doc.height - 1) * @scale).round.to_i
      # A page with no background (`backgroundColor transparent` or
      # `none`: the SVG writes no `background:`) is transparent, as
      # 1.2026.3's and 1.2026.8's PNGs are RGBA there (burl-ff's PNG pass,
      # measured again 2026-10-11).
      @canvas = Canvas.new({w, 1}.max, {h, 1}.max, transparent: doc.background.nil? || doc.background.try(&.none?) || false)
      # The page's background fills the whole image, as the SVG's
      # `background:` and the PDF's page do. Since slice 8 it is not always
      # white: 1.2026.3's PNG is black throughout under `skinparam
      # monochrome reverse` (which draws no rect) and #FFEEDD under
      # `backgroundColor #FFEEDD` (measured 2026-10-11, every corner).
      colour(doc.background).try { |c| @canvas.fill(c) }
      doc.each_shape { |p| element(p) }
    end

    # A colour as the display list carries one (`DL::Colour`, slice 8):
    # always `#` and six uppercase hex digits, or `none`, which draws
    # nothing.
    private def colour(c : DL::Colour?) : {Float64, Float64, Float64}?
      return nil if c.nil? || c.none?
      h = c.value[1..]
      {h[0, 2].to_i(16) / 255.0, h[2, 2].to_i(16) / 255.0, h[4, 2].to_i(16) / 255.0}
    end

    private def pt(x : Float64, y : Float64) : Point
      {x * @scale, y * @scale}
    end

    private def element(p : DL::Prim) : Nil
      # How 1.2026.8 composites a sprite into a PNG is unmeasured.
      raise NotDrawn.new(p.refusal) if p.is_a?(DL::Image)
      if p.is_a?(DL::Text)
        glyphs, width = text(p)
        colour(p.fill).try do |c|
          @canvas.paint(Mask.of(glyphs), c)
          @canvas.paint(Mask.of([underline(p, width)]), c) if p.decoration == "underline" && width > 0
          # Synthetic bold, as the PDF draws it and Java measures it: each
          # glyph also stroked size/32 wide. A mask of its own, because a
          # glyph's fill may wind the other way and cancel the stroke.
          if p.bold?
            w = p.size / 32 * @scale
            @canvas.paint(Mask.of(glyphs.flat_map { |g| Stroke.outline(g, true, w) }), c)
          end
        end
        return
      end
      paint = case p
              when DL::Rect, DL::Line, DL::Poly, DL::Path, DL::Ellipse then p.paint
              else                                                          raise NotDrawn.new("a #{p.class}")
              end
      # The lifelines' invisible hit boxes draw nothing.
      return if paint.fill_opacity == 0.0
      fill = colour(paint.fill)
      s = paint.stroke
      stroke = colour(s.try(&.colour))
      width = (s.try(&.width) || 1.0) * @scale
      dash = s.try(&.dash).try(&.map(&.*(@scale)))
      if p.is_a?(DL::Line)
        return unless stroke
        a, b = pt(p.x1, p.y1), pt(p.x2, p.y2)
        segs = dash ? Stroke.dashes(a, b, dash) : [{a, b}]
        @canvas.paint(Mask.of(segs.flat_map { |(q, r)| Stroke.outline([q, r], false, width) }), stroke)
        return
      end
      raise NotDrawn.new("a dashed #{p.class.name.split("::").last.downcase}") if dash && stroke
      raise NotDrawn.new(p.refusal) if p.is_a?(DL::Icon) && p.arc?
      subpaths = case p
                 when DL::Rect    then [{rect(p), true}]
                 when DL::Poly    then [{p.points.map { |(x, y)| pt(x, y) }, p.closed?}]
                 when DL::Ellipse then [{ellipse(p), true}]
                 when DL::Path    then path(p.segments)
                 else                  [] of {Array(Point), Bool}
                 end
      fill.try { |c| @canvas.paint(Mask.of(subpaths.map(&.[0]).select(&.size.>=(3))), c) }
      stroke.try do |c|
        @canvas.paint(Mask.of(subpaths.flat_map { |(q, closed)| Stroke.outline(q, closed, width) }), c)
      end
    end

    private def rect(r : DL::Rect) : Array(Point)
      x0, y0, w, h = r.x, r.y, r.w, r.h
      rad = {r.rx || 0.0, w / 2, h / 2}.min
      return [pt(x0, y0), pt(x0 + w, y0), pt(x0 + w, y0 + h), pt(x0, y0 + h)] if rad <= 0
      k = KAPPA * rad
      l, rt, t, b = x0, x0 + w, y0, y0 + h
      acc = [pt(l + rad, t), pt(rt - rad, t)]
      cubic(acc, {rt - rad, t}, {rt - rad + k, t}, {rt, t + rad - k}, {rt, t + rad})
      acc << pt(rt, b - rad)
      cubic(acc, {rt, b - rad}, {rt, b - rad + k}, {rt - rad + k, b}, {rt - rad, b})
      acc << pt(l + rad, b)
      cubic(acc, {l + rad, b}, {l + rad - k, b}, {l, b - rad + k}, {l, b - rad})
      acc << pt(l, t + rad)
      cubic(acc, {l, t + rad}, {l, t + rad - k}, {l + rad - k, t}, {l + rad, t})
      acc
    end

    # A cubic in canvas units, appended as points after its start.
    private def cubic(acc : Array(Point), p0 : Point, p1 : Point, p2 : Point, p3 : Point) : Nil
      span = (Math.hypot(p1[0] - p0[0], p1[1] - p0[1]) + Math.hypot(p2[0] - p1[0], p2[1] - p1[1]) +
              Math.hypot(p3[0] - p2[0], p3[1] - p2[1])) * @scale
      steps = (span / 2).ceil.to_i.clamp(4, 256)
      (1..steps).each do |i|
        t = i / steps
        u = 1 - t
        x = u ** 3 * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t ** 3 * p3[0]
        y = u ** 3 * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t ** 3 * p3[1]
        acc << pt(x, y)
      end
    end

    # Absolute M, L, C and Z, the commands the shard draws; each subpath
    # with whether it is closed.
    private def path(segments : Array(DL::Segment)) : Array({Array(Point), Bool})
      subs = [] of {Array(Point), Bool}
      cur = [] of Point
      at = {0.0, 0.0}
      start = at
      segments.each do |s|
        a = s.args
        case s.op
        when 'M'
          subs << {cur, false} if cur.size > 1
          at = start = {a[0], a[1]}
          cur = [pt(*at)]
        when 'L'
          at = {a[0], a[1]}
          cur << pt(*at)
        when 'C'
          cubic(cur, at, {a[0], a[1]}, {a[2], a[3]}, {a[4], a[5]})
          at = {a[4], a[5]}
        when 'Z'
          subs << {cur, true} if cur.size > 1
          cur = [pt(*start)]
          at = start
        else
          raise NotDrawn.new("a path command #{s.op}")
        end
      end
      subs << {cur, false} if cur.size > 1
      subs
    end

    private def ellipse(e : DL::Ellipse) : Array(Point)
      cx, cy, rx, ry = e.cx, e.cy, e.rx, e.ry
      kx, ky = KAPPA * rx, KAPPA * ry
      acc = [pt(cx + rx, cy)]
      cubic(acc, {cx + rx, cy}, {cx + rx, cy + ky}, {cx + kx, cy + ry}, {cx, cy + ry})
      cubic(acc, {cx, cy + ry}, {cx - kx, cy + ry}, {cx - rx, cy + ky}, {cx - rx, cy})
      cubic(acc, {cx - rx, cy}, {cx - rx, cy - ky}, {cx - kx, cy - ry}, {cx, cy - ry})
      cubic(acc, {cx, cy - ry}, {cx + kx, cy - ry}, {cx + rx, cy - ky}, {cx + rx, cy})
      acc
    end

    # Glyph by glyph in Noto Sans, at the run's x and baseline, spread to
    # its width as SVG's `lengthAdjust="spacing"` spreads it: the same
    # placement as `PDF::FromList#text`.
    # Returns the glyphs' contours and the run's drawn width.
    private def text(t : DL::Text) : {Array(Array(Point)), Float64}
      mono = t.family == "monospace"
      raise NotDrawn.new("#{t.family} text") unless mono || t.family == "sans-serif"
      if (d = t.decoration) && d != "underline"
        raise NotDrawn.new("text-decoration #{d}")
      end
      italic = t.style.try(&.!=("normal")) || false
      # The only monospace text drawn is the banner's, regular and upright.
      raise NotDrawn.new("styled monospace text") if mono && (italic || t.bold? || t.decoration)
      return {[] of Array(Point), 0.0} if t.text.empty?
      # Italic in the pinned Noto Sans Italic, as the PDF embeds it (Paul,
      # 2026-10-05: "Embed real italic"); monospace in its Hack.
      font = mono ? PDF::HACK : italic ? PDF::NOTO_SANS_ITALIC : PDF::NOTO_SANS
      # Java shapes a Hack run that passes its gate with Hack's own tables,
      # which nobody has measured (formal-spec 10, Open question 2).
      if mono && (trig = PDF::Shape.trigger(t.text))
        raise NotDrawn.new("monospace text Java shapes, #{PDF::Shape.codepoint(trig)} (Hack's shaping is not measured)")
      end
      if shaped = shaped(t, font)
        return shaped
      end
      gids = t.text.chars.map do |c|
        g = font.gid(c.ord)
        raise NotDrawn.new("a character #{mono ? "Hack" : "Noto Sans"} lacks: U+#{c.ord.to_s(16).upcase.rjust(4, '0')}") if g == 0
        g
      end
      em = t.size / font.units_per_em
      natural = gids.sum { |g| font.advance(g) } * em
      spacing = (want = t.width) && gids.size > 1 ? (want - natural) / (gids.size - 1) : 0.0
      x = t.x
      acc = [] of Array(Point)
      gids.each do |g|
        m = {em * @scale, 0.0, 0.0, -em * @scale, x * @scale, t.y * @scale}
        acc.concat(Glyph.contours(font, g, m))
        x += font.advance(g) * em + spacing
      end
      {acc, t.width || natural}
    end

    # A run Java shapes, each glyph where `PDF::Shape` puts it: the same
    # placement as `PDF::FromList#shaped`. Nil for a run Java draws glyph
    # by glyph.
    private def shaped(t : DL::Text, font : PDF::TTF) : {Array(Array(Point)), Float64}?
      return nil unless PDF::Shape.shaped?(t.text)
      t.text.each_char do |c|
        raise NotDrawn.new("a character Noto Sans lacks: #{PDF::Shape.codepoint(c)}") if font.gid(c.ord) == 0
      end
      em = t.size / font.units_per_em
      run, placed = begin
        r = PDF::Shape.glyphs(font, t.text, t.bold? ? font.units_per_em / 32.0 : 0.0) || return nil
        {r, PDF::Shape.place(r, em, t.width)}
      rescue e : PDF::Shape::Refused
        raise NotDrawn.new(e.message || "a run Java shapes")
      end
      acc = [] of Array(Point)
      placed.each do |(g, dx, dy)|
        m = {em * @scale, 0.0, 0.0, -em * @scale, (t.x + dx) * @scale, (t.y + dy) * @scale}
        acc.concat(Glyph.contours(font, g.gid, m))
      end
      {acc, t.width || run.advance * em}
    end

    # Noto Sans's underline as the PDF draws it (`PDF::FromList`'s
    # UNDERLINE_OFFSET and UNDERLINE_THICKNESS, from the pinned font's
    # `post` table): 0.05 em thick, centred 0.1 em under the baseline,
    # across the run's width (`sequenceParticipant underline`, 07 T76).
    private def underline(t : DL::Text, width : Float64) : Array(Point)
      thick = t.size * PDF::FromList::UNDERLINE_THICKNESS
      top = t.y + t.size * PDF::FromList::UNDERLINE_OFFSET - thick / 2
      [pt(t.x, top), pt(t.x + width, top), pt(t.x + width, top + thick), pt(t.x, top + thick)]
    end
  end
end
