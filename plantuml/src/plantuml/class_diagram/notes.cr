module PlantUML::ClassDiagram
  # A class diagram's notes as Svek sizes and draws them (formal-spec 14 S23-S25;
  # `EntityImageNote`, `Opale`, `EntityImageTips`, a00eddaf), the state subset's notes'
  # outline and pointer reused (plan 1355 S7).
  module Notes
    alias Point = {Float64, Float64}

    SIZE  = 13.0
    FILL  = "#FEFFDD"
    LEFT  =  6.0
    RIGHT = 15.0
    PAD   =  5.0
    FOLD  = 10.0
    # The gap after each member note in a tips entity (`EntityImageTips.ySpacing`).
    SPACING = 10.0
    # A note on a link's padding round it (`EntityImageNoteLink`; state's 14 w24).
    LINK_PAD = 5.0
    PLACE    = "class diagram's note"

    record Line, pieces : Array(Render::Creole::Piece), ascent : Float64, descent : Float64
    record Image, w : Float64, h : Float64, rows : Array(Line), fill : String

    # A note: its lines at 13 pt, 6 left and 15 right of them and 5 above and below, in
    # its fill or the default.
    def self.image(lines : Array(String), fill : String?, at : Int32, m : Render::TextMeasure) : Image
      body = lines.map do |t|
        raise Render::Refused.new("an empty line in a #{PLACE}", at) if t.empty?
        ps = Render::Creole.pieces(t, SIZE, PLACE, at, unicode: true, underline: true, escape: State::Draw::BODY_ESCAPE)
        Line.new(ps, Render::Creole.ascent(m, ps), Render::Creole.descent(m, ps))
      end
      tw = body.max_of { |l| l.pieces.sum { |p| Render::Creole.width(m, p) } }
      Image.new(tw + LEFT + RIGHT, body.sum { |l| l.ascent + l.descent } + 2 * PAD, body, fill || FILL)
    end

    # A tips entity's member notes, each an image, in order.
    def self.tips(e : Entity, m : Render::TextMeasure) : Array(Image)
      e.tips.map { |(_, lines, fill)| image(lines, fill, e.line_number, m) }
    end

    # Its size: as wide as its widest note, as high as all of them with 10 after each.
    def self.tips_size(imgs : Array(Image)) : Point
      {imgs.max_of(&.w), imgs.sum { |i| i.h + SPACING }}
    end

    # A note drawn at `x`, `y`: its outline, pointing along `ptr` when it has one; its
    # fold, stroked as the outline on a note with a pointer and 1 wide on one without;
    # its lines (state's `draw_note`).
    def self.draw(items : Array(Render::DL::Prim), img : Image, x : Float64, y : Float64, ptr : State::Draw::Pointer?, m : Render::TextMeasure) : Nil
      line = Render::DL::Stroke.new(LINE, 0.5)
      segs = State::Draw.note_outline(img.w, img.h, ptr).map do |(c, (px, py))|
        Render::DL::Segment.new(c, c == 'A' ? [0.0, 0.0, 0.0, 0.0, 0.0, x + px, y + py] : [x + px, y + py])
      end
      items << Render::DL::Path.new(segs, Render::DL::Paint.new(fill: img.fill, stroke: line))
      fold = [{x + img.w - FOLD, y}, {x + img.w - FOLD, y + FOLD}, {x + img.w, y + FOLD}, {x + img.w - FOLD, y}]
      fold_segs = fold.map_with_index { |(px, py), k| Render::DL::Segment.new(k == 0 ? 'M' : 'L', [px, py]) }
      items << Render::DL::Path.new(fold_segs, Render::DL::Paint.new(fill: img.fill, stroke: ptr ? line : Render::DL::Stroke.new(LINE, 1.0)))
      text(items, img, x, y, m)
    end

    private def self.text(items : Array(Render::DL::Prim), img : Image, x : Float64, y : Float64, m : Render::TextMeasure) : Nil
      baseline, below = y + PAD, 0.0
      img.rows.each do |l|
        baseline += below + l.ascent
        below = l.descent
        Render::Creole.runs(l.pieces, x + LEFT, baseline, below, m).each { |t| Render::Draw.text(items, t, fill: INK) }
      end
    end

    # A note's extent: its outline's points, the pointer's tip among them.
    def self.extent(img : Image, x : Float64, y : Float64, ptr : State::Draw::Pointer?) : {Float64, Float64, Float64, Float64}
      pts = State::Draw.note_outline(img.w, img.h, ptr).map { |(_, p)| p }
      {x + pts.min_of(&.[0]), y + pts.min_of(&.[1]), x + pts.max_of(&.[0]), y + pts.max_of(&.[1])}
    end

    # A tips entity's notes at `x`, `y`, stacked with 10 after each, each pointing at
    # its member's row in the class at `cx`, `cy` (`EntityImageTips.drawU`): from half
    # way down its side to the row's text's end for a note on the right, its start for
    # one on the left, at the row's middle. Returns each note's corner and pointer.
    def self.tips_placed(e : Entity, imgs : Array(Image), x : Float64, y : Float64, cls : Box, cx : Float64, cy : Float64) : Array({Image, Point, State::Draw::Pointer})
      right = e.name.ends_with?("#{KEY_SEP}right")
      oy = 0.0
      e.tips.map_with_index do |(member, _, _), i|
        img = imgs[i]
        row = cls.member_row(member) || raise Render::Refused.new("a note on a member #{member} the class does not have", e.line_number)
        tx = cx + (right ? row[1] : row[0]) - x
        ty = cy + row[2] - (y + oy)
        placed = {img, {x, y + oy}, State::Draw::Pointer.new(right ? :left : :right, {0.0, img.h / 2}, {tx, ty})}
        oy += img.h + SPACING
        placed
      end
    end

    # A note on a link (14 S25; state's `draw_link_note`): at its label's corner, in by
    # the padding, its width and height truncated, outline and fold stroked alike.
    def self.draw_link_note(items : Array(Render::DL::Prim), img : Image, x : Float64, y : Float64, m : Render::TextMeasure) : Nil
      x0, y0, w, h = link_note_ink(img, x, y)
      line = Render::DL::Stroke.new(LINE, 0.5)
      outline = [{x0, y0}, {x0, y0 + h}, {x0 + w, y0 + h}, {x0 + w, y0 + FOLD}, {x0 + w - FOLD, y0}, {x0, y0}]
      fold = [{x0 + w - FOLD, y0}, {x0 + w - FOLD, y0 + FOLD}, {x0 + w, y0 + FOLD}, {x0 + w - FOLD, y0}]
      {outline, fold}.each do |pts|
        segs = pts.map_with_index { |(px, py), k| Render::DL::Segment.new(k == 0 ? 'M' : 'L', [px, py]) }
        items << Render::DL::Path.new(segs, Render::DL::Paint.new(fill: img.fill, stroke: line))
      end
      text(items, img, x0, y0, m)
    end

    def self.link_note_ink(img : Image, x : Float64, y : Float64) : {Float64, Float64, Float64, Float64}
      {x + LINK_PAD, y + LINK_PAD, img.w.to_i.to_f, img.h.to_i.to_f}
    end

    # Ties each note to its link once dot has laid them out (14 S23, S24), and returns the
    # links not drawn: every tips entity's link, and a note's one link drawn as its pointer
    # instead (`GraphvizImageBuilder.isOpalisable`: the note's only link, its other end no
    # note, routed by dot as one curve). A tips entity learns its class's corner.
    def self.attach(g : Graph, boxes : Array(Box), corners : Array(Point), links : Array(Link), paths : Array(Array(Point))) : Set(Int32)
      skipped = Set(Int32).new
      index = g.entities.each_with_index.to_h { |e, i| {e.name, i} }
      links.each_with_index { |l, j| skipped << j if l.invisible }
      g.entities.each_with_index do |e, i|
        mine = (0...links.size).select { |j| links[j].from == e.name || links[j].to == e.name }
        case e.kind
        when "note"
          next unless mine.size == 1
          j = mine[0]
          other = links[j].from == e.name ? links[j].to : links[j].from
          k = index[other]? || next
          next if g.entities[k].kind == "note" || paths[j].size > 4
          boxes[i].pointer = State::Draw.pointer(paths[j], corners[i], boxes[i].width, boxes[i].height)
          skipped << j
        when "tips"
          j = mine.find { |x| links[x].invisible } || next
          other = links[j].from == e.name ? links[j].to : links[j].from
          k = index[other]
          boxes[i].tips_target = {boxes[k], {corners[k][0] - corners[i][0], corners[k][1] - corners[i][1]}}
        end
      end
      skipped
    end

    # `BodierAbstract.matchScore`: where `candidate` first starts in `full`, each letter
    # before it 1,000,000,000 and anything else 1, then each letter or digit right after
    # it 1,000,000 and, from the first other character on, each 1,000; or the most when
    # it is not in it.
    def self.match_score(full : String, candidate : String) : Int64
      score = 0_i64
      (0..full.size - candidate.size).each do |i|
        if full[i, candidate.size] == candidate
          seen = false
          full[(i + candidate.size)..].each_char do |ch|
            if !seen && ch.alphanumeric?
              score += 1_000_000
            else
              seen = true
              score += 1_000
            end
          end
          return score
        end
        score += full[i].letter? ? 1_000_000_000_i64 : 1_i64
      end
      Int64::MAX
    end
  end
end
