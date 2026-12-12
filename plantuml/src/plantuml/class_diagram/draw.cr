module PlantUML::ClassDiagram
  # A link's label as Svek sizes it (formal-spec 14 S7): its lines at 13 pt, with 1 of
  # margin on every side, and a `<` or `>` glyph before them as wide and as high as the
  # font (`TextBlockArrow2`). dot is given the margined size, truncated. A first line
  # marked with a visibility, as a member is, draws that visibility's icon before the
  # text instead (14 S17).
  class Label
    SIZE   = 13.0
    MARGIN =  1.0
    # A link from a class to itself gets 6 (`SvekEdge.addVisibilityModifier`; 14 S39).
    LOOP_MARGIN = 6.0
    PLACE       = "link's label"
    # The icon's block: 11 square, 1 of margin after it and 2 above (`SvekEdge.
    # addVisibilityModifier`: `withMargin(visibility, 0, 1, 2, 0)`).
    ICON_W = 12.0
    ICON_H = 13.0

    getter lines : Array(Array(Render::Creole::Piece))
    getter width : Float64
    getter height : Float64
    getter glyph : Symbol?
    getter visibility : Char?
    # A `note on link`'s note, drawn in the label's place or beside its text (14 S25).
    getter note : Notes::Image?
    # The text's block (with its margin), and where it and the note start in the whole.
    @lw = 0.0
    @lh = 0.0
    @loff = {0.0, 0.0}
    @noff = {0.0, 0.0}
    # Whether the note is drawn before the text: alone, or left of or above it.
    getter? note_first = true
    getter margin = MARGIN

    def initialize(link : Link, @m : Render::TextMeasure)
      if (n = link.note_on) && link.label.nil?
        img = Notes.image(n[0], n[1], link.line_number, @m)
        @note = img
        @lines = [] of Array(Render::Creole::Piece)
        @width, @height = img.w + 2 * Notes::LINK_PAD, img.h + 2 * Notes::LINK_PAD
        return
      end
      @glyph = link.glyph
      @margin = LOOP_MARGIN if link.from == link.to
      texts = (link.label || "").split("\\n")
      # `VisibilityModifier.isVisibilityCharacter` on the first line: longer than 2, its
      # second character not its first, which is a mark; it is taken off, and the rest
      # trimmed (`Display.manageGuillemet`).
      if (f = texts.first?) && f.size > 2 && f[1] != f[0] && f[0].in?('-', '#', '~', '+', '*')
        raise Render::Refused.new("a link's label marked *", link.line_number) if f[0] == '*'
        raise Render::Refused.new("a link's label marked with a visibility and a < or > glyph", link.line_number) if @glyph
        @visibility = f[0]
        texts[0] = f[1..].strip
      end
      @lines = texts.map do |l|
        raise Render::Refused.new("an empty line in a link's label", link.line_number) if l.empty?
        Render::Creole.pieces(l, SIZE, PLACE, link.line_number, plain_chars: true)
      end
      text_w = @lines.max_of? { |ps| line_width(ps) } || 0.0
      @width = @lw = text_w + glyph_w + 2 * @margin
      @height = @lh = inner_h + 2 * @margin
      link.note_on.try { |nt| beside(Notes.image(nt[0], nt[1], link.line_number, @m), nt[2]) }
    end

    # The label's text and its note merged (`SvekEdge`: `mergeLR` centred for a note left
    # or right of it, `mergeTB` centred for one above, or below it otherwise; 14 S25).
    private def beside(img : Notes::Image, side : String?) : Nil
      @note = img
      @note_first = side.in?("left", "top")
      nw, nh = img.w + 2 * Notes::LINK_PAD, img.h + 2 * Notes::LINK_PAD
      case side
      when "left", "right"
        @width, @height = @lw + nw, {@lh, nh}.max
        @noff = {side == "left" ? 0.0 : @lw, (@height - nh) / 2}
        @loff = {side == "left" ? nw : 0.0, (@height - @lh) / 2}
      else
        @width, @height = {@lw, nw}.max, @lh + nh
        @noff = {(@width - nw) / 2, side == "top" ? 0.0 : @lh}
        @loff = {(@width - @lw) / 2, side == "top" ? nh : 0.0}
      end
    end

    # Its note, when it is a `note on link`, at its place in the label (14 S25).
    def draw_note(items : Array(Render::DL::Prim), x : Float64, y : Float64) : Nil
      @note.try { |img| Notes.draw_link_note(items, img, x + @noff[0], y + @noff[1], @m) }
    end

    # Its note's outline, for the extent.
    def note_ink(x : Float64, y : Float64) : {Float64, Float64, Float64, Float64}?
      @note.try { |img| Notes.link_note_ink(img, x + @noff[0], y + @noff[1]) }
    end

    # The room before the text: the glyph's, or the icon's.
    def glyph_w : Float64
      @glyph ? SIZE : @visibility ? ICON_W : 0.0
    end

    # The block inside the margin's height: the text's, the glyph's or the icon's.
    private def inner_h : Float64
      {text_h, @glyph ? SIZE : 0.0, @visibility ? ICON_H : 0.0}.max
    end

    # The icon's 11-square block for the margined block at `x`, `y`: centred on the text,
    # 2 below its margin.
    def icon_at(x : Float64, y : Float64) : {Float64, Float64}
      {x + @loff[0] + @margin, y + @loff[1] + @margin + (inner_h - ICON_H) / 2 + 2}
    end

    def text_h : Float64
      @lines.sum { |ps| Render::Creole.ascent(@m, ps) + Render::Creole.descent(@m, ps) }
    end

    def line_width(ps : Array(Render::Creole::Piece)) : Float64
      ps.sum { |p| Render::Creole.width(@m, p) }
    end

    # The runs, for the margined block whose top-left is `x`, `y`: centred lines after
    # the glyph's room.
    def runs(x : Float64, y : Float64) : Array(Render::TextRun)
      x, y = x + @loff[0], y + @loff[1]
      block = @lw - 2 * @margin - glyph_w
      top = y + @margin + (inner_h - text_h) / 2
      baseline, below = top, 0.0
      @lines.flat_map do |ps|
        baseline += below + Render::Creole.ascent(@m, ps)
        below = Render::Creole.descent(@m, ps)
        Render::Creole.runs(ps, x + @margin + glyph_w + (block - line_width(ps)) / 2, baseline, below, @m)
      end
    end

    # The glyph's triangle for the margined block at `x`, `y`, pointing along `angle`
    # (radians, 0 down and pi/2 right, as `TextBlockArrow2.getPoint` turns them): its
    # tip, then the corners 4/5 of pi either side, at (int)(size * 0.8) / 2 from a centre
    # that half the triangle's size and half the font's size place in the block.
    def glyph_points(x : Float64, y : Float64, angle : Float64) : Array({Float64, Float64})
      tri = (SIZE * 0.8).to_i
      r = (tri // 2).to_f
      # Its centre is (int)(size * 0.8) / 2 in from the block's own left, with no margin (c2-w06).
      cx = x + (tri // 2)
      cy = y + @margin + ({text_h, glyph_w}.max - SIZE) / 2 + SIZE / 2
      beta = Math::PI * 4 / 5
      pt = ->(a : Float64) { {cx + r * Math.sin(a), cy + r * Math.cos(a)} }
      [pt.call(angle), pt.call(angle + beta), pt.call(angle - beta), pt.call(angle)]
    end
  end

  # The page (formal-spec 14 S4-S7).
  module Draw
    alias Point = {Float64, Float64}
    # `EntityImageDegenerated`'s margin round a class drawn alone, and the size of an
    # empty page's drawing (`EntityImageSimpleEmpty`), measured on c1-one and pop25013's
    # `title Only`.
    ALONE =  7.0
    EMPTY = 10.0
    # Where `SvekResult` moves the drawing's least corner.
    CORNER = 6.0

    def self.page(g : Graph, m : Render::TextMeasure = Description::SvekMeasure.new, dot : String = Description::Dot::PINNED) : Render::DL::Document
      g.skin.style = ClassStyle.new(g)
      boxes = g.entities.map { |e| Box.new(e, m, g.portions(e), g.skin, ->(f : Member) { g.shown?(f) }) }
      g.skin.wrap.try { |w| Draw.unwrapped(g, boxes, w) }
      # A lone class with a link to itself is laid out by dot, as its loop is (14 S39).
      doc = g.entities.size < 2 && g.groups.empty? && g.written < 2 && g.links.empty? ? alone(g, boxes, m) : laid_out(g, boxes, m, dot)
      g.skin.style.try(&.finish(doc)) || doc
    end

    # A page of one class or none, drawn without dot (formal-spec 14 T3, S4).
    private def self.alone(g : Graph, boxes : Array(Box), m : Render::TextMeasure) : Render::DL::Document
      w, h = boxes.first?.try { |b| {b.width + 2 * ALONE, b.height + 2 * ALONE} } || {EMPTY, EMPTY}
      wr = Description::Draw.wrap(g.diagram, m, w, h)
      items = [] of Render::DL::Prim
      paints = Render::Paints.new(Render::Skin.for(g.diagram))
      # The header and title before the drawing, the caption and footer after it
      # (`DecorateEntityImage` draws its top block, the original, then its bottom one).
      wr.title.select(&.before?).each { |cd| Render::Draw.chrome(items, cd, paints) }
      wr.legend.try { |ld| legend(items, ld, paints, g) if ld.top? }
      boxes.first?.try(&.draw(items, ALONE + wr.sx, ALONE + wr.sy))
      wr.legend.try { |ld| legend(items, ld, paints, g) unless ld.top? }
      wr.title.reject(&.before?).each { |cd| Render::Draw.chrome(items, cd, paints) }
      # A circle's name, drawn below its block, grows the page to hold it (14 S4).
      rw, rh = boxes.first?.try(&.reach(ALONE + wr.sx, ALONE + wr.sy)) || {0, 0}
      Render::DL::Document.new({wr.width, rw}.max, {wr.height, rh}.max, items, kind: "CLASS")
    end

    # Each decoration's length, the amount it pulls its end of the path back (formal-spec
    # 14 S5; `Extremity*.getDecorationLength`, a00eddaf).
    PULL = {"<|" => 18.0, "|>" => 18.0, "^" => 18.0, "*" => 12.0, "o" => 12.0, "<" => 5.0, ">" => 5.0,
            "x" => 8.0, "}" => 8.0, "{" => 8.0, "+" => 16.0, "#" => 5.0}

    # A link's arrow as Svek reads it, as a description link's is: whether it is
    # inverted (`UP` and `LEFT` swap its ends), and its length: 1 for `LEFT` and `RIGHT`,
    # otherwise its body's characters. `minlen` is the length less 1.
    def self.arrow(l : Link) : {Bool, Int32}
      inv = l.direction == "UP" || l.direction == "LEFT"
      {inv, l.direction == "LEFT" || l.direction == "RIGHT" ? 1 : l.length}
    end

    private def self.laid_out(g : Graph, boxes : Array(Box), m : Render::TextMeasure, dot : String) : Render::DL::Document
      links = svek_order(g.links)
      # `groupInheritance`: each grouped class and its links' shared tail (14 S36).
      tails = Inherit.tails(g, grouped = Inherit.groups(g, links))
      ids, group_ids = Packages.ids(g, Description::Dot::FIRST_NODE)
      next_id = Description::Dot::FIRST_NODE + Packages.id_count(g)
      titles = g.groups.to_h { |k| {k.key, Packages::Title.new(k, m, g.skin.package_wrap)} }
      clusters = Packages.clusters(g, group_ids, titles, links)
      labels = links.map { |l| l.label || l.glyph || l.note_on ? Label.new(l, m) : nil }
      # Each link's cardinalities and roles at dot's tail and head: an inverted link's
      # ends swap.
      cards = links.map { |l| at_ends(l, {l.card1, l.card2}, m, false) }
      roles = links.map { |l| at_ends(l, {l.role1, l.role2}, m, true) }
      quals = links.map { |l| qualifiers(l, m) }
      widen(boxes, quals)
      shields = shields(links, roles, quals).merge(circle_shields(g, boxes, m))
      nodes = dot_nodes(g, boxes, links, ids, group_ids, shields, grouped.keys.to_set)
      edges = link_edges(g, links, ids, group_ids, labels, cards, roles, next_id, tails)
      edges.concat(grid(g, links, ids, group_ids, next_id + 4 * edges.size))
      all = Packages.with_empties(g, nodes, titles, group_ids)
      placed = Description::Dot.read(Description::Dot.run(Description::Dot.text(all, edges, clusters, left_to_right: g.left_to_right?), dot), all, edges, clusters)
      flip = ->(p : Point) { {p[0], p[1] + placed.height.to_f} }
      corners = Inherit.inset(nodes.map { |n| flip.call(placed.nodes[n.id]) }, g, grouped)
      paths = links.map_with_index { |_, j| Packages.clipped(edges[j], (placed.paths[edges[j].id]? || [] of Point).map { |p| flip.call(p) }, g, group_ids, placed, flip) }
      label_at = links.map_with_index { |_, j| edges[j].label_w ? flip.call(placed.labels[edges[j].id]) : {0.0, 0.0} }
      # A grouped link draws no head (`Link.getType` with a sametail).
      ends = links.map_with_index { |l, j| tails[j]? ? {"", ""} : edges[j].inverted ? {l.decor2, l.decor1} : {l.decor1, l.decor2} }
      slide = place(g, quals, paths)
      shifts = quals.map { |(t, hd)| {t.try(&.shift) || {0.0, 0.0}, hd.try(&.shift) || {0.0, 0.0}} }
      rects = corners.map_with_index { |(x, y), i| {x, y, boxes[i].width, boxes[i].height} }
      by_id = nodes.each_with_index.to_h { |(n, i)| {n.id, rects[i]} }
      marks = links.map_with_index { |_, j| end_marks(edges[j], cards[j], roles[j], paths[j], rects, by_id, placed, flip) }

      # The links not drawn: a tips entity's, and a note's drawn as its pointer (14 S23, S24).
      skipped = Notes.attach(g, boxes, corners, links, paths)
      links_drawn = links.map_with_index do |l, j|
        LinkDrawn.new(l, paths[j], ends[j], shifts[j], slide[j], labels[j], label_at[j], marks[j], quals[j], skipped.includes?(j))
      end
      frames = Packages.frames(g, group_ids, placed, flip)
      empties = Packages.empties(g, group_ids, all, placed, flip)
      extent = Packages.reach(frames, empties, titles, m)
      corners.each_with_index { |(x, y), i| extent.concat(boxes[i].extent(x, y)) }
      links_drawn.each { |d| extent.concat(link_extent(d, m)) }
      tris = Inherit.triangles(g, grouped, paths, corners, boxes, extent)
      dx = CORNER - extent.min_of(&.[0])
      dy = CORNER - extent.min_of(&.[1])
      wr = Description::Draw.wrap(g.diagram, m, extent.max_of(&.[2]) + dx - CORNER + 15, extent.max_of(&.[3]) + dy - CORNER + 15)
      dx, dy = dx + wr.sx, dy + wr.sy
      move = ->(p : Point) { {p[0] + dx, p[1] + dy} }

      items = [] of Render::DL::Prim
      paints = Render::Paints.new(Render::Skin.for(g.diagram))
      # The header and title before the drawing, the caption and footer after it
      # (`DecorateEntityImage` draws its top block, the original, then its bottom one).
      wr.title.select(&.before?).each { |cd| Render::Draw.chrome(items, cd, paints) }
      wr.legend.try { |ld| legend(items, ld, paints, g) if ld.top? }
      frames.each { |(k, (x, y, w, h))| Packages.draw(items, k, titles[k.key], *move.call({x, y}), w, h) }
      # The classes in id order, as Svek draws its nodes (14 S20; c6-p-dots), and each empty
      # package among them (S40).
      ((0...boxes.size).map { |i| {nodes[i].id, i} } + empties.keys.map { |id| {id, -1} }).sort!.each do |(id, i)|
        next Packages.draw_empty(items, empties[id], titles, move) if i < 0
        # A hidden class is laid out and not drawn (14 S32).
        next if g.hidden.includes?(g.entities[i].name)
        boxes[i].draw(items, *move.call(corners[i]))
        # A grouped class's triangle, right after its box (`SvekResult.drawU`).
        Inherit.draw(items, tris[i]?, move)
      end
      # A link to or from a hidden class is not drawn either.
      links_drawn.each { |d| draw_one(items, d, move, dx, dy) unless g.hidden.includes?(d.link.from) || g.hidden.includes?(d.link.to) }
      wr.legend.try { |ld| legend(items, ld, paints, g) unless ld.top? }
      wr.title.reject(&.before?).each { |cd| Render::Draw.chrome(items, cd, paints) }
      Render::DL::Document.new(wr.width, wr.height, items, kind: "CLASS")
    end

    # Each link's dot edge (14 S16, S22): its ends, a package's by its point, swapped for
    # an inverted link; its color id; its label's size; its minlen; and its tail's and
    # head's tables, a cardinality's or, where there is none, a role's.
    private def self.link_edges(g : Graph, links : Array(Link), ids : Hash(String, Int32), group_ids : Hash(String, Int32), labels : Array(Label?),
                                cards : Array({EndText?, EndText?}), roles : Array({EndText?, EndText?}), next_id : Int32,
                                tails : Hash(Int32, String) = {} of Int32 => String) : Array(Description::Dot::Edge)
      # A link to an empty package ends on its node (14 S40).
      end_id = ->(name : String) do
        if name.starts_with?(PACKAGE_END)
          k = Packages.group(g, name)
          Packages.empty?(g, k) ? group_ids[k.key] : -k.uid
        else
          ids[name]
        end
      end
      links.map_with_index do |l, j|
        inv, length = arrow(l)
        from, to = inv ? {end_id.call(l.to), end_id.call(l.from)} : {end_id.call(l.from), end_id.call(l.to)}
        tail, head = cards[j][0] || roles[j][0], cards[j][1] || roles[j][1]
        Description::Dot::Edge.new(from, to, next_id + 4 * j, labels[j].try(&.width), labels[j].try(&.height), length - 1, inv,
          tail_w: tail.try(&.width), tail_h: tail.try(&.height), head_w: head.try(&.width), head_h: head.try(&.height), invis: l.invisible,
          from_port: port(inv ? l.port2 : l.port1), to_port: port(inv ? l.port1 : l.port2), sametail: tails[j]?)
      end
    end

    # One link's cardinalities and roles (14 S16, S18): where dot put its tail's and
    # head's tables, moved off the classes, and its roles beside them.
    private def self.end_marks(e : Description::Dot::Edge, cards : {EndText?, EndText?}, roles : {EndText?, EndText?}, path : Array(Point),
                               rects : Array(Ends::Rect), by_id : Hash(Int32, Ends::Rect), placed : Description::Dot::Placement, flip : Point -> Point) : Array(Ends::Placed)
      t = (cards[0] || roles[0]).try { |c| {c, flip.call(placed.tails[e.id])} }
      hd = (cards[1] || roles[1]).try { |c| {c, flip.call(placed.heads[e.id])} }
      t, hd = Ends.collide(t, hd, rects)
      pair = {e.from, e.to}.to_a.compact_map { |id| by_id[id]?.try { |(rx, ry, rw, rh)| {rx, ry, rx + rw, ry + rh} } }
      marks(t, hd, cards, roles, path, pair)
    end

    # A link as laid out: its path from dot's tail, its decorations at that path's start and
    # end, its qualifiers' shifts and its start's slide (14 S19), its label and where it
    # goes, its cardinalities and roles placed, and its qualifiers.
    record LinkDrawn, link : Link, path : Array(Point), ends : {String, String}, shift : {Point, Point},
      slide : Float64, label : Label?, label_at : Point, marks : Array(Ends::Placed), quals : {Qualifier?, Qualifier?},
      skip : Bool = false

    # Where a link's drawing reaches (formal-spec 14 S4-S19): its path's points, then,
    # unless it is hidden, its decorations, qualifiers, label icon, cardinalities and roles
    # and label text. A path a qualifier moved counts as drawn (`LimitFinder.drawDotPath`).
    private def self.link_extent(d : LinkDrawn, m : Render::TextMeasure) : Array({Float64, Float64, Float64, Float64})
      reach = [] of {Float64, Float64, Float64, Float64}
      return [] of {Float64, Float64, Float64, Float64} if d.skip
      pts = drawn(d.path, d.ends, d.shift, d.slide)
      pts.each { |(x, y)| reach << {x, y, x, y} }
      return reach if d.link.hidden
      decorations(d.path, d.ends, d.link, d.shift).each { |prim| reach.concat(prim_extent(prim)) }
      d.quals.each { |q| q.try { |k| reach.concat(k.extent) } }
      d.label.try { |lb| label_icon(lb, *d.label_at).each { |prim| reach.concat(prim_extent(prim)) } }
      d.label.try(&.note_ink(*d.label_at)).try { |(x0, y0, w, h)| reach << {x0, y0, x0 + w, y0 + h} }
      d.marks.each { |(c, p)| reach.concat(c.extent(*p)) }
      d.label.try do |lb|
        # Its text reaches its right margin: 1, or a loop's 6.
        lb.runs(*d.label_at).each { |t| reach << {t.x, t.y - m.line_height(t.size) + 1.5, t.x + t.width + lb.margin, t.y + 1.5} }
      end
      reach
    end

    # A link drawn, moved by `move` (and `dx`, `dy`): its path and decorations, its label
    # with its glyph or icon, the tail's cardinality and role then the head's
    # (`SvekEdge.drawU`), then the tail's qualifier and the head's.
    private def self.draw_one(items : Array(Render::DL::Prim), d : LinkDrawn, move : Point -> Point, dx : Float64, dy : Float64) : Nil
      l = d.link
      return if l.hidden || d.skip
      ps = d.path.map { |p| move.call(p) }
      draw_link(items, l, ps, d.ends, d.shift, d.slide)
      if lb = d.label
        lx, ly = move.call(d.label_at)
        if glyph = lb.glyph
          pts = lb.glyph_points(lx, ly, angle(ps, glyph == :second))
          items << Render::DL::Poly.new(pts, Render::DL::Paint.new(fill: INK, stroke: Render::DL::Stroke.new(INK, 1.0)))
        end
        lb.draw_note(items, lx, ly) if lb.note_first?
        items.concat(label_icon(lb, lx, ly))
        lb.runs(lx, ly).each { |t| Render::Draw.text(items, t, fill: l.text_colour) }
        lb.draw_note(items, lx, ly) unless lb.note_first?
      end
      d.marks.each do |(c, p)|
        items.concat(c.icon(*move.call(p)))
        c.runs(*move.call(p)).each { |t| Render::Draw.text(items, t, fill: l.text_colour) }
      end
      d.quals.each { |q| q.try &.draw(items, dx, dy) }
    end

    # A link's two texts of one kind (`card1`, `card2` or `role1`, `role2`) as dot's tail
    # and head: swapped for an inverted link.
    private def self.at_ends(l : Link, texts : {String?, String?}, m : Render::TextMeasure, role : Bool) : {EndText?, EndText?}
      a, b = texts.map { |c| c.try { |t| EndText.new(t, l.line_number, m, role: role) } }
      arrow(l)[0] ? {b, a} : {a, b}
    end

    alias Sides = {Float64, Float64, Float64, Float64}

    # Each class's margins left, right, top and bottom (14 S18, S19): for each role at
    # it, `ceil(width) + 2` on its left and right; for each qualifier, its size on its
    # side. `Entity.ensureMargins` keeps the largest on each side.
    private def self.shields(links : Array(Link), roles : Array({EndText?, EndText?}), quals : Array({Qualifier?, Qualifier?})) : Hash(String, Sides)
      sides = {} of String => Sides
      merge = ->(name : String, s : Sides) do
        o = sides[name]? || {0.0, 0.0, 0.0, 0.0}
        sides[name] = { {o[0], s[0]}.max, {o[1], s[1]}.max, {o[2], s[2]}.max, {o[3], s[3]}.max }
      end
      links.each_with_index do |l, j|
        inv = arrow(l)[0]
        {inv ? l.to : l.from, inv ? l.from : l.to}.each_with_index do |name, k|
          roles[j][k].try { |r| merge.call(name, {r.margin, r.margin, 0.0, 0.0}) }
          quals[j][k].try { |q| merge.call(name, q.margins) }
        end
      end
      sides
    end

    # A link's qualifiers at dot's tail and head (14 S19): beside the class on a link of
    # length 1, else below the tail and above the head.
    private def self.qualifiers(l : Link, m : Render::TextMeasure) : {Qualifier?, Qualifier?}
      inv, length = arrow(l)
      texts = inv ? {l.qual2, l.qual1} : {l.qual1, l.qual2}
      names = inv ? {l.to, l.from} : {l.from, l.to}
      sides = length == 1 ? {:right, :left} : {:down, :up}
      a, b = {0, 1}.map { |k| texts[k].try { |t| Qualifier.new(t, l.line_number, m, sides[k], names[k]) } }
      {a, b}
    end

    # Each class with qualifiers is widened for them (14 S19).
    private def self.widen(boxes : Array(Box), quals : Array({Qualifier?, Qualifier?})) : Nil
      all = quals.flat_map(&.to_a).compact
      boxes.each do |b|
        mine = all.select(&.entity.==(b.entity.name))
        up, down = {:up, :down}.map { |s| mine.select(&.side.==(s)).sum(&.width) }
        b.widen({up, down}.max * 1.3) unless mine.empty?
      end
    end

    # The qualifiers placed at their ends of dot's paths, then those below and above each
    # class spread apart (`SvekResult.computeKal`, `SvekNode.fixOverlap`): returns how far
    # each link's path start moves sideways with its tail's qualifier (`Kal.moveX`).
    private def self.place(g : Graph, quals : Array({Qualifier?, Qualifier?}), paths : Array(Array(Point))) : Array(Float64)
      quals.each_with_index do |(t, hd), j|
        t.try &.place(paths[j].first)
        hd.try &.place(paths[j].last)
      end
      slide = quals.map { 0.0 }
      g.entities.each do |e|
        {:down, :up}.each do |side|
          list = [] of {Qualifier, Int32, Bool}
          quals.each_with_index do |(t, hd), j|
            list << {t, j, true} if t && t.entity == e.name && t.side == side
            list << {hd, j, false} if hd && hd.entity == e.name && hd.side == side
          end
          moved = Qualifier.fix_overlaps(list.map(&.[0]))
          list.each_with_index do |(q, j, tail), i|
            next if moved[i] == 0
            q.x += moved[i]
            slide[j] += moved[i] if tail
          end
        end
      end
      slide
    end

    # Where a link's texts go, the tail's then the head's: each end's cardinality, or its
    # role where it has none, where dot and the collision put it, and a role beside a
    # cardinality placed by `Ends.role_at` against the link's two classes (`pair`, x1,
    # y1, x2, y2), the cardinality and the path.
    private def self.marks(t : Ends::Placed?, hd : Ends::Placed?, cards : {EndText?, EndText?}, roles : {EndText?, EndText?},
                           path : Array(Point), pair : Array(Ends::Rect)) : Array(Ends::Placed)
      # An invisible link has no path, and no texts at its ends (14 S24).
      return [] of Ends::Placed if path.empty?
      placed = [] of Ends::Placed
      samples = nil.as(Array(Point)?)
      [{t, cards[0], roles[0], path.first, path.last}, {hd, cards[1], roles[1], path.last, path.first}].each do |(pl, card, role, this_end, other_end)|
        pl || next
        placed << pl
        next unless card && role
        s = samples ||= Ends.samples(path)
        placed << {role, Ends.role_at(card, role, pl[1], this_end, other_end, s, pair)}
      end
      placed
    end

    # A label's visibility icon, unfilled (14 S17), or nothing.
    private def self.label_icon(lb : Label, x : Float64, y : Float64) : Array(Render::DL::Prim)
      prims = [] of Render::DL::Prim
      lb.visibility.try { |v| Box.icon(prims, v, false, *lb.icon_at(x, y)) }
      prims
    end

    # The order Svek hands its links to dot in, as a description diagram's (12 S23):
    # each link joins the end of the run of links already placed between the same two
    # classes, in either direction; a link with no such partner goes last.
    def self.svek_order(links : Array(Link)) : Array(Link)
      ordered = [] of Link
      links.each do |l|
        same = ->(o : Link) { (o.from == l.from && o.to == l.to) || (o.from == l.to && o.to == l.from) }
        if i = ordered.index { |o| same.call(o) }
          while i < ordered.size && same.call(ordered[i])
            i += 1
          end
          ordered.insert(i, l)
        else
          ordered << l
        end
      end
      ordered
    end

    # The invisible edges Svek adds to arrange unlinked classes, as a description
    # diagram's (12 S14; c2-four, c6-w82): in each package, from the top down in id order,
    # then at the top level, 3 or more of its own classes no link touches, in id order,
    # fill rows of ceil(sqrt n), each row a chain of `minlen=0` edges and each row's first
    # joined to the row before's first by a `minlen=1` edge, ahead of its chain.
    private def self.grid(g : Graph, links : Array(Link), ids : Hash(String, Int32), group_ids : Hash(String, Int32),
                          first_id : Int32) : Array(Description::Dot::Edge)
      linked = Set(String).new
      links.each { |l| linked << l.from << l.to }
      out = [] of Description::Dot::Edge
      next_id = first_id
      places = g.groups.sort_by { |k| group_ids[k.key] }.map(&.key.as(String?)) + [nil.as(String?)]
      places.each do |place|
        free = g.entities.select { |e| e.group == place && !linked.includes?(e.name) }.map { |e| ids[e.name] }.sort!
        next if free.size < 3
        rows = free.each_slice(Math.sqrt(free.size).ceil.to_i).to_a
        rows.each_with_index do |row, r|
          if r > 0
            out << Description::Dot::Edge.new(rows[r - 1][0], row[0], next_id, nil, nil, 1, invis: true)
            next_id += 4
          end
          row.each_cons_pair do |a, b|
            out << Description::Dot::Edge.new(a, b, next_id, nil, nil, 0, invis: true)
            next_id += 4
          end
        end
      end
      out
    end

    # The path's direction for a label's glyph (`GuideLine`): from its start to its end,
    # or back for a `<`, in `TextBlockArrow2`'s angle, 0 down and pi/2 right.
    private def self.angle(ps : Array(Point), forward : Bool) : Float64
      a, b = ps.first, ps.last
      vx, vy = forward ? {b[0] - a[0], b[1] - a[1]} : {a[0] - b[0], a[1] - b[1]}
      Math.atan2(vx, vy)
    end

    # The path's end tangent, unit length: from its last control point to its end.
    private def self.tangent(ps : Array(Point)) : Point
      e = ps[-1]
      c = ps[-2][0] == e[0] && ps[-2][1] == e[1] ? ps[-3] : ps[-2]
      vx, vy = e[0] - c[0], e[1] - c[1]
      len = Math.sqrt(vx * vx + vy * vy)
      raise Render::Refused.new("a Graphviz path with no direction at its end") if len == 0
      {vx / len, vy / len}
    end

    private def self.stroke(l : Link, width : Float64? = nil) : Render::DL::Stroke
      Render::DL::Stroke.new(l.colour, width || l.width)
    end

    # The shapes at each end of a link's path: its start's decoration, then its end's
    # (formal-spec 14 S5), each with its tip on the path's end, turned along it, and moved
    # past that end's qualifier by `shifts` (14 S19; `getExtremitySimplier`).
    private def self.decorations(ps : Array(Point), ends : {String, String}, l : Link, shifts : {Point, Point} = { {0.0, 0.0}, {0.0, 0.0} }) : Array(Render::DL::Prim)
      out = [] of Render::DL::Prim
      start, stop = ends
      out.concat(decoration(start, ps.reverse, l, shifts[0])) unless start.empty?
      out.concat(decoration(stop, ps, l, shifts[1])) unless stop.empty?
      out
    end

    private def self.decoration(d : String, ps : Array(Point), l : Link, shift : Point = {0.0, 0.0}) : Array(Render::DL::Prim)
      tip = {ps[-1][0] + shift[0], ps[-1][1] + shift[1]}
      c, s = tangent(ps)
      at = ->(back : Float64, side : Float64) { {tip[0] - back * c + side * s, tip[1] - back * s - side * c} }
      line = stroke(l)
      case d
      when "<|", "|>", "^"
        [Render::DL::Poly.new([tip, at.call(18.0, 6.0), at.call(18.0, -6.0), tip], Render::DL::Paint.new(fill: "none", stroke: line)).as(Render::DL::Prim)]
      when "*", "o"
        fill = d == "*" ? l.colour : "none"
        [Render::DL::Poly.new([tip, at.call(6.0, 4.0), at.call(12.0, 0.0), at.call(6.0, -4.0), tip], Render::DL::Paint.new(fill: fill, stroke: line)).as(Render::DL::Prim)]
      when "<", ">"
        t, wa, n, wb = State::Draw.head_at(tip, c, s)
        [Render::DL::Poly.new([t, wa, n, wb, t], Render::DL::Paint.new(fill: l.colour, stroke: line)).as(Render::DL::Prim)]
      when "x"
        segs = [{'M', at.call(5.0, 4.0)}, {'L', at.call(13.0, -4.0)}, {'M', at.call(5.0, -4.0)}, {'L', at.call(13.0, 4.0)}].map do |(op, p)|
          Render::DL::Segment.new(op, [p[0], p[1]])
        end
        [Render::DL::Path.new(segs, Render::DL::Paint.new(fill: "none", stroke: line)).as(Render::DL::Prim)]
      when "}", "{"
        base = at.call(8.0, 0.0)
        [at.call(0.0, 8.0), at.call(0.0, -8.0), tip].map do |p|
          Render::DL::Line.new(base[0], base[1], p[0], p[1], Render::DL::Paint.new(stroke: line)).as(Render::DL::Prim)
        end
      when "+"
        ctr = at.call(8.0, 0.0)
        a, b, e, f = at.call(16.0, 0.0), tip, at.call(8.0, 8.0), at.call(8.0, -8.0)
        [Render::DL::Ellipse.new(ctr[0], ctr[1], 8.0, 8.0, Render::DL::Paint.new(fill: "#FFFFFF", stroke: line)).as(Render::DL::Prim),
         Render::DL::Line.new(a[0], a[1], b[0], b[1], Render::DL::Paint.new(stroke: line)),
         Render::DL::Line.new(e[0], e[1], f[0], f[1], Render::DL::Paint.new(stroke: line))]
      when "#"
        [Render::DL::Rect.new(tip[0] - 5, tip[1] - 5, 10.0, 10.0, Render::DL::Paint.new(fill: "#FFFFFF", stroke: stroke(l, 1.5))).as(Render::DL::Prim)]
      else
        raise Render::Refused.new("a link decoration #{d}", l.line_number)
      end
    end

    # A drawn link: its path, pulled back at each end by that end's decoration, then the
    # decorations, start first.
    private def self.draw_link(items : Array(Render::DL::Prim), l : Link, ps : Array(Point), ends : {String, String},
                               shifts : {Point, Point} = { {0.0, 0.0}, {0.0, 0.0} }, slide : Float64 = 0.0) : Nil
      cut = drawn(ps, ends, shifts, slide)
      segs = [Render::DL::Segment.new('M', [cut[0][0], cut[0][1]])]
      cut[1..].each_slice(3) do |k|
        raise Render::Refused.new("a Graphviz path that is not cubic", l.line_number) unless k.size == 3
        segs << Render::DL::Segment.new('C', k.flat_map { |(x, y)| [x, y] })
      end
      items << Render::DL::Path.new(segs, Render::DL::Paint.new(fill: "none", stroke: Render::DL::Stroke.new(l.colour, l.width, l.dash)))
      items.concat(decorations(ps, ends, l, shifts))
    end

    # The path as drawn (14 S5, S19). With no qualifier, pulled back at each end by its
    # decoration. A decorated end with a qualifier moves by the qualifier's shift and the
    # decoration's length back along the path, together (`getExtremitySimplier`); an
    # undecorated end does not move. Then the start slides sideways with its qualifier
    # (`Kal.moveX`). A start moved at least its first curve's chord drops that curve, as
    # `pulled` does; an end never drops one.
    def self.drawn(ps : Array(Point), ends : {String, String}, shifts : {Point, Point}, slide : Float64) : Array(Point)
      start, stop = ends
      plain = shifts == { {0.0, 0.0}, {0.0, 0.0} } && slide == 0
      return State::Draw.pulled(ps, PULL[start]? || 0.0, PULL[stop]? || 0.0) if plain
      moved = ps.dup
      unless stop.empty?
        c, s = tangent(ps)
        len = PULL[stop]? || 0.0
        {-2, -1}.each { |i| moved[i] = {moved[i][0] + shifts[1][0] - len * c, moved[i][1] + shifts[1][1] - len * s} }
      end
      unless start.empty?
        c0, s0 = tangent(ps.reverse)
        len = PULL[start]? || 0.0
        moved = move_start(moved, shifts[0][0] - len * c0, shifts[0][1] - len * s0)
      end
      slide == 0 ? moved : move_start(moved, slide, 0.0)
    end

    # `DotPath.moveStartPoint`.
    private def self.move_start(ps : Array(Point), dx : Float64, dy : Float64) : Array(Point)
      moved = ps
      if moved.size > 4 && Math.hypot(dx, dy) >= Math.hypot(moved[3][0] - moved[0][0], moved[3][1] - moved[0][1])
        dx -= moved[3][0] - moved[0][0]
        dy -= moved[3][1] - moved[0][1]
        moved = moved[3..]
      end
      moved = moved.dup
      {0, 1}.each { |i| moved[i] = {moved[i][0] + dx, moved[i][1] + dy} }
      moved
    end

    # What a decoration adds to the drawing's extent (`LimitFinder`): a polygon its
    # points 10 wider each way (`HACK_X_FOR_POLYGON`), any other shape its own box.
    private def self.prim_extent(p : Render::DL::Prim) : Array({Float64, Float64, Float64, Float64})
      case p
      when Render::DL::Poly    then p.points.map { |(x, y)| {x - 10, y, x + 10, y} }
      when Render::DL::Ellipse then [{p.cx - p.rx, p.cy - p.ry, p.cx + p.rx, p.cy + p.ry}]
      when Render::DL::Rect    then [{p.x, p.y, p.x + p.w, p.y + p.h}]
      when Render::DL::Line    then [{ {p.x1, p.x2}.min, {p.y1, p.y2}.min, {p.x1, p.x2}.max, {p.y1, p.y2}.max }]
      when Render::DL::Path    then p.segments.flat_map { |sg| sg.args.each_slice(2).map { |(x, y)| {x, y, x, y} }.to_a }
      else                          [] of {Float64, Float64, Float64, Float64}
      end
    end
  end
end
