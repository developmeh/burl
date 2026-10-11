module PlantUML::Render
  # A page's display list (`DL::Document`) from its `Layout`, in the
  # order the oracle draws: a top legend; the boxes; each lifeline in a
  # group titled with its participant's name, followed by whatever a
  # tile draws after that lifeline; then every head with its name; then
  # every footbox with its name; then each tile's body drawing, in
  # element order; then a bottom legend.
  module Page
    # What draws across tiles rather than from one (slice 3's bars, which
    # a diagram may open with `++` on any message): each is called once
    # per page, after every tile has drawn, so what it appends after a
    # lifeline lands there.
    alias Drawer = Layout, DL::Sink -> Nil
    DRAWERS = [] of Drawer

    def self.build(layout : Layout) : DL::Document
      sink = DL::Sink.new
      layout.tiles.each { |t| t.draw(layout, sink) if layout.on_page?(t) }
      DRAWERS.each(&.call(layout, sink))
      items = [] of DL::Prim
      layout.legend.try { |l| Draw.legend(items, l) if l.top? }
      layout.boxes.each { |b| Draw.box(items, b) }
      breaks = layout.lifeline_breaks
      layout.columns.each do |c|
        lifeline(items, c, breaks, title(c.participant, layout.context.diagram.hides.stereotype?))
        sink.after_lifeline?(c.index).try { |extra| items.concat(extra) }
      end
      layout.columns.each { |c| Heads.draw(items, c.participant.kind, c.head, c.head_name, false) }
      layout.columns.each { |c| (f = c.foot) && (n = c.foot_name) && Heads.draw(items, c.participant.kind, f, n, true) }
      items.concat(sink.body)
      layout.legend.try { |l| Draw.legend(items, l) unless l.top? }
      DL::Document.new(layout.width_px, layout.height_px, items)
    end

    # A lifeline's title: the participant's name, or `<<stereotype>>` when
    # it has one. Under `hide stereotype` it is the name (`"Long name" as
    # A <<Stereo>>` is titled `Long name`, 2026-10-05). `Svg.title` writes
    # it as the oracle mangles it.
    def self.title(p : Participant, hide_stereotype : Bool = false) : String
      (s = p.stereotype) && !hide_stereotype ? "<<#{s}>>" : p.name
    end

    LIFELINE = DL::Paint.new(stroke: DL::Stroke.new("#181818", 0.5, [5.0, 5.0]))
    DELAY    = DL::Paint.new(stroke: DL::Stroke.new("#181818", 0.5, [1.0, 4.0]))
    HIT_BOX  = DL::Paint.new(fill: "#000000", fill_opacity: 0.0)

    # A column's lifeline: one titled group per unbroken piece, and between
    # two pieces the break's 1,4-dotted line outside any group (a delay,
    # `...`: measured on 1.2026.3 / 208af3a, 2026-10-05, the pieces
    # 44.0679-83.7739 and 111.7739-153.4799 around 83.7739-111.7739).
    # Two breaks that touch are two dotted lines with no piece between
    # (two delays in a row, measured by burl-66 the same day: dotted
    # 199.48..227.48 and 227.48..270.462 between one group and the next).
    # With no breaks this is the one piece from top to bottom.
    private def self.lifeline(items : Array(DL::Prim), c : Column, breaks : Array({Float64, Float64}), title : String) : Nil
      from = c.top
      breaks.each do |top, bottom|
        next unless from <= top && top < c.bottom
        lifeline_piece(items, c, from, top, title) if from < top
        stop = {bottom, c.bottom}.min
        items << DL::Line.new(c.x, top, c.x, stop, DELAY)
        from = stop
      end
      lifeline_piece(items, c, from, c.bottom, title) if from < c.bottom
    end

    private def self.lifeline_piece(items : Array(DL::Prim), c : Column, top : Float64, bottom : Float64, title : String) : Nil
      items << DL::Group.new([
        DL::Rect.new(c.x - Constants::LIFELINE_HALF, top, 8.0, bottom - top, HIT_BOX),
        DL::Line.new(c.x, top, c.x, bottom, LIFELINE),
      ] of DL::Prim, title: title)
    end
  end

  # The drawing helpers tiles share. Each appends primitives to a list;
  # none writes SVG.
  module Draw
    alias Prims = Array(DL::Prim)

    ARROW     = DL::Paint.new(fill: "#181818", stroke: DL::Stroke.new("#181818", 1.0))
    SHAFT     = DL::Paint.new(stroke: DL::Stroke.new("#181818", 1.0))
    DOTTED    = DL::Paint.new(stroke: DL::Stroke.new("#181818", 1.0, [2.0, 2.0]))
    INVISIBLE = DL::Paint.new(fill: DL::NONE, stroke: DL::Stroke.new(DL::NONE, 1.0))

    # A message: its head polygon, its shaft, its label's texts.
    def self.message(l : Prims, m : MessageDraw) : Nil
      l << DL::Poly.new(m.head.to_a, ARROW)
      l << DL::Line.new(m.shaft[0], m.y, m.shaft[1], m.y, m.dotted? ? DOTTED : SHAFT)
      m.label_box.try { |b| label_box(l, b) }
      m.labels.each { |label| text(l, label) }
    end

    # A padded label's rect: drawn, though it shows nothing.
    def self.label_box(l : Prims, b : Rect) : Nil
      l << DL::Rect.new(b.x, b.y, b.w, b.h, INVISIBLE)
    end

    def self.text(l : Prims, t : TextRun, bold : Bool = t.bold) : Nil
      l << DL::Text.new(t.text, t.x, t.y, t.size, t.width, weight: bold ? 700 : nil)
    end

    def self.bold(l : Prims, t : TextRun) : Nil
      text(l, t, true)
    end

    # A path from M/L/C segments, each `{op, args}`.
    def self.path(segs : Array({Char, Array(Float64)}), paint : DL::Paint) : DL::Path
      DL::Path.new(segs.map { |(op, args)| DL::Segment.new(op, args) }, paint)
    end
  end
end
