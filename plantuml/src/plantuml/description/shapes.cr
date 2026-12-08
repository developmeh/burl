module PlantUML::Description
  # The actor C4 draws under `SHOW_PERSON_PORTRAIT` (12 S21): `skinparam
  # actor { style awesome }`, 1.2026.8's `ActorAwesome` (read at 149874a,
  # `skin/ActorAwesome.java:50-109`). A head over shoulders, `T` (the
  # border width) of room round both. Every length here is the jar's.
  module Actor
    T           = Style::BORDER
    HEAD        = 32.0
    BODY_WIDTH  = 54.0
    BODY_HEIGHT = 28.0
    SHOULDER    = 16.0
    COLLAR      =  4.0
    RADIUS      =  8.0

    # Only the awesome style is drawn: an actor in any other (the stick man,
    # the default, or hollow) is refused by name.
    def self.check(style : Style, at : Int32) : Nil
      s = style.last("actorstyle")
      return if s && s.value.strip.downcase == "awesome"
      raise Render::Refused.new("an actor in the #{s.try(&.value.strip) || "stick man"} style", at)
    end

    def self.width : Float64
      BODY_WIDTH + 2 * T
    end

    def self.height : Float64
      HEAD + BODY_HEIGHT + 2 * T
    end

    # The head, as its centre and radius, for the figure whose top is `y`
    # and whose middle is `cx`.
    def self.head(cx : Float64, y : Float64) : {Float64, Float64, Float64}
      {cx, y + T + HEAD / 2, HEAD / 2}
    end

    # The shoulders: a path from the collar's middle, round the right
    # shoulder and down, along the bottom with rounded corners, and up and
    # round the left shoulder back to the collar.
    def self.body(cx : Float64, y : Float64) : Array(Render::DL::Segment)
      w, s, c, r, h = BODY_WIDTH / 2, SHOULDER, COLLAR, RADIUS, BODY_HEIGHT
      top = y + HEAD + T
      pt = ->(dx : Float64, dy : Float64) { [cx + dx, top + dy] }
      seg = ->(op : Char, ps : Array(Array(Float64))) { Render::DL::Segment.new(op, ps.flatten) }
      [seg.call('M', [pt.call(0.0, c)]),
       seg.call('C', [pt.call(c, c), pt.call(w - s - c, c), pt.call(w - s, 0.0)]),
       seg.call('C', [pt.call(w - s / 2, 0.0), pt.call(w, s / 2), pt.call(w, s)]),
       seg.call('L', [pt.call(w, h - r)]),
       seg.call('C', [pt.call(w, h - r / 2), pt.call(w - r / 2, h), pt.call(w - r, h)]),
       seg.call('L', [pt.call(-w + r, h)]),
       seg.call('C', [pt.call(-w + r / 2, h), pt.call(-w, h - r / 2), pt.call(-w, h - r)]),
       seg.call('L', [pt.call(-w, s)]),
       seg.call('C', [pt.call(-w, s / 2), pt.call(-w + s / 2, 0.0), pt.call(-w + s, 0.0)]),
       seg.call('C', [pt.call(-w + s + c, c), pt.call(-c, c), pt.call(0.0, c)])]
    end

    # The stick man (12 S51), the default style's figure (`ActorStickMan`,
    # read at a00eddaf): a head over a body, arms and legs, T of room
    # round it and 1 below.
    module Stick
      HEAD = 16.0
      BODY = 27.0
      ARMS =  8.0
      ARM  = 13.0
      LEGX = 13.0
      LEGY = 15.0

      def self.width : Float64
        {ARM, LEGX}.max * 2 + 2 * T
      end

      def self.height : Float64
        HEAD + BODY + LEGY + 2 * T + 1
      end

      def self.head(cx : Float64, y : Float64) : {Float64, Float64, Float64}
        {cx, y + T + HEAD / 2, HEAD / 2}
      end

      # The body, the arms and the legs, each stroke its own move, from
      # the neck, `HEAD + T` below the figure's top.
      def self.body(cx : Float64, y : Float64) : Array(Render::DL::Segment)
        top = y + HEAD + T
        seg = ->(op : Char, dx : Float64, dy : Float64) { Render::DL::Segment.new(op, [cx + dx, top + dy]) }
        [seg.call('M', 0.0, 0.0), seg.call('L', 0.0, BODY),
         seg.call('M', -ARM, ARMS), seg.call('L', ARM, ARMS),
         seg.call('M', 0.0, BODY), seg.call('L', -LEGX, BODY + LEGY),
         seg.call('M', 0.0, BODY), seg.call('L', LEGX, BODY + LEGY)]
      end
    end

    # The figure's size, the stick man's or the awesome one's.
    def self.width(stick : Bool) : Float64
      stick ? Stick.width : width
    end

    def self.height(stick : Bool) : Float64
      stick ? Stick.height : height
    end

    # The actor drawn in 1.2026.8's order (`USymbolSimpleAbstract`, read at
    # 149874a; 12 S21): the head, the shoulders, the label's lines, then
    # the stereotype. The figure's size is the jar's for a 0.5 border; a
    # dashed or thicker one is unmeasured. A stick man's body is drawn
    # unfilled (12 S51).
    def self.draw(items : Array(Render::DL::Prim), image : EntityImage, x : Float64, y : Float64, p : Style::Paint, at : Int32) : Nil
      raise Render::Refused.new("a border style or a border thickness on a drawn actor", at) if p.dash || p.width != Style::BORDER
      stroke = Render::DL::Stroke.new(p.border, p.width, p.dash)
      paint = Render::DL::Paint.new(fill: p.fill, stroke: stroke)
      cx, top = x + image.width / 2, y + image.stereo_height
      if image.stick?
        hx, hy, r = Stick.head(cx, top)
        items << Render::DL::Ellipse.new(hx, hy, r, r, paint)
        items << Render::DL::Path.new(Stick.body(cx, top), Render::DL::Paint.new(fill: "none", stroke: stroke))
      else
        hx, hy, r = head(cx, top)
        items << Render::DL::Ellipse.new(hx, hy, r, r, paint)
        items << Render::DL::Path.new(body(cx, top), paint)
      end
      lines = image.line_runs(x, y)
      lines.each { |(l, ts)| ts.each { |t| Render::Draw.text(items, t, fill: p.font) } unless l.stereotype }
      lines.each { |(l, ts)| ts.each { |t| Render::Draw.text(items, t, fill: p.stereo_font) } if l.stereotype }
    end

    # An actor's extent (12 S21): its head's, an ellipse's from its corner
    # to 1 short of its far one; its shoulders' path by every point; and
    # its text's, as a link label's is counted. Its text lies outside its
    # figure, so unlike a rectangle's it reaches the page's edge.
    def self.extent(img : EntityImage, x : Float64, y : Float64, m : Render::TextMeasure) : Array({Float64, Float64, Float64, Float64})
      cx, top = x + img.width / 2, y + img.stereo_height
      hx, hy, r = img.stick? ? Stick.head(cx, top) : head(cx, top)
      boxes = [{hx - r, hy - r, hx + r - 1, hy + r - 1}]
      (img.stick? ? Stick.body(cx, top) : body(cx, top)).each { |s| s.args.each_slice(2) { |(px, py)| boxes << {px, py, px, py} } }
      img.line_runs(x, y).each do |(l, ts)|
        ts.each do |t|
          boxes << {t.x - l.room, t.y - m.line_height(t.size) + 1.5, t.x + t.width + l.room, t.y + 1.5}
        end
      end
      boxes
    end
  end

  # The `database` and `queue` outlines (12 S17), as 1.2026.8 writes them
  # (c4-db-*, c4-queue-*, 2026-11-08): a filled body and an open rim,
  # each filling the box dot placed, `x`, `y`, `w` by `h`.
  #
  # - A database is a cylinder whose caps bulge `CAP` past the box's top
  #   and bottom edges' corners: the body runs down its sides from `CAP`
  #   below the top, and the rim is the top cap's near edge.
  # - A queue is a drum on its side whose ends curve `END` in: the body's
  #   straight edges run between `END` from each end, and the rim is the
  #   right end's near edge.
  module Shapes
    CAP = 10.0
    END =  5.0

    alias Segs = Array(Render::DL::Segment)

    def self.outline(shape : String, x : Float64, y : Float64, w : Float64, h : Float64) : {Segs, Segs}
      shape == "database" ? database(x, y, w, h) : queue(x, y, w, h)
    end

    # A rectangle under `DiagonalCorner d` (C4's `EightSidedShape`, d 18):
    # each corner cut `d` along both sides, written from the top edge's
    # left end clockwise and closed there (e-8, LayoutOptions-06,
    # 2026-11-08).
    def self.octagon(x : Float64, y : Float64, w : Float64, h : Float64, d : Float64) : Segs
      r, b = x + w, y + h
      [seg('M', x + d, y), seg('L', r - d, y), seg('L', r, y + d), seg('L', r, b - d), seg('L', r - d, b),
       seg('L', x + d, b), seg('L', x, b - d), seg('L', x, y + d), seg('L', x + d, y)]
    end

    private def self.seg(op : Char, *args : Float64) : Render::DL::Segment
      Render::DL::Segment.new(op, args.to_a)
    end

    private def self.database(x, y, w, h) : {Segs, Segs}
      mx, r, b = x + w / 2, x + w, y + h
      body = [seg('M', x, y + CAP), seg('C', x, y, mx, y, mx, y), seg('C', mx, y, r, y, r, y + CAP),
              seg('L', r, b - CAP), seg('C', r, b, mx, b, mx, b), seg('C', mx, b, x, b, x, b - CAP),
              seg('L', x, y + CAP)]
      rim = [seg('M', x, y + CAP), seg('C', x, y + 2 * CAP, mx, y + 2 * CAP, mx, y + 2 * CAP),
             seg('C', mx, y + 2 * CAP, r, y + 2 * CAP, r, y + CAP)]
      {body, rim}
    end

    private def self.queue(x, y, w, h) : {Segs, Segs}
      my, r, b = y + h / 2, x + w, y + h
      body = [seg('M', x + END, y), seg('L', r - END, y), seg('C', r, y, r, my, r, my),
              seg('C', r, my, r, b, r - END, b), seg('L', x + END, b), seg('C', x, b, x, my, x, my),
              seg('C', x, my, x, y, x + END, y)]
      rim = [seg('M', r - END, y), seg('C', r - 2 * END, y, r - 2 * END, my, r - 2 * END, my),
             seg('C', r - 2 * END, b, r - END, b, r - END, b)]
      {body, rim}
    end
  end
end
