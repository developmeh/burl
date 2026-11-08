module PlantUML::Description
  # What the description subset paints, read from the skinparams C4 writes
  # (formal-spec 12 S6). Every key C4_Context writes is known (`KNOWN`).
  # The ones that reach a drawn element are read, and a value this does
  # not draw is refused by name. A key outside `KNOWN` is refused too,
  # rather than drawn as if absent.
  class Style
    ELEMENTS = %w(actor database queue participant person sequencebox package rectangle)
    PROPS    = %w(backgroundcolor bordercolor borderstyle fontcolor stereotypefontcolor stereotypefontsize
      roundcorner diagonalcorner fontstyle style)
    ROOT = %w(arrowcolor arrowfontcolor arrowfontsize defaulttextalignment legendbackgroundcolor legendbordercolor
      legendfontcolor maxmessagesize wrapwidth)
    KNOWN = /\A(?:(?:#{ELEMENTS.join('|')})(?:#{PROPS.join('|')})|#{ROOT.join('|')})(?:<<[^<>]*>>)?\z/

    # A rectangle's border width, which C4 does not set: 1.2026.8's
    # default for a description rectangle (12 T1).
    BORDER = 0.5

    getter stereotype_size : Float64
    getter wrap_width : Float64
    getter arrow : String
    getter arrow_font : String
    getter arrow_size : Float64

    def initialize(@d : Diagram)
      skinparams.each do |el|
        raise Render::Refused.new("skinparam #{el.key} in a description diagram", el.line_number) unless KNOWN.matches?(el.normalized_key)
      end
      if (a = last("defaulttextalignment")) && a.value.strip.downcase != "center"
        raise Render::Refused.new("skinparam defaultTextAlignment #{a.value.strip} in a description diagram", a.line_number)
      end
      ww = last("wrapwidth") || raise Render::Refused.new("a description diagram with no wrapWidth")
      @wrap_width = number(ww)
      @stereotype_size = number(last("rectanglestereotypefontsize") || raise Render::Refused.new("a description diagram with no rectangle StereotypeFontSize"))
      @arrow = colour("arrowcolor")
      @arrow_font = colour("arrowfontcolor")
      @arrow_size = number(last("arrowfontsize") || raise Render::Refused.new("a description diagram with no arrow FontSize"))
    end

    private def skinparams : Array(Skinparam)
      @d.elements.compact_map(&.as?(Skinparam))
    end

    # The last write of `key`, unqualified, or qualified by `stereo`
    # (normalized as `Render::Skin.labels` does), the qualified one first.
    def last(key : String, stereo : String? = nil) : Skinparam?
      ps = skinparams
      if stereo
        label = Render::Skin.labels(stereo).first
        ps.reverse_each { |el| return el if el.normalized_key == "#{key}<<#{label}>>" }
      end
      ps.reverse_each { |el| return el if el.normalized_key == key }
      nil
    end

    private def number(el : Skinparam) : Float64
      n = el.value.strip.to_f?
      raise Render::Refused.new("skinparam #{el.key} #{el.value.strip}", el.line_number) unless n && n > 0
      n
    end

    private def colour(key : String, stereo : String? = nil) : String
      el = last(key, stereo) || raise Render::Refused.new("a description diagram with no skinparam #{key}#{stereo ? "<<#{stereo}>>" : ""}")
      Render::Colour.parse(el.value, "skinparam #{el.key}", el.line_number)
    end

    # A description rectangle's corner radius when no `RoundCorner` reaches
    # it: 1.2026.8 draws `rx="2.5" ry="2.5"` (12 T6, `rect-default-corner`).
    # C4 writes `RoundCorner 0` for each kind it styles, which draws square.
    DEFAULT_CORNER = 2.5

    # A rectangle's paints under its stereotype: fill, border, its label's
    # color, its stereotype line's, and its corner radius (nil for square).
    # A `RoundCorner` other than 0, a diagonal corner, a border style or a
    # font style is not drawn.
    def rectangle(stereo : String, at : Int32) : {String, String, String, String, Float64?}
      {"roundcorner", "diagonalcorner"}.each do |k|
        if (el = last("rectangle#{k}", stereo)) && el.value.strip != "0"
          raise Render::Refused.new("skinparam #{el.key} #{el.value.strip}", el.line_number)
        end
      end
      corner = last("rectangleroundcorner", stereo) ? nil : DEFAULT_CORNER
      {"borderstyle", "fontstyle"}.each do |k|
        last("rectangle#{k}", stereo).try { |el| raise Render::Refused.new("skinparam #{el.key} on a drawn rectangle", el.line_number) }
      end
      {colour("rectanglebackgroundcolor", stereo), colour("rectanglebordercolor", stereo),
       colour("rectanglefontcolor", stereo), colour("rectanglestereotypefontcolor", stereo), corner}
    end
  end

  class Style
    # A boundary's frame: 1 wide, and `BorderStyle dashed` drawn 7 on, 7
    # off (12 S13; c4-bound-*, 2026-11-08).
    BOUNDARY_BORDER = 1.0
    DASHED          = [7.0, 7.0]

    # The last write of `key` qualified by the first of `stereos` that has
    # one (`system_boundary` before `boundary`), or unqualified.
    def first(key : String, stereos : Array(String)) : Skinparam?
      stereos.each do |s|
        label = Render::Skin.labels(s).first
        skinparams.reverse_each { |el| return el if el.normalized_key == "#{key}<<#{label}>>" }
      end
      last(key)
    end

    # A boundary's paints: its border, its title's color, its stereotype's
    # size, its dash, and its corner radius (nil for square; with no
    # `RoundCorner`, `DEFAULT_CORNER`, as on a plain `Boundary`). C4 writes `BackgroundColor transparent`,
    # `BorderStyle dashed` and no `RoundCorner` other than 0 for each
    # boundary kind; any other value is refused by name.
    def boundary(stereos : Array(String)) : {String, String, Float64, Array(Float64)?, Float64?}
      if (bg = first("rectanglebackgroundcolor", stereos)) && bg.value.strip.downcase != "transparent"
        raise Render::Refused.new("skinparam #{bg.key} #{bg.value.strip} on a boundary", bg.line_number)
      end
      {"roundcorner", "diagonalcorner"}.each do |k|
        if (el = first("rectangle#{k}", stereos)) && el.value.strip != "0"
          raise Render::Refused.new("skinparam #{el.key} #{el.value.strip} on a boundary", el.line_number)
        end
      end
      first("rectanglefontstyle", stereos).try { |el| raise Render::Refused.new("skinparam #{el.key} on a boundary", el.line_number) }
      dash = nil
      if el = first("rectangleborderstyle", stereos)
        raise Render::Refused.new("skinparam #{el.key} #{el.value.strip} on a boundary", el.line_number) unless el.value.strip.downcase == "dashed"
        dash = DASHED
      end
      border = first("rectanglebordercolor", stereos) || raise Render::Refused.new("a boundary with no skinparam rectangle BorderColor")
      font = first("rectanglefontcolor", stereos) || raise Render::Refused.new("a boundary with no skinparam rectangle FontColor")
      size = first("rectanglestereotypefontsize", stereos) || raise Render::Refused.new("a boundary with no rectangle StereotypeFontSize")
      {Render::Colour.parse(border.value, "skinparam #{border.key}", border.line_number),
       Render::Colour.parse(font.value, "skinparam #{font.key}", font.line_number),
       number(size), dash, first("rectangleroundcorner", stereos) ? nil : DEFAULT_CORNER}
    end
  end

  # A boundary's title, as `ClusterHeader` sizes it (12 S13, read at
  # 149874a and measured on c4-bound-*): one line per stereotype, italic
  # at the stereotype's size, then the label's lines, bold, each in its own
  # size, never wrapped (a 608-wide title is one line: c4-bound-long);
  # the block is its widest line by the sum of its lines' heights.
  # Each run is at least 10 high (`TextMeasure::MIN_RUN_HEIGHT`), so a
  # stereotype at 6 counts 10. The stereotype lines are measured and, in
  # C4's transparent color, not drawn.
  class GroupTitle
    PLACE = "boundary's title"
    SIZE  = 14.0
    # Svek writes the title's table this much shorter than the block
    # (`ClusterDotString.java:124`).
    TABLE_SHORT = 5.0
    # How far below the frame's top the block starts (`ClusterDecoration`).
    TOP = 2.0

    getter lines : Array(Array(Render::Creole::Piece))
    getter stereo_height : Float64
    getter width : Float64
    getter height : Float64

    def initialize(group : Group, style : Style, stereo_size : Float64, @m : Render::TextMeasure, hide : Bool = false)
      stereos = hide ? [] of String : group.stereotypes
      widths = stereos.map { |s| @m.width("«#{s}»", stereo_size, italic: true) }
      @stereo_height = stereos.size * @m.line_height(stereo_size)
      EntityImage.check_separators(group.label, PLACE, group.line_number)
      @lines = group.label.split("\\n").map do |l|
        raise Render::Refused.new("an empty line in a #{PLACE}", group.line_number) if l.empty?
        # `System_Boundary(b, "")` writes `== ` and nothing after it: 1.2026.8
        # draws one bold blank (burl-support's b10), unmeasured here.
        raise Render::Refused.new("an empty boundary title", group.line_number) if l.matches?(/\A=+[ \t]*\z/)
        EntityImage.check_marks(l, PLACE, group.line_number)
        pieces = Render::Creole.pieces(l, SIZE, PLACE, group.line_number, headings: true, bold: true, escape: EntityImage::ESCAPE)
        pieces
      end
      @width = (widths + @lines.map { |ps| line_width(ps) }).max
      @height = @stereo_height + @lines.sum { |ps| Render::Creole.ascent(@m, ps) + Render::Creole.descent(@m, ps) }
    end

    def line_width(ps : Array(Render::Creole::Piece)) : Float64
      ps.sum { |p| Render::Creole.width(@m, p) }
    end

    def table_w : Int32
      @width.to_i
    end

    def table_h : Int32
      (@height - TABLE_SHORT).to_i
    end

    # The title's runs in a frame whose top-left is `x`, `y` and which is
    # `w` wide: each line centered on the frame.
    def runs(x : Float64, y : Float64, w : Float64) : Array(Render::TextRun)
      baseline, below = y + TOP + @stereo_height, 0.0
      @lines.flat_map do |ps|
        baseline += below + Render::Creole.ascent(@m, ps)
        below = Render::Creole.descent(@m, ps)
        Render::Creole.runs(ps, x + (w - line_width(ps)) / 2, baseline, below, @m)
      end
    end
  end

  # A link's label as Svek sizes it (12 S7): its creole lines wrapped to
  # `wrapWidth` and centered in a block, with 1 of margin on every side
  # (`TextBlockMarged`). dot is given the margined size, truncated.
  class LinkLabel
    MARGIN = 1.0
    PLACE  = "link's label"

    getter lines : Array(Array(Render::Creole::Piece))
    getter width : Float64
    getter height : Float64

    def initialize(link : Link, style : Style, @m : Render::TextMeasure)
      @lines = [] of Array(Render::Creole::Piece)
      EntityImage.check_separators(link.label, PLACE, link.line_number)
      link.label.split("\\n").each do |l|
        raise Render::Refused.new("an empty line in a link's label", link.line_number) if l.empty?
        EntityImage.check_marks(l, PLACE, link.line_number)
        pieces = Render::Creole.pieces(l, style.arrow_size, PLACE, link.line_number, escape: EntityImage::ESCAPE)
        @lines.concat(EntityImage.wrap(pieces, style.wrap_width, link.line_number, @m, PLACE))
      end
      @width = @lines.max_of { |ps| line_width(ps) } + 2 * MARGIN
      @height = @lines.sum { |ps| Render::Creole.ascent(@m, ps) + Render::Creole.descent(@m, ps) } + 2 * MARGIN
    end

    def line_width(ps : Array(Render::Creole::Piece)) : Float64
      ps.sum { |p| Render::Creole.width(@m, p) }
    end

    # The runs, for the margined block whose top-left is `x`, `y`.
    def runs(x : Float64, y : Float64) : Array(Render::TextRun)
      block = @width - 2 * MARGIN
      baseline, below = y + MARGIN, 0.0
      @lines.flat_map do |ps|
        baseline += below + Render::Creole.ascent(@m, ps)
        below = Render::Creole.descent(@m, ps)
        Render::Creole.runs(ps, x + MARGIN + (block - line_width(ps)) / 2, baseline, below, @m)
      end
    end
  end

  # The page (formal-spec 12 S8-S10): dot's placements flipped, shifted
  # so the drawing's least corner is at 6, 6, as `SvekResult` shifts it;
  # then each entity, and each link's path, arrowhead and label.
  module Draw
    # The arrowhead's length and half width (`ARROW_TRIANGLE`), the
    # length the path is pulled back by at its head.
    HEAD_LENGTH = 8.0
    HEAD_HALF   = 3.0
    # Where `SvekResult` moves the drawing's least corner.
    CORNER = 6.0
    # The page's margin right and below (`CucaDiagram.getDefaultMargins`:
    # 0, 5, 5, 0), and the legend block's round its rect (`document.legend`
    # Margin 12).
    DOC_MARGIN    =  5.0
    LEGEND_MARGIN = 12.0

    alias Point = {Float64, Float64}

    # Everything the page hands dot, and what it draws them with: the
    # entities' images, the links' labels and the boundaries' titles,
    # sized, and the graph they make. `Dot.text(plan.nodes, plan.edges,
    # plan.clusters)` is the `.dot` text. `order` is the color-id order:
    # each boundary (an index into `g.groups`) then its members, depth
    # first, then the top-level entities (an index into `g.entities`); the
    # page draws its boundaries, then its entities, in that order.
    record Plan, style : Style, images : Array(EntityImage), labels : Array(LinkLabel?),
      nodes : Array(Dot::Node), edges : Array(Dot::Edge), clusters : Array(Dot::Cluster),
      titles : Array(GroupTitle), order : Array({Symbol, Int32})

    def self.plan(g : Graph, m : Render::TextMeasure = SvekMeasure.new) : Plan
      raise Render::Refused.new("a description diagram of one element, which 1.2026.8 lays out without dot") if g.entities.size < 2
      raise Render::Refused.new("a description diagram with no link") if g.links.empty?
      style = Style.new(g.diagram)
      sprites = Render::Sprite.declared(g.diagram)
      images = g.entities.map { |e| EntityImage.of(e, style, sprites, m, g.hide_stereotype?) }
      titles = g.groups.map { |grp| GroupTitle.new(grp, style, style.boundary(grp.stereotypes)[2], m, g.hide_stereotype?) }

      # Color ids, depth first (`GraphvizImageBuilder.java:226-263`, read
      # at 149874a; 12 T13): each boundary takes 4, then its entities,
      # then its nested boundaries; the top-level entities come after
      # every boundary.
      ids = {} of String => Int32
      order = [] of {Symbol, Int32}
      next_id = Dot::FIRST_NODE
      visit = uninitialized Proc(Int32, Nil)
      visit = ->(k : Int32) do
        grp = g.groups[k]
        ids[grp.alias] = next_id
        next_id += Dot::CLUSTER_IDS
        order << {:group, k}
        g.entities.each_with_index do |e, i|
          next unless e.group == grp.alias
          ids[e.alias] = next_id
          next_id += 1
          order << {:entity, i}
        end
        g.groups.each_with_index { |c, j| visit.call(j) if c.parent == grp.alias }
        nil
      end
      g.groups.each_with_index { |grp, k| visit.call(k) if grp.parent.nil? }
      g.entities.each_with_index do |e, i|
        next if e.group
        ids[e.alias] = next_id
        next_id += 1
        order << {:entity, i}
      end

      nodes = g.entities.map_with_index do |e, i|
        Dot::Node.new(ids[e.alias], images[i].width, images[i].height, e.group.try { |a| ids[a] })
      end
      clusters = g.groups.map_with_index do |grp, k|
        Dot::Cluster.new(ids[grp.alias], grp.parent.try { |a| ids[a] }, titles[k].table_w, titles[k].table_h)
      end
      # `clusters` stays parallel to `g.groups`: siblings are in source
      # order, which is their id order, so `Dot.text` writes them as Svek
      # does.
      labels = g.links.map { |l| l.hidden ? nil : LinkLabel.new(l, style, m) }
      edges = g.links.map_with_index do |l, j|
        inv, length = arrow(l)
        from, to = inv ? {ids[l.to], ids[l.from]} : {ids[l.from], ids[l.to]}
        Dot::Edge.new(from, to, next_id + 4 * j, labels[j].try(&.width), labels[j].try(&.height), length - 1, inv)
      end
      separations(g, labels, edges)
      edges.concat(grid(g, ids, next_id + 4 * edges.size))
      Plan.new(style, images, labels, nodes, edges, clusters, titles, order)
    end

    # The invisible edges Svek adds to arrange a group's unlinked entities
    # (12 S14; burl-support's c4bound break, 2026-11-08, captures t4, u3 to
    # u6, p4, x1, x2): in each group, the top level and every boundary, its
    # entities that no link touches, 3 or more of them, in id order, fill
    # rows of ceil(sqrt n). Each row is a chain of `minlen=0` edges, and
    # each row's first entity joins the row before's first by a `minlen=1`
    # edge, ahead of its chain. They take ids after the links, 4 each. The
    # top level's come first, then each boundary's in id order (z1, z2).
    def self.grid(g : Graph, ids : Hash(String, Int32), first_id : Int32) : Array(Dot::Edge)
      linked = Set(String).new
      g.links.each { |l| linked << l.from << l.to }
      out = [] of Dot::Edge
      next_id = first_id
      add = ->(a : Int32, b : Int32, minlen : Int32) do
        out << Dot::Edge.new(a, b, next_id, nil, nil, minlen, invis: true)
        next_id += 4
        nil
      end
      groups = [nil.as(String?)] + g.groups.map(&.alias.as(String?))
      groups.each do |grp|
        free = g.entities.select { |e| e.group == grp && !linked.includes?(e.alias) }.map { |e| ids[e.alias] }.sort!
        next if free.size < 3
        rows = free.each_slice(Math.sqrt(free.size).ceil.to_i).to_a
        rows.each_with_index do |row, r|
          add.call(rows[r - 1][0], row[0], 1) if r > 0
          row.each_cons_pair { |a, b| add.call(a, b, 0) }
        end
      end
      out
    end

    # A link's arrow as Svek reads it (`CommandLinkElement.java:294-337`,
    # read at 149874a; 12 T15): whether it is inverted (`UP` and `LEFT`
    # swap its ends), and its length: 1 for `LEFT` and `RIGHT`, whatever
    # their dashes, otherwise its dashes. `minlen` is the length less 1.
    def self.arrow(l : Link) : {Bool, Int32}
      inv = l.direction == "UP" || l.direction == "LEFT"
      {inv, l.direction == "LEFT" || l.direction == "RIGHT" ? 1 : l.length}
    end

    # How far a label may reach before it could raise dot's separations
    # (`DotStringFactory.java:88-129`): a link of length 1 raises `nodesep`
    # from 35 by its label's width and its heads, beyond about 350 px; any
    # other link raises `ranksep` from 60 by its height. Neither is computed
    # here, so a label near either is refused. So is a second link between
    # two entities that Svek could move up to the first
    # (`CucaDiagramFileMakerSvek.java:98-114`): one with another link
    # between them, or either hidden. Two in a row draw as written
    # (`c4-cont-techn-empty`).
    NODESEP_ROOM = 300.0
    RANKSEP_ROOM = 500.0

    private def self.separations(g : Graph, labels : Array(LinkLabel?), edges : Array(Dot::Edge)) : Nil
      seen = Set({String, String}).new
      g.links.each_with_index do |l, j|
        pair = l.from < l.to ? {l.from, l.to} : {l.to, l.from}
        unless seen.add?(pair)
          prev = g.links[j - 1]
          same = (prev.from == l.from && prev.to == l.to) || (prev.from == l.to && prev.to == l.from)
          unless same
            raise Render::Refused.new("a second link between #{pair[0]} and #{pair[1]}, not next to the first", l.line_number)
          end
          if prev.hidden || l.hidden
            raise Render::Refused.new("a hidden link on the same pair as another link, #{pair[0]} and #{pair[1]}", l.line_number)
          end
        end
        lb = labels[j] || next
        if edges[j].minlen == 0 ? lb.width > NODESEP_ROOM : lb.height > RANKSEP_ROOM
          raise Render::Refused.new("a link's label large enough to widen dot's separation", l.line_number)
        end
      end
    end

    # Which ends of a link's dot path carry a head, {start, end}: an
    # inverted link's dot path runs from its `to` to its `from`, and keeps
    # each head on its entity (`Link.getInv`; 12 T15).
    def self.heads(l : Link, e : Dot::Edge) : {Bool, Bool}
      return {false, false} if l.hidden
      e.inverted ? {l.head_to, l.head_from} : {l.head_from, l.head_to}
    end

    def self.page(g : Graph, m : Render::TextMeasure = SvekMeasure.new, dot : String = Dot::PINNED) : Render::DL::Document
      pl = plan(g, m)
      nodes, edges, clusters = pl.nodes, pl.edges, pl.clusters
      placed = Dot.read(Dot.run(Dot.text(nodes, edges, clusters, g.left_to_right?), dot), nodes, edges, clusters)
      h = placed.height.to_f
      flip = ->(p : Point) { {p[0], p[1] + h} }
      # A boundary's frame: dot's cluster flipped, as top-left, width and
      # height (c4-bound-*).
      frames = clusters.map do |c|
        x0, y0, x1, y1 = placed.clusters[c.id]
        x, y = flip.call({x0, y0})
        {x, y, x1 - x0, y1 - y0}
      end
      links = edges.first(g.links.size)
      paths = links.map { |e| placed.paths[e.id].map { |p| flip.call(p) } }
      ends = g.links.map_with_index { |l, j| heads(l, edges[j]) }
      label_at = links.map { |e| e.label_w ? flip.call(placed.labels[e.id]) : {0.0, 0.0} }
      boxes = extent(pl, placed, flip, frames, paths, ends, label_at, m)
      dx = CORNER - boxes.min_of(&.[0])
      dy = CORNER - boxes.min_of(&.[1])
      # Svek's own size, unrounded (`SvekResult.calculateDimension`): the
      # extent's span, which starts at 6, plus 15.
      wr = wrap(g, m, boxes.max_of(&.[2]) + dx - CORNER + 15, boxes.max_of(&.[3]) + dy - CORNER + 15)
      dx, dy = dx + wr.sx, dy + wr.sy
      move = ->(p : Point) { {p[0] + dx, p[1] + dy} }

      items = [] of Render::DL::Prim
      paints = Render::Paints.new(Render::Skin.for(g.diagram))
      wr.title.each { |cd| Render::Draw.chrome(items, cd, paints) }
      # A legend above the drawing is written before it, one below after
      # the links (1.2026.8, `legend top`: burl-support's c4legend break).
      wr.legend.try { |ld| Render::Draw.legend(items, ld, paints) if ld.top? }
      # Every boundary, then every entity, each in color-id order, then the
      # links: 1.2026.8's order (c4-bound-nested, -deep, -siblings).
      draw_frames(items, g, pl, frames, move)
      draw_entities(items, g, pl, placed, flip, move)
      draw_links(items, g, pl, paths, ends, label_at, move)
      wr.legend.try { |ld| Render::Draw.legend(items, ld, paints) unless ld.top? }
      Render::DL::Document.new(wr.width, wr.height, items, kind: "DESCRIPTION")
    end

    # The drawing's extent, as `LimitFinder` takes it (12 S9): a rect from
    # 1 above and left of its corner to 1 short of its far one; a path by
    # all its points, a hidden link's too (`ensureVisible`); an arrowhead 10
    # wider each way (`HACK_X_FOR_POLYGON`); a label's text to 1 past its
    # end.
    private def self.extent(pl : Plan, placed : Dot::Placement, flip : Proc(Point, Point),
                            frames : Array({Float64, Float64, Float64, Float64}), paths : Array(Array(Point)),
                            ends : Array({Bool, Bool}), label_at : Array(Point), m : Render::TextMeasure) : Array({Float64, Float64, Float64, Float64})
      boxes = [] of {Float64, Float64, Float64, Float64}
      pl.nodes.each_with_index do |n, i|
        x, y = flip.call(placed.nodes[n.id])
        boxes << {x - 1, y - 1, x + pl.images[i].width - 1, y + pl.images[i].height - 1}
      end
      frames.each_with_index do |(x, y, w, fh), k|
        boxes << {x - 1, y - 1, x + w - 1, y + fh - 1}
        # A boundary's title counts as a link's label does: with its
        # stereotypes hidden it starts 2 below the frame and reaches 0.188
        # above its extent (c4-hide-stereo-boundary-top).
        pl.titles[k].runs(x, y, w).each do |t|
          boxes << {t.x, t.y - m.line_height(t.size) + 1.5, t.x + t.width + 1, t.y + 1.5}
        end
      end
      paths.each_with_index do |ps, j|
        ps.each { |(x, y)| boxes << {x, y, x, y} }
        at_start, at_end = ends[j]
        hs = [] of {Point, Point, Point}
        hs << head(ps.reverse) if at_start
        hs << head(ps) if at_end
        hs.each { |(tip, a, b)| [tip, a, b].each { |(x, y)| boxes << {x - 10, y, x + 10, y} } }
      end
      pl.labels.each_with_index do |lb, j|
        next unless lb
        lb.runs(*label_at[j]).each do |t|
          boxes << {t.x, t.y - m.line_height(t.size) + 1.5, t.x + t.width + 1, t.y + 1.5}
        end
      end
      boxes
    end

    # What the legend and the title add round Svek's drawing: how far it
    # moves, the page's size, and what they draw.
    record Wrapped, sx : Float64, sy : Float64, width : Int32, height : Int32,
      title : Array(Render::ChromeDraw), legend : Render::LegendDraw?

    # The legend, then the title, wrap the drawing, `total_w` by `total_h`
    # (`DiagramChromeFactory`; 12 S16, T17, read at 149874a and measured on
    # c4-legend-*, c4-title-*).
    def self.wrap(g : Graph, m : Render::TextMeasure, total_w : Float64, total_h : Float64) : Wrapped
      ctx = Render::Context.new(g.diagram, m, [] of Render::Column)
      chrome = Render::Chrome.of(ctx, 0)
      if chrome && (chrome.caption || chrome.header || chrome.footer)
        raise Render::Refused.new("a caption, header or footer in a description diagram")
      end
      sx = sy = 0.0
      legend = Render::LegendBox.of(ctx)
      legend_at = nil
      if legend
        raise Render::Refused.new("a legend that is not a table, in a description diagram", legend.line) unless legend.table
        # `TextBlockMarged(TextBlockBordered(table, padding 5), 12)`: the
        # rect, 1 more for the border, 12 round it; above or below the
        # drawing, which is centred over it.
        bw = legend.width + 1 + 2 * LEGEND_MARGIN
        bh = legend.height + 1 + 2 * LEGEND_MARGIN
        new_w = {total_w, bw}.max
        sx += (new_w - total_w) / 2
        lx = case legend.horizontal
             when PlantUML::LegendHorizontal::Left  then 0.0
             when PlantUML::LegendHorizontal::Right then new_w - bw
             else                                        (new_w - bw) / 2
             end
        if legend.top?
          legend_at = {lx + LEGEND_MARGIN, LEGEND_MARGIN}
          sy += bh
        else
          legend_at = {lx + LEGEND_MARGIN, total_h + LEGEND_MARGIN}
        end
        total_w, total_h = new_w, total_h + bh
      end
      title = [] of Render::ChromeDraw
      if chrome && (t = chrome.title)
        # Its block is its text and 21 (padding and margin 5, and 1),
        # centred above everything, with no margin of the page's own.
        new_w = {total_w, t.width}.max
        tx = (new_w - total_w) / 2
        sx += tx
        sy += t.height
        legend_at = legend_at.try { |(x, y)| {x + tx, y + t.height} }
        title = chrome.drawn(ctx, {"title" => {t.x_in(new_w), 0.0}})
        total_w, total_h = new_w, total_h + t.height
      end
      drawn = legend.try do |lb|
        x, y = legend_at.not_nil!
        Render::LegendDraw.new(Render::Rect.new(x, y, lb.width, lb.height), [] of Render::TextRun, lb.top?, lb.line,
          lb.table.not_nil!.drawn(x + Render::LegendBox::PAD, y + Render::LegendBox::PAD, m))
      end
      # The page: 5 right and below (`CucaDiagram.getDefaultMargins`), and
      # `SvgGraphics.ensureVisible`'s `(int)(x + 1)`.
      Wrapped.new(sx, sy, (total_w + DOC_MARGIN + 1).to_i, (total_h + DOC_MARGIN + 1).to_i, title, drawn)
    end

    private def self.draw_frames(items : Array(Render::DL::Prim), g : Graph, pl : Plan,
                                 frames : Array({Float64, Float64, Float64, Float64}), move : Proc(Point, Point)) : Nil
      pl.order.each do |(kind, i)|
        next unless kind == :group
        grp = g.groups[i]
        fx, fy = move.call({frames[i][0], frames[i][1]})
        border, font, _, dash, corner = pl.style.boundary(grp.stereotypes)
        items << Render::DL::Rect.new(fx, fy, frames[i][2], frames[i][3],
          Render::DL::Paint.new(fill: "none", stroke: Render::DL::Stroke.new(border, Style::BOUNDARY_BORDER, dash)), corner, corner)
        pl.titles[i].runs(fx, fy, frames[i][2]).each { |t| Render::Draw.text(items, t, fill: font) }
      end
    end

    private def self.draw_entities(items : Array(Render::DL::Prim), g : Graph, pl : Plan, placed : Dot::Placement,
                                   flip : Proc(Point, Point), move : Proc(Point, Point)) : Nil
      pl.order.each do |(kind, i)|
        next unless kind == :entity
        e = g.entities[i]
        image = pl.images[i]
        x, y = move.call(flip.call(placed.nodes[pl.nodes[i].id]))
        fill, border, font, stereo_font, corner = pl.style.rectangle(e.stereotype, e.line_number)
        items << Render::DL::Rect.new(x, y, image.width, image.height,
          Render::DL::Paint.new(fill: fill, stroke: Render::DL::Stroke.new(border, Style::BORDER)), corner, corner)
        image.runs(x, y).each_with_index do |t, k|
          if name = t.sprite
            items << Render::Sprite.prim(name, t.x, t.y, t.size, Render::DL::Colour.new(fill), Render::DL::Colour.new(font), t.scale)
          else
            Render::Draw.text(items, t, fill: k == 0 && image.lines.first.stereotype ? stereo_font : font)
          end
        end
      end
    end

    private def self.draw_links(items : Array(Render::DL::Prim), g : Graph, pl : Plan, paths : Array(Array(Point)),
                                ends : Array({Bool, Bool}), label_at : Array(Point), move : Proc(Point, Point)) : Nil
      style = pl.style
      g.links.each_with_index do |l, j|
        next if l.hidden
        ps = paths[j].map { |p| move.call(p) }
        at_start, at_end = ends[j]
        # A head at the start is the end's rule on the reversed path: the
        # start and its control point move 8 forward (r2, r5, r6).
        if at_start
          if ps.size >= 4 && Math.hypot(ps[3][0] - ps[0][0], ps[3][1] - ps[0][1]) <= HEAD_LENGTH
            raise Render::Refused.new("a Graphviz path whose first piece is no longer than its arrowhead", l.line_number)
          end
        end
        drawn = [] of {Point, Point, Point}
        trimmed = ps
        if at_start
          drawn << head(trimmed.reverse)
          trimmed = trim(trimmed.reverse).reverse
        end
        if at_end
          drawn << head(ps)
          trimmed = trim(trimmed)
        end
        segs = [Render::DL::Segment.new('M', [trimmed[0][0], trimmed[0][1]])]
        trimmed[1..].each_slice(3) do |c|
          raise Render::Refused.new("a Graphviz path that is not cubic", l.line_number) unless c.size == 3
          segs << Render::DL::Segment.new('C', c.flat_map { |(x, y)| [x, y] })
        end
        line = Render::DL::Stroke.new(style.arrow, 1.0)
        items << Render::DL::Path.new(segs, Render::DL::Paint.new(fill: "none", stroke: line))
        drawn.each { |(tip, a, b)| items << Render::DL::Poly.new([tip, a, b, tip], Render::DL::Paint.new(fill: style.arrow, stroke: line)) }
        lx, ly = move.call(label_at[j])
        pl.labels[j].try &.runs(lx, ly).each { |t| Render::Draw.text(items, t, fill: style.arrow_font) }
      end
    end

    # The path's end tangent, unit length: from its last control point to
    # its end (the one before, if those two meet).
    private def self.tangent(ps : Array(Point)) : Point
      e = ps[-1]
      c = ps[-2][0] == e[0] && ps[-2][1] == e[1] ? ps[-3] : ps[-2]
      vx, vy = e[0] - c[0], e[1] - c[1]
      len = Math.sqrt(vx * vx + vy * vy)
      raise Render::Refused.new("a Graphviz path with no direction at its end") if len == 0
      {vx / len, vy / len}
    end

    # The arrowhead at the path's end (`ARROW_TRIANGLE`): its tip on the
    # end, its back `HEAD_LENGTH` along the tangent, `HEAD_HALF` either
    # side.
    def self.head(ps : Array(Point)) : {Point, Point, Point}
      tip = ps[-1]
      c, s = tangent(ps)
      back = {tip[0] - HEAD_LENGTH * c, tip[1] - HEAD_LENGTH * s}
      {tip, {back[0] + HEAD_HALF * s, back[1] - HEAD_HALF * c}, {back[0] - HEAD_HALF * s, back[1] + HEAD_HALF * c}}
    end

    # The path pulled back `HEAD_LENGTH` at its head: its last control
    # point and its end both moved back along the end tangent (12 S8;
    # measured on c4-ctx1 to ctx7, every other point dot's).
    def self.trim(ps : Array(Point)) : Array(Point)
      c, s = tangent(ps)
      out = ps.dup
      {-2, -1}.each { |i| out[i] = {ps[i][0] - HEAD_LENGTH * c, ps[i][1] - HEAD_LENGTH * s} }
      out
    end
  end
end
