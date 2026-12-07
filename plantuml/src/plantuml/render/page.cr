module PlantUML::Render
  # A page's display list (`DL::Document`) from its `Layout`, in the
  # order the oracle draws: a top legend; the warnings banner; the
  # boxes; each lifeline in a group titled with its participant's name,
  # followed by whatever a
  # tile draws after that lifeline; then every head with its name; then
  # every footbox with its name; then each tile's body drawing, in
  # element order; then a bottom legend. The chrome's header and title
  # come first of all, and its caption and footer last (08 §8.16 C9).
  module Page
    # What draws across tiles rather than from one (slice 3's bars, which
    # a diagram may open with `++` on any message): each is called once
    # per page, after every tile has drawn, so what it appends after a
    # lifeline lands there.
    alias Drawer = Layout, DL::Sink -> Nil
    DRAWERS = [] of Drawer

    def self.build(layout : Layout) : DL::Document
      sink = DL::Sink.new
      clip = Pages.clip(layout)
      layout.tiles.each { |t| t.draw(layout, sink) if layout.on_page?(t) }
      sink.clip! { |prim| Pages.prim(prim, clip) } if clip
      DRAWERS.each(&.call(layout, sink))
      p = layout.paints
      items = [] of DL::Prim
      p.background_rect.try { |paint| items << DL::Rect.new(0.0, 0.0, layout.width_px.to_f, layout.height_px.to_f, paint) }
      layout.chrome.each { |c| Draw.chrome(items, c, p) if c.before? }
      layout.legend.try { |l| Draw.legend(items, l, p) if l.top? }
      layout.banner.try { |b| Draw.banner(items, b, p) }
      layout.boxes.each { |b| Draw.box(items, b, p) }
      # A group's body (`sequenceGroupBodyBackgroundColor`) is drawn under
      # everything but the boxes, before the lifelines (measured 2026-10-11).
      p.group_body.try do |body|
        layout.groups.each do |g, d|
          next unless layout.on_page?(g)
          rect = DL::Rect.new(d.frame.x, d.frame.y, d.frame.w, d.frame.h, body)
          (clip ? Pages.prim(rect, clip) : rect).try { |r| items << r }
        end
      end
      items.concat(sink.before_lifelines)
      breaks = layout.lifeline_breaks
      layout.columns.each do |c|
        lifeline(items, c, breaks, clip, title(c.participant, layout.context.diagram.hides.stereotype?, p.underline), p)
        sink.after_lifeline?(c.index).try { |extra| items.concat(extra) }
      end
      style = Heads.actor_style(layout.context.diagram)
      # Every head not created, then every footbox, then the created heads,
      # in the oracle's order (1.2026.3 and 1.2026.8 alike; burl-3a,
      # 2026-10-11: `create C` / `A -> C` draws A's head, A's and C's
      # footboxes, then C's head). A created head is drawn by its message's
      # tile in 1.2026.8 (`CommunicationTile.java:352`), so under the page's
      # clip: on the page before its own it leaves its box's top pixel and
      # drops its name, and on a page after it is not drawn (probes c1, c2).
      layout.columns.each { |c| Heads.draw(items, c.participant, c.head, c.head_texts, false, p, style) unless c.created_at }
      layout.columns.each { |c| (f = c.foot) && Heads.draw(items, c.participant, f, c.foot_texts, true, p, style) }
      layout.columns.each do |c|
        next unless c.created_at
        head = [] of DL::Prim
        Heads.draw(head, c.participant, c.head, c.head_texts, false, p, style)
        items.concat(clip ? head.compact_map { |prim| Pages.prim(prim, clip) } : head)
      end
      items.concat(sink.body)
      layout.legend.try { |l| Draw.legend(items, l, p) unless l.top? }
      layout.chrome.each { |c| Draw.chrome(items, c, p) unless c.before? }
      DL::Document.new(layout.width_px, layout.height_px, items, background: p.background).scaled(OutputScale.factor(layout))
    end

    # A lifeline's title: the participant's name, or its stereotype's parts
    # when it has one, joined with nothing between (`<<A>> <<B>>` is titled
    # `<<A>><<B>>`, written `..A....B..`, on 1.2026.3 and 1.2026.8,
    # 2026-10-11). Under `hide stereotype` it is the name (`"Long name" as
    # A <<Stereo>>` is titled `Long name`, 2026-10-05). Under
    # `sequenceParticipant underline` a name carries `<u>` in front
    # (`.u.Alice`) and a stereotype does not (`..X..`), as the stereotype
    # line is not underlined (measured 2026-10-11, 1.2026.3 and 1.2026.8).
    # `Svg.title` writes it as the oracle mangles it. A name of several
    # lines is titled with its first line alone, empty if that is
    # (`Display.toTooltipText`; 11 S30).
    def self.title(p : Participant, hide_stereotype : Bool = false, underline : String? = nil) : String
      if (s = p.stereotype) && !hide_stereotype
        Heads.stereotype_parts(s).join
      else
        first = p.name.split(/\\n|\n/).first? || ""
        underline ? "<u>#{first}" : first
      end
    end

    # A column's lifeline: one titled group per unbroken piece, and between
    # two pieces the break's 1,4-dotted line outside any group (a delay,
    # `...`: measured on 1.2026.3 / 208af3a, 2026-10-05, the pieces
    # 44.0679-83.7739 and 111.7739-153.4799 around 83.7739-111.7739).
    # Two breaks that touch are two dotted lines with no piece between
    # (two delays in a row, measured by burl-66 the same day: dotted
    # 199.48..227.48 and 227.48..270.462 between one group and the next).
    # With no breaks this is the one piece from top to bottom.
    #
    # On every page, 1.2026.8 draws every piece of the whole alive span,
    # cut at each delay lying wholly inside that span
    # (`MutingLine.drawLine`), then trimmed to the page's clip
    # (`PlayingSpaceWithParticipants.drawU`, read at the v1.2026.8 tag). So a
    # piece on another page still leaves its titled group, empty, and a delay
    # or a destroyed lifeline ending on the page's first row leaves a
    # zero-length line there (probes z1-z9, 2026-10-11).
    private def self.lifeline(items : Array(DL::Prim), c : Column, breaks : Array({Float64, Float64}), clip : {Float64, Float64}?, title : String, p : Paints) : Nil
      start, stop = c.alive
      from = start
      breaks.sort_by(&.[0]).each do |top, bottom|
        next unless top >= start && bottom <= stop
        lifeline_piece(items, c, from, top, clip, title, p)
        clipped_line(c, top, bottom, clip).try { |(y1, y2)| items << DL::Line.new(c.x, y1, c.x, y2, p.delay) }
        from = bottom
      end
      lifeline_piece(items, c, from, stop, clip, title, p)
    end

    private def self.lifeline_piece(items : Array(DL::Prim), c : Column, top : Float64, bottom : Float64, clip : {Float64, Float64}?, title : String, p : Paints) : Nil
      return if top == bottom
      inside = [] of DL::Prim
      rect = clip ? Pages.rect(top, bottom - top, clip) : {top, bottom - top}
      rect.try { |(y, h)| inside << DL::Rect.new(c.x - Constants::LIFELINE_HALF, y, 8.0, h, Paints::HIT_BOX) }
      clipped_line(c, top, bottom, clip).try { |(y1, y2)| inside << DL::Line.new(c.x, y1, c.x, y2, p.lifeline) }
      items << DL::Group.new(inside, title: title)
    end

    # A lifeline segment as the page's clip leaves it (`Pages.line`; a
    # one-page diagram has no clip): an end on the clip's edge keeps a
    # zero-length line.
    private def self.clipped_line(c : Column, y1 : Float64, y2 : Float64, clip : {Float64, Float64}?) : {Float64, Float64}?
      return nil if y1 == y2
      return {y1, y2} unless clip
      Pages.line(c.x, y1, c.x, y2, clip).try { |(_, a, _, b)| {a, b} }
    end
  end

  # The drawing helpers tiles share. Each appends primitives to a list;
  # none writes SVG.
  module Draw
    alias Prims = Array(DL::Prim)

    INVISIBLE = DL::Paint.new(fill: DL::NONE, stroke: DL::Stroke.new(DL::NONE, 1.0))

    # A message: its head polygon, its shaft, its label's texts.
    def self.message(l : Prims, m : MessageDraw, p : Paints) : Nil
      tag = p.tag(m.message, m.index)
      ap = p.arrow(m.colour, m.index, tag)
      marks(l, m.marks, ap)
      l << DL::Line.new(*m.line, m.dotted? ? ap.dotted : ap.shaft)
      m.label_box.try { |b| label_box(l, b) }
      m.labels.each { |label| label(l, label, p.arrow_font(tag), p) }
    end

    # A message label's run in `fill`, or a link's in `hyperlinkColor`,
    # underlined unless `hyperlinkUnderline false` (11 T22). Neither
    # `arrowFontColor` nor a `<u>` around the link reaches it: under
    # `hyperlinkUnderline false`, `<u>[[…]]</u>` draws no underline
    # (1.2026.8, 2026-11-08).
    #
    # A rule of the label's table is drawn in the label's colour, 1 wide
    # (11 S23).
    def self.label(l : Prims, t : TextRun | LabelRule, fill : DL::Colour, p : Paints) : Nil
      return l << DL::Line.new(t.x1, t.y1, t.x2, t.y2, DL::Paint.new(stroke: DL::Stroke.new(fill, 1.0))) if t.is_a?(LabelRule)
      return text(l, t, fill: fill) unless link = t.link
      text(l, t.copy_with(underline: false), fill: p.hyperlink, decoration: p.hyperlink_underline, link: {link.href, link.title})
    end

    # What A5a draws at an arrow's ends, in order.
    def self.marks(l : Prims, marks : Array(Mark), ap : Paints::ArrowPaint) : Nil
      marks.each do |mk|
        case mk.kind
        in .head?   then l << DL::Poly.new(mk.points.dup, ap.head)
        in .barb?   then l << DL::Line.new(*mk.points[0], *mk.points[1], ap.barb)
        in .cross?  then l << DL::Line.new(*mk.points[0], *mk.points[1], ap.cross)
        in .circle? then l << DL::Ellipse.new(*mk.points[0], ArrowEnds::DIAM / 2, ArrowEnds::DIAM / 2, ap.circle)
        end
      end
    end

    # A padded label's rect: drawn, though it shows nothing.
    def self.label_box(l : Prims, b : Rect) : Nil
      l << DL::Rect.new(b.x, b.y, b.w, b.h, INVISIBLE)
    end

    # A text whose colour is `transparent`, `none` or `background` writes
    # nothing, and its room stays: 1.2026.8 drops the `<text>` and leaves
    # every other byte of the page as the coloured run's page has it, the
    # viewBox and each head's width included (measured 2026-11-07 on heads,
    # stereotypes, messages, notes, the legend, groups, dividers, delays,
    # refs and boxes; plan 318, BUG a NONE-fill text is drawn).
    #
    # An OpenIconic icon in the run is still drawn, with fill="none": the jar
    # keeps its `<path>`, same points, and changes only the fill (measured
    # the same day on `<&star>` in a message label and a note).
    def self.text(l : Prims, t : TextRun, bold : Bool = t.bold, *, fill : DL::Colour | String = "#000000", decoration : String? = nil,
                  link : {String, String}? = nil, family : String? = nil) : Nil
      if name = t.icon
        l << OpenIconic.prim(name, t.x, t.y, t.size, fill)
        return
      end
      return if DL::Colour.from(fill).none?
      decoration ||= "underline" if t.underline
      l << DL::Text.new(t.text, t.x, t.y, t.size, t.width, family: t.mono ? "monospace" : family || "sans-serif", weight: bold ? 700 : nil,
        style: t.italic ? "italic" : nil, decoration: decoration, fill: fill,
        link: link)
    end

    def self.bold(l : Prims, t : TextRun, *, fill : DL::Colour | String = "#000000") : Nil
      text(l, t, true, fill: fill)
    end

    # A path from M/L/C segments, each `{op, args}`.
    def self.path(segs : Array({Char, Array(Float64)}), paint : DL::Paint) : DL::Path
      DL::Path.new(segs.map { |(op, args)| DL::Segment.new(op, args) }, paint)
    end
  end
end
