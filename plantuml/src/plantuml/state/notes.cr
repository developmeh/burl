module PlantUML::State
  # Notes (plan 1355 S7), as 1.2026.8 sizes and draws them
  # (`EntityImageNote` and `Opale`, read at 149874a; measured on w21-w23
  # and scxml state5). A note on a state has one link, to that state:
  # dot routes it and it is never drawn; the note's outline points along
  # it instead (`GraphvizImageBuilder.isOpalisable`). A floating note
  # has no link and draws the plain outline.
  module Draw
    NOTE_SIZE   = 13.0
    NOTE_FILL   = "#FEFFDD"
    NOTE_LEFT   =  6.0
    NOTE_RIGHT  = 15.0
    NOTE_TOPPAD =  5.0
    NOTE_FOLD   = 10.0
    NOTE_DELTA  =  4.0

    # A note's pointer, in the note's own coordinates: the side it leaves
    # by, where its link starts (the base) and where it ends (the tip).
    record Pointer, side : Symbol, base : Point, tip : Point

    def self.note_image(e : Entity, lines : Array(String), m : Render::TextMeasure) : Image
      body = lines.map do |t|
        ps = Render::Creole.pieces(t, NOTE_SIZE, "state diagram's note", e.line_number, unicode: true, escape: BODY_ESCAPE)
        BodyLine.new(ps, Render::Creole.ascent(m, ps), Render::Creole.descent(m, ps))
      end
      tw = body.max_of { |l| l.pieces.sum { |p| Render::Creole.width(m, p) } }
      Image.new(tw + NOTE_LEFT + NOTE_RIGHT, body.sum { |l| l.ascent + l.descent } + 2 * NOTE_TOPPAD, tw, body)
    end

    # Which side the pointer leaves by, from the link's path in dot's
    # place and the note's corner there: the path is taken from its end
    # nearer the note's centre, and the side is the one that end is
    # nearest, left, right, up, down in that order on a tie.
    def self.pointer(path : Array(Point), at : Point, w : Float64, h : Float64) : Pointer
      base = {path[0][0] - at[0], path[0][1] - at[1]}
      tip = {path[-1][0] - at[0], path[-1][1] - at[1]}
      c = {w / 2, h / 2}
      dist = ->(p : Point) { Math.hypot(p[0] - c[0], p[1] - c[1]) }
      base, tip = tip, base if dist.call(base) > dist.call(tip)
      d1, d2, d3, d4 = (w - base[0]).abs, (h - base[1]).abs, base[0].abs, base[1].abs
      side = if d3 <= d1 && d3 <= d2 && d3 <= d4
               :left
             elsif d1 <= d2 && d1 <= d3 && d1 <= d4
               :right
             elsif d4 <= d1 && d4 <= d2 && d4 <= d3
               :up
             else
               :down
             end
      Pointer.new(side, base, tip)
    end

    # The outline's points, in the note's coordinates, as `Opale` writes
    # them with a corner of 0: each corner an arc of radius 0 to itself.
    # Without a pointer it is `getPolygonNormal`, with no arcs.
    private def self.note_outline(w : Float64, h : Float64, ptr : Pointer?) : Array({Char, Point})
      f = NOTE_FOLD
      d = NOTE_DELTA
      unless ptr
        return [{'M', {0.0, 0.0}}, {'L', {0.0, h}}, {'L', {w, h}}, {'L', {w, f}}, {'L', {w - f, 0.0}}, {'L', {0.0, 0.0}}]
      end
      pts = [{'M', {0.0, 0.0}}]
      if ptr.side == :left
        y1 = (ptr.base[1] - d).clamp(0.0, h - 2 * d)
        pts += [{'L', {0.0, y1}}, {'L', ptr.tip}, {'L', {0.0, y1 + 2 * d}}]
      end
      pts += [{'L', {0.0, h}}, {'A', {0.0, h}}]
      if ptr.side == :down
        x1 = (ptr.base[0] - d).clamp(0.0, w)
        pts += [{'L', {x1, h}}, {'L', ptr.tip}, {'L', {x1 + 2 * d, h}}]
      end
      pts += [{'L', {w, h}}, {'A', {w, h}}]
      if ptr.side == :right
        y1 = (ptr.base[1] - d).clamp(f, h - 2 * d)
        pts += [{'L', {w, y1 + 2 * d}}, {'L', ptr.tip}, {'L', {w, y1}}]
      end
      pts += [{'L', {w, f}}, {'L', {w - f, 0.0}}]
      if ptr.side == :up
        x1 = (ptr.base[0] - d).clamp(0.0, w - f)
        pts += [{'L', {x1 + 2 * d, 0.0}}, {'L', ptr.tip}, {'L', {x1, 0.0}}]
      end
      pts + [{'L', {0.0, 0.0}}, {'A', {0.0, 0.0}}]
    end

    private def self.draw_note(items : Array(Render::DL::Prim), img : Image, at : Point, ptr : Pointer?, m : Render::TextMeasure) : Nil
      x, y = at
      line = Render::DL::Stroke.new(BORDER, BORDER_WIDTH)
      segs = note_outline(img.w, img.h, ptr).map do |(c, (px, py))|
        Render::DL::Segment.new(c, c == 'A' ? [0.0, 0.0, 0.0, 0.0, 0.0, x + px, y + py] : [x + px, y + py])
      end
      items << Render::DL::Path.new(segs, Render::DL::Paint.new(fill: NOTE_FILL, stroke: line))
      # The fold: stroked as the outline is on a note with a pointer, and
      # 1 wide on a floating one (`drawNormal` draws it unstroked).
      f = NOTE_FOLD
      fold = [{x + img.w - f, y}, {x + img.w - f, y + f}, {x + img.w, y + f}, {x + img.w - f, y}]
      fold_segs = fold.map_with_index { |(px, py), k| Render::DL::Segment.new(k == 0 ? 'M' : 'L', [px, py]) }
      items << Render::DL::Path.new(fold_segs, Render::DL::Paint.new(fill: NOTE_FILL, stroke: ptr ? line : Render::DL::Stroke.new(BORDER, 1.0)))
      baseline, below = y + NOTE_TOPPAD, 0.0
      img.body.each do |l|
        baseline += below + l.ascent
        below = l.descent
        Render::Creole.runs(l.pieces, x + NOTE_LEFT, baseline, below, m).each { |t| Render::Draw.text(items, t, fill: INK) }
      end
    end

    # A note on a transition (`note on link`; w24): drawn by
    # `EntityImageNoteLink`, the sequence diagram's note component, as the
    # transition's label. Its block is the note's text with 6 and 15 either
    # side and 5 above and below, then 5 of padding each way (Rose's note
    # component; dot's table: 208 by 37 for a 198.6 by 27.7 note). With no
    # label of its own it is merged with an empty block, not margined
    # (`SvekEdge`: no `TextBlockMarged`), so no label margin and no
    # `UEmpty` in the extent (w24: its page 310, not 315).
    NOTE_LINK_PAD = 5.0

    def self.link_note_label(l : Description::Link, lines : Array(String), m : Render::TextMeasure) : Label
      img = note_image(Entity.new("", "", Kind::Note, l.line_number), lines, m)
      Label.new([] of Array(Render::Creole::Piece), [] of Float64, img.w + 2 * NOTE_LINK_PAD,
        img.h + 2 * NOTE_LINK_PAD, 0.0, note: img)
    end

    # Its outline at the label's corner, in by the padding,
    # its width and height truncated (`ComponentRoseNote.drawInternalU`);
    # the fold and the outline stroked alike.
    def self.link_note_ink(lb : Label, at : Point) : {Float64, Float64, Float64, Float64}
      img = lb.note.not_nil!
      {at[0] + NOTE_LINK_PAD, at[1] + NOTE_LINK_PAD, img.w.to_i.to_f, img.h.to_i.to_f}
    end

    private def self.draw_link_note(items : Array(Render::DL::Prim), lb : Label, at : Point, m : Render::TextMeasure) : Nil
      img = lb.note.not_nil!
      x, y, w, h = link_note_ink(lb, at)
      line = Render::DL::Stroke.new(BORDER, BORDER_WIDTH)
      f = NOTE_FOLD
      outline = [{x, y}, {x, y + h}, {x + w, y + h}, {x + w, y + f}, {x + w - f, y}, {x, y}]
      fold = [{x + w - f, y}, {x + w - f, y + f}, {x + w, y + f}, {x + w - f, y}]
      {outline, fold}.each do |pts|
        segs = pts.map_with_index { |(px, py), k| Render::DL::Segment.new(k == 0 ? 'M' : 'L', [px, py]) }
        items << Render::DL::Path.new(segs, Render::DL::Paint.new(fill: NOTE_FILL, stroke: line))
      end
      baseline, below = y + NOTE_TOPPAD, 0.0
      img.body.each do |bl|
        baseline += below + bl.ascent
        below = bl.descent
        Render::Creole.runs(bl.pieces, x + NOTE_LEFT, baseline, below, m).each { |t| Render::Draw.text(items, t, fill: INK) }
      end
    end

    # What 1.2026.8 draws otherwise, refused by name: a note on a state
    # that does not exist (the jar's "Not known"), on a note (a dashed link
    # and no pointer), or on a composite laid out as a cluster (no node, so
    # no pointer); a transition to or from a note.
    private def self.check_note_link(g : Graph, l : Description::Link, ends : Proc(String, Int32)) : Nil
      kind = ->(a : String) { g.entities.find(&.alias.==(a)).try(&.kind) }
      if l.tags.includes?(NOTE_TAG)
        target = kind.call(l.from).try(&.note?) ? l.to : l.from
        raise Render::Refused.new("a note on #{target}, which names no state", l.line_number) unless kind.call(target)
        raise Render::Refused.new("a note on a note", l.line_number) if kind.call(target).try(&.note?)
        if ends.call(l.from) < 0 || ends.call(l.to) < 0
          raise Render::Refused.new("a note on a composite state laid out as a cluster", l.line_number)
        end
      elsif kind.call(l.from).try(&.note?) || kind.call(l.to).try(&.note?)
        raise Render::Refused.new("a transition to or from a note", l.line_number)
      end
    end

    # A note's extent: its outline's points, the pointer's tip with them
    # (`LimitFinder` takes a path by its least and greatest point).
    private def self.note_box(img : Image, at : Point, ptr : Pointer?) : {Float64, Float64, Float64, Float64}
      pts = note_outline(img.w, img.h, ptr).map { |(_, p)| p }
      {at[0] + pts.min_of(&.[0]), at[1] + pts.min_of(&.[1]), at[0] + pts.max_of(&.[0]), at[1] + pts.max_of(&.[1])}
    end

    # Whether a note's link is drawn as the note's pointer: only when dot
    # routed it as one curve (`SvekEdge.isOpalisable`, read at 149874a;
    # burl-support's break pass on a578114f: a second note right of one
    # state, its link routed round the first, draws a dashed link and a
    # plain note). Otherwise the link is drawn, dashed 7,7, with no head.
    def self.opale?(l : Description::Link, path : Array(Point)) : Bool
      l.tags.includes?(NOTE_TAG) && path.size <= 4
    end

    private def self.draw_note_link(items : Array(Render::DL::Prim), ps : Array(Point)) : Nil
      segs = [Render::DL::Segment.new('M', [ps[0][0], ps[0][1]])]
      ps[1..].each_slice(3) do |k|
        raise Render::Refused.new("a Graphviz path that is not cubic") unless k.size == 3
        segs << Render::DL::Segment.new('C', k.flat_map { |(x, y)| [x, y] })
      end
      items << Render::DL::Path.new(segs, Render::DL::Paint.new(fill: "none", stroke: Render::DL::Stroke.new(BORDER, 1.0, [7.0, 7.0])))
    end

    # Each note's pointer in a run, from its link's path where dot put it.
    private def self.note_pointers(pl : RunPlan, paths : Array(Array(Point)), at : Array(Point)) : Hash(String, Pointer)
      pointers = {} of String => Pointer
      pl.links.each_with_index do |l, j|
        next unless opale?(l, paths[j])
        i = pl.ents.index { |e| e.kind.note? && (e.alias == l.from || e.alias == l.to) } || next
        pointers[pl.ents[i].alias] = pointer(paths[j], at[i], pl.images[i].w, pl.images[i].h)
      end
      pointers
    end
  end
end
