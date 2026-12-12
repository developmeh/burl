module PlantUML::Description
  # A description diagram's notes as Svek sizes and draws them (formal-spec
  # 12 S58, S59; `EntityImageNote`, `Opale` and
  # `GraphvizImageBuilder.isOpalisable`, read at a00eddaf).
  module Notes
    alias Point = {Float64, Float64}

    SIZE  = 13.0
    FILL  = "#FEFFDD"
    LINE  = "#181818"
    INK   = "#000000"
    PLACE = "note"
    # The folded corner's side (`Opale.cornersize`).
    FOLD = 10.0
    # Half the pointer's width where it leaves the note (`Opale.delta`).
    HALF = 4.0

    # A note's pointer, from its corner: the side it leaves by, the link's
    # end at the note, and its far end, the tip.
    record Pointer, side : Symbol, base : Point, tip : Point

    # The links drawn as a note's pointer: each note's (an index into
    # `g.entities`) pointer, and the links (indexes into `g.links`) not
    # drawn for them.
    record Tied, pointers : Hash(Int32, Pointer), skipped : Set(Int32)

    # A note's image (12 S58): its lines at 13, left-aligned, 6 left and 15
    # right of them and 5 above and below.
    def self.image(e : Entity, m : Render::TextMeasure) : EntityImage
      lines = e.label.split('\n').map do |t|
        raise Render::Refused.new("an <img> in a #{PLACE}", e.line_number) if t.matches?(/<img\b/i)
        raise Render::Refused.new("a table in a #{PLACE}", e.line_number) if Render::LabelTable::ROW.matches?(t)
        EntityImage.check_marks(t, PLACE, e.line_number)
        ps = Render::Creole.pieces(t, SIZE, PLACE, e.line_number, escape: EntityImage::ESCAPE)
        EntityImage::Line.new(ps, ps.sum { |p| Render::Creole.width(m, p) }, 0.0, false)
      end
      EntityImage.new(e, lines, m)
    end

    # Ties each note to its link once dot has laid them out (12 S59): a
    # note's only link that is not hidden, its other end no note, routed
    # by dot as one curve, is drawn as the note's pointer and not as a
    # link. `paths` are the links' and `at` the entities' corners, in one
    # frame.
    def self.tie(g : Graph, images : Array(EntityImage), paths : Array(Array(Point)), at : Array(Point)) : Tied
      tied = Tied.new(Hash(Int32, Pointer).new, Set(Int32).new)
      g.entities.each_with_index do |e, i|
        next unless e.shape == "note"
        mine = (0...g.links.size).select { |j| !g.links[j].hidden && (g.links[j].from == e.alias || g.links[j].to == e.alias) }
        next unless mine.size == 1
        j = mine[0]
        l = g.links[j]
        other = l.from == e.alias ? l.to : l.from
        next if g.entities.any? { |o| o.alias == other && o.shape == "note" } || paths[j].size > 4
        tied.pointers[i] = pointer(paths[j], at[i], images[i].width, images[i].height)
        tied.skipped << j
      end
      tied
    end

    # The pointer along `path` for the note whose corner is `at`
    # (`EntityImageNote.drawU`): the path is taken from its end nearer
    # the note's center, and the side is the one that end is nearest,
    # left, right, up, down in that order on a tie (`getOpaleStrategy`).
    def self.pointer(path : Array(Point), at : Point, w : Float64, h : Float64) : Pointer
      near = {path[0][0] - at[0], path[0][1] - at[1]}
      far = {path[-1][0] - at[0], path[-1][1] - at[1]}
      gap = ->(p : Point) { Math.hypot(p[0] - w / 2, p[1] - h / 2) }
      near, far = far, near if gap.call(near) > gap.call(far)
      right, down, left, up = (w - near[0]).abs, (h - near[1]).abs, near[0].abs, near[1].abs
      side = if left <= right && left <= down && left <= up
               :left
             elsif right <= down && right <= left && right <= up
               :right
             elsif up <= right && up <= down && up <= left
               :up
             else
               :down
             end
      Pointer.new(side, near, far)
    end

    # `MathUtils.limitation`: `v` no less than `low`, then no more than `high`.
    private def self.limited(v : Float64, low : Float64, high : Float64) : Float64
      v < low ? low : v > high ? high : v
    end

    # The outline from the note's corner, as `Opale` writes it with a round
    # corner of 0: each of three corners an arc of radius 0 to itself, the
    # pointer a triangle 8 wide on its side. With no pointer it is
    # `getPolygonNormal`, which has no arc.
    def self.outline(w : Float64, h : Float64, ptr : Pointer?) : Array({Char, Point})
      return [{'M', {0.0, 0.0}}, {'L', {0.0, h}}, {'L', {w, h}}, {'L', {w, FOLD}}, {'L', {w - FOLD, 0.0}}, {'L', {0.0, 0.0}}] unless ptr
      pts = [{'M', {0.0, 0.0}}]
      if ptr.side == :left
        y = limited(ptr.base[1] - HALF, 0.0, h - 2 * HALF)
        pts << {'L', {0.0, y}} << {'L', ptr.tip} << {'L', {0.0, y + 2 * HALF}}
      end
      pts << {'L', {0.0, h}} << {'A', {0.0, h}}
      if ptr.side == :down
        x = limited(ptr.base[0] - HALF, 0.0, w)
        pts << {'L', {x, h}} << {'L', ptr.tip} << {'L', {x + 2 * HALF, h}}
      end
      pts << {'L', {w, h}} << {'A', {w, h}}
      if ptr.side == :right
        y = limited(ptr.base[1] - HALF, FOLD, h - 2 * HALF)
        pts << {'L', {w, y + 2 * HALF}} << {'L', ptr.tip} << {'L', {w, y}}
      end
      pts << {'L', {w, FOLD}} << {'L', {w - FOLD, 0.0}}
      if ptr.side == :up
        x = limited(ptr.base[0] - HALF, 0.0, w - FOLD)
        pts << {'L', {x + 2 * HALF, 0.0}} << {'L', ptr.tip} << {'L', {x, 0.0}}
      end
      pts << {'L', {0.0, 0.0}} << {'A', {0.0, 0.0}}
    end

    # A note at `x`, `y`: its outline, its fold, stroked as the outline on
    # a note with a pointer and 1 wide on one without, and its lines.
    def self.draw(items : Array(Render::DL::Prim), image : EntityImage, x : Float64, y : Float64, ptr : Pointer?) : Nil
      w = image.width
      line = Render::DL::Stroke.new(LINE, 0.5)
      segs = outline(w, image.height, ptr).map do |(c, (px, py))|
        Render::DL::Segment.new(c, c == 'A' ? [0.0, 0.0, 0.0, 0.0, 0.0, x + px, y + py] : [x + px, y + py])
      end
      items << Render::DL::Path.new(segs, Render::DL::Paint.new(fill: FILL, stroke: line))
      fold = [{w - FOLD, 0.0}, {w - FOLD, FOLD}, {w, FOLD}, {w - FOLD, 0.0}].map_with_index do |(px, py), k|
        Render::DL::Segment.new(k == 0 ? 'M' : 'L', [x + px, y + py])
      end
      items << Render::DL::Path.new(fold, Render::DL::Paint.new(fill: FILL, stroke: ptr ? line : Render::DL::Stroke.new(LINE, 1.0)))
      image.runs(x, y).each { |t| Render::Draw.text(items, t, fill: INK) }
    end

    # A note's extent (`LimitFinder`): its outline's points, the pointer's
    # tip among them.
    def self.extent(image : EntityImage, x : Float64, y : Float64, ptr : Pointer?) : {Float64, Float64, Float64, Float64}
      pts = outline(image.width, image.height, ptr).map(&.[1])
      {x + pts.min_of(&.[0]), y + pts.min_of(&.[1]), x + pts.max_of(&.[0]), y + pts.max_of(&.[1])}
    end
  end
end
