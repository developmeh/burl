module PlantUML::Description
  # What the description subset paints, read from the skinparams C4 writes
  # (formal-spec 12 S6). Every key C4_Context writes is known (`KNOWN`).
  # The ones that reach a drawn element are read, and a value this does
  # not draw is refused by name. A key outside `KNOWN` is refused too,
  # rather than drawn as if absent.
  class Style
    ELEMENTS = %w(actor database queue participant person sequencebox package rectangle)
    PROPS    = %w(backgroundcolor bordercolor borderstyle fontcolor stereotypefontcolor stereotypefontsize
      roundcorner diagonalcorner fontstyle style borderthickness)
    ROOT = %w(arrowcolor arrowfontcolor arrowfontsize defaulttextalignment legendbackgroundcolor legendbordercolor
      legendfontcolor maxmessagesize wrapwidth)
    # `arrowthickness` only under a tag: C4's `AddRelTag($lineThickness=…)`
    # writes `arrow<<t>> { thickness N }` (12 S19).
    KNOWN = /\A(?:(?:(?:#{ELEMENTS.join('|')})(?:#{PROPS.join('|')})|#{ROOT.join('|')})(?:<<[^<>]*>>)?|arrowthickness<<[^<>]*>>)\z/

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
        # `<<&>>` alone qualifies every stereotype to 1.2026.8, the untagged
        # ones too (burl-support's a6, a8; `Parser::WILDCARD`).
        if el.normalized_key =~ /<<\s*&\s*>>\z/
          raise Render::Refused.new("skinparam #{el.key}, whose <<&>> 1.2026.8 reads as every stereotype", el.line_number)
        end
      end
      if (a = last("defaulttextalignment")) && a.value.strip.downcase != "center"
        raise Render::Refused.new("skinparam defaultTextAlignment #{a.value.strip} in a description diagram", a.line_number)
      end
      ww = last("wrapwidth") || raise Render::Refused.new("a description diagram with no wrapWidth")
      @wrap_width = number(ww)
      @stereotype_size = number(last("rectanglestereotypefontsize") || raise Render::Refused.new("a description diagram with no rectangle StereotypeFontSize"))
      # A person's stereotype line is measured at the rectangle's size, which
      # C4 writes equal (12 each).
      {"personstereotypefontsize", "actorstereotypefontsize"}.each do |k|
        if (p = last(k)) && number(p) != @stereotype_size
          raise Render::Refused.new("skinparam #{p.key} #{p.value.strip}, not the rectangle's", p.line_number)
        end
      end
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
    # `element` is the entity's shape, whose skinparams C4 writes as it
    # writes a rectangle's (`database<<container>>`, `queue<<system>>`).
    def rectangle(stereo : String, at : Int32, element : String = "rectangle") : {String, String, String, String, Float64?}
      p = paint([stereo], element)
      if p.diagonal || p.dash || p.width != BORDER
        raise Render::Refused.new("a diagonal corner, a border style or a border thickness on a drawn #{element}", at)
      end
      {p.fill, p.border, p.font, p.stereo_font, p.corner}
    end

    # An element's paints (12 S6, S19): `fill`, `border`, its label's
    # `font`, its stereotype lines' `stereo_font`, its `corner` radius (nil
    # for square), its `diagonal` cut (an octagon, C4's `EightSidedShape`),
    # its border's `dash` and `width`.
    record Paint, fill : String, border : String, font : String, stereo_font : String, corner : Float64?,
      diagonal : Float64?, dash : Array(Float64)?, width : Float64

    # The paints of an element whose stereotypes are `stereos`, the tags
    # `$tags` writes and then the kind. Each key is the last write qualified
    # by any of them, else the unqualified one (`Style#first`): with x's tag
    # written before y's, `<<x>><<y>>` and `<<y>><<x>>` both take y's fill,
    # and the kind's border when no tag sets one (1.2026.10, plan 1354 M8,
    # 2026-11-17). `RoundCorner N` draws corners of
    # radius N / 2, `DiagonalCorner N` cuts each corner N along both sides,
    # and `BorderStyle dashed` dashes the border 7,7. A diagonal and a round
    # corner together, a diagonal on a database or a queue, any other border
    # style, and a font style are not drawn.
    def paint(stereos : Array(String), element : String = "rectangle") : Paint
      round = first("#{element}roundcorner", stereos).try { |el| corner_size(el) }
      diagonal = first("#{element}diagonalcorner", stereos).try { |el| corner_size(el) }
      if diagonal && diagonal > 0 && round && round > 0
        raise Render::Refused.new("a round and a diagonal corner on one #{element}")
      end
      if diagonal && diagonal > 0 && element != "rectangle"
        raise Render::Refused.new("skinparam #{element}DiagonalCorner on a drawn #{element}")
      end
      corner = round.nil? ? DEFAULT_CORNER : (round > 0 ? round / 2 : nil)
      first("#{element}fontstyle", stereos).try do |el|
        raise Render::Refused.new("skinparam #{el.key} #{el.value.strip} on a drawn #{element}", el.line_number) unless plain_value?(el)
      end
      # A stereotype's own StereotypeFontSize: 1.2026.8 draws the lines at it
      # and grows the box (burl-support's s1, s2), and this measures every
      # element's at the one size. Refused unless it is that size.
      if (sfs = first("#{element}stereotypefontsize", stereos)) && Style.qualifier(sfs, "#{element}stereotypefontsize") &&
         number(sfs) != @stereotype_size
        raise Render::Refused.new("skinparam #{sfs.key} #{sfs.value.strip} on a drawn #{element}", sfs.line_number)
      end
      dash = nil
      if el = first("#{element}borderstyle", stereos)
        raise Render::Refused.new("skinparam #{el.key} #{el.value.strip} on a drawn #{element}", el.line_number) unless el.value.strip.downcase == "dashed"
        dash = DASHED
      end
      width = first("#{element}borderthickness", stereos).try { |thick| number(thick) } || BORDER
      late_font_colour(element, stereos)
      Paint.new(first_colour("#{element}backgroundcolor", stereos), first_colour("#{element}bordercolor", stereos),
        first_colour("#{element}fontcolor", stereos), first_colour("#{element}stereotypefontcolor", stereos),
        corner, diagonal.try { |d| d > 0 ? d : nil }, dash, width)
    end

    # A qualified FontColor written after the StereotypeFontColor that draws
    # the stereotype lines, in another colour: 1.2026.8 then draws the lines
    # in the FontColor (burl-support-3's q01, q02 on master; q06 with a tag).
    # With the StereotypeFontColor written last (q04), or an unqualified
    # FontColor (q05), it does not, and this draws both. How the two
    # combine across different stereotypes is unmeasured, so the case is
    # refused rather than drawn. C4 writes both keys in one block with the
    # same colour, which this leaves alone.
    private def late_font_colour(element : String, stereos : Array(String)) : Nil
      fc = first("#{element}fontcolor", stereos) || return
      sfc = first("#{element}stereotypefontcolor", stereos) || return
      return unless Style.qualifier(fc, "#{element}fontcolor")
      ps = skinparams
      return unless (ps.index(&.same?(fc)) || -1) > (ps.index(&.same?(sfc)) || -1)
      return if Render::Colour.parse(fc.value, "skinparam #{fc.key}", fc.line_number) ==
                  Render::Colour.parse(sfc.value, "skinparam #{sfc.key}", sfc.line_number)
      raise Render::Refused.new("skinparam #{fc.key} #{fc.value.strip} after the stereotype's StereotypeFontColor, " \
                                "which 1.2026.8 then draws the stereotype in", fc.line_number)
    end

    # A link's paints under its tags (12 S19): its path's and head's
    # colour, its label's colour, its path's dash, and the width of both
    # its path and its head. `arrow<<t>>Color` is read as a sequence
    # message's tag is (`Render::ArrowTag`, 07 T146), each part from the
    # last key, over all its tags, that sets it. Unlike a sequence message's head, which stays
    # 1 wide (07 T146), a description link's head takes `line.bold`'s 2
    # and `thickness`'s N, as its path does (r-bold, r-thick, 2026-11-08):
    # the two diagrams draw a tagged arrow differently, and neither is the
    # other's bug. `line.bold` and a `thickness` together are unmeasured.
    record LinkPaint, colour : String, text : String, dash : Array(Float64)?, width : Float64

    def link(l : Link) : LinkPaint
      # A tag with a `&` matches no key (`first`).
      tags = l.tags.reject(&.includes?('&'))
      return LinkPaint.new(@arrow, @arrow_font, nil, 1.0) if tags.empty?
      tag = Render::ArrowTag.for(@d, tags.map { |t| "<<#{t}>>" }.join, @d.elements.size)
      thick = first("arrowthickness", tags).try { |el| el.normalized_key == "arrowthickness" ? nil : number(el) }
      bold = tag.try(&.bold) || false
      raise Render::Refused.new("a link's tag with both line.bold and a thickness", l.line_number) if bold && thick
      LinkPaint.new(tag.try(&.colour) || @arrow, tag.try(&.text) || @arrow_font, tag.try(&.dash),
        bold ? 2.0 : (thick || 1.0))
    end

    # Whether `FontStyle normal` reaches an element or a group whose
    # stereotypes are `stereos`, as C4 writes it for `rectangle<<node>>`
    # (12 S25). 1.2026.8 then draws the stereotype lines upright, where they
    # are otherwise italic, and a group's title lines regular, where they are
    # otherwise bold; a heading stays bold (k1 to k3, 2026-11-08: with
    # `FontStyle italic`, every line is italic). Any other value is refused
    # where it is read.
    def plain?(stereos : Array(String), element : String = "rectangle") : Bool
      first("#{element}fontstyle", stereos).try { |el| plain_value?(el) } || false
    end

    private def plain_value?(el : Skinparam) : Bool
      el.value.strip.downcase == "normal"
    end

    private def corner_size(el : Skinparam) : Float64
      n = el.value.strip.to_f?
      raise Render::Refused.new("skinparam #{el.key} #{el.value.strip}", el.line_number) unless n && n >= 0
      n
    end

    private def first_colour(key : String, stereos : Array(String)) : String
      el = first(key, stereos) || raise Render::Refused.new("a description diagram with no skinparam #{key}<<#{stereos.last}>>")
      Render::Colour.parse(el.value, "skinparam #{el.key}", el.line_number)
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
      EntityImage.check_aligned_breaks(link.label, PLACE, link.line_number)
      EntityImage.check_escaped_breaks(link.label, PLACE, link.line_number)
      EntityImage.check_separators(link.label, PLACE, link.line_number)
      EntityImage.split_lines(link.label).each do |l|
        raise Render::Refused.new("an empty line in a link's label", link.line_number) if l.empty?
        EntityImage.check_marks(l, PLACE, link.line_number)
        pieces = Render::Creole.pieces(l, style.arrow_size, PLACE, link.line_number, escape: EntityImage::ESCAPE)
        # A plain link's line is not wrapped, as a plain component's is not:
        # no wrapWidth is set, and the jar draws it as one text (12 S32, S41).
        next @lines << pieces if link.plain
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
    # A plain link's head (12 S33): its length, its half width, and how
    # far back its notch is, which is what its path is pulled back by.
    PLAIN_LENGTH = 9.0
    PLAIN_HALF   = 4.0
    PLAIN_NOTCH  = 5.0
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
      raise Render::Refused.new("a description diagram of one element, which 1.2026.8 lays out without dot") if g.written < 2
      # Every element removed (12 S34): unmeasured.
      raise Render::Refused.new("a component diagram whose every element is removed") if g.entities.empty?
      # Every link's color id, `.dot` line and draw follow Svek's order,
      # not the source's. `g.links` is put in that order here, before any
      # of them is taken; `page` reads it after this, so its draws follow.
      g.links.replace(svek_order(g.links))
      check_ports(g)
      if !g.plain? && g.entities.any?(&.plain?)
        raise Render::Refused.new("a plain component beside C4 elements, unmeasured,")
      end
      style = g.plain? ? Style.plain(g.diagram) : Style.new(g.diagram)
      sprites = Render::Sprite.declared(g.diagram)
      images = g.entities.map { |e| EntityImage.of(e, style, sprites, m, g.hide_stereotype?) }
      titles = g.groups.map do |grp|
        # A composite's title is its name, bold, with no stereotype (12 S35).
        next GroupTitle.new(grp, style, GroupTitle::SIZE, m, true) if grp.composite?
        gp = style.boundary(grp.stereotypes)
        GroupTitle.new(grp, style, gp.size, m, g.hide_stereotype?, gp.plain)
      end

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
        next port_node(e, ids[e.alias], ids[e.group.not_nil!], m) if e.port?
        shield = e.shape == "interface" ? interface_shield(g, e, m) : nil
        Dot::Node.new(ids[e.alias], images[i].width, images[i].height, e.group.try { |a| ids[a] }, shield: shield)
      end
      clusters = g.groups.map_with_index do |grp, k|
        ported = g.entities.any? { |e| e.port? && e.group == grp.alias }
        Dot::Cluster.new(ids[grp.alias], grp.parent.try { |a| ids[a] }, titles[k].table_w, titles[k].table_h,
          uid: ported ? uid(g, grp) : 0, ported: ported)
      end
      # `clusters` stays parallel to `g.groups`: siblings are in source
      # order, which is their id order, so `Dot.text` writes them as Svek
      # does.
      # A plain link may have no label at all (12 S33), and a hidden one keeps
      # it in dot (12 S41); C4 writes one on every link that is not hidden.
      labels = g.links.map { |l| (l.hidden && !l.plain) || (l.plain && l.label.empty?) ? nil : LinkLabel.new(l, style, m) }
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
        # A composite flattened to a component (12 S35) is a group to the
        # jar, and not in its grid (-21's `A.1`).
        free = g.entities.select { |e| e.group == grp && !e.flattened && !linked.includes?(e.alias) }.map { |e| ids[e.alias] }.sort!
        next if free.size < 3
        rows = free.each_slice(Math.sqrt(free.size).ceil.to_i).to_a
        rows.each_with_index do |row, r|
          add.call(rows[r - 1][0], row[0], 1) if r > 0
          row.each_cons_pair { |a, b| add.call(a, b, 0) }
        end
      end
      out
    end

    # The order Svek hands its links to dot in
    # (`CucaDiagramFileMakerSvek.addLinkNew`, `:90-114` at 149874a; 12
    # S23). Each link, in source order, joins the end of the run of links
    # that starts at the first one already placed between the same two
    # entities, in either direction, hidden or not; a link with no such
    # partner goes last. So `a->b`, `c->d`, `b->a` become `a->b`, `b->a`,
    # `c->d`. Applying it to its own result changes nothing.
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
    # here, so a label near either is refused.
    NODESEP_ROOM = 300.0
    RANKSEP_ROOM = 500.0

    private def self.separations(g : Graph, labels : Array(LinkLabel?), edges : Array(Dot::Edge)) : Nil
      g.links.each_with_index do |l, j|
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
      # A uml2 composite's title sits 11 lower, under its icon (12 S35).
      dys = g.groups.map { |grp| grp.composite? && !pl.style.component_rect? ? COMPOSITE_ICON_DROP : 0.0 }
      # A composite with ports is framed round them (12 S42).
      at = nodes.map { |n| flip.call(placed.nodes[n.id]) }
      frames = port_frames(g, pl, at, frames)
      boxes = extent(pl, placed, flip, frames, paths, ends, label_at, m, g.links, dys) + port_label_boxes(g, pl, at, frames, m)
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
      draw_entities(items, g, pl, placed, flip, move, at, frames, m)
      draw_links(items, g, pl, paths, ends, label_at, move)
      wr.legend.try { |ld| Render::Draw.legend(items, ld, paints) unless ld.top? }
      Render::DL::Document.new(wr.width, wr.height, items, kind: "DESCRIPTION", background: pl.style.transparent? ? nil : "#FFFFFF")
    end

    # The drawing's extent, as `LimitFinder` takes it (12 S9): a rect from
    # 1 above and left of its corner to 1 short of its far one; a path by
    # all its points, a hidden link's too (`ensureVisible`); an arrowhead 10
    # wider each way (`HACK_X_FOR_POLYGON`); a label's text to 1 past its
    # end.
    private def self.extent(pl : Plan, placed : Dot::Placement, flip : Proc(Point, Point),
                            frames : Array({Float64, Float64, Float64, Float64}), paths : Array(Array(Point)),
                            ends : Array({Bool, Bool}), label_at : Array(Point), m : Render::TextMeasure,
                            links : Array(Link) = [] of Link, dys : Array(Float64) = [] of Float64) : Array({Float64, Float64, Float64, Float64})
      boxes = [] of {Float64, Float64, Float64, Float64}
      pl.nodes.each_with_index do |n, i|
        x, y = flip.call(placed.nodes[n.id])
        img = pl.images[i]
        # A plain diagram's element (12 S32, S37, S39): `plain_extent`.
        next boxes.concat(plain_extent(img, x, y, m)) if img.entity.plain?
        # An octagon is a path, and its extent its points, as a queue's is
        # (e-8: its top at 6 where a rectangle's is at 7).
        shape = pl.style.paint(img.entity.stereotypes, img.entity.shape).diagonal ? "queue" : img.entity.shape
        boxes.concat(img.actor? ? Actor.extent(img, x, y, m) : shape_extent(shape, x, y, img.width, img.height, img.head))
      end
      frames.each_with_index do |(x, y, w, fh), k|
        boxes << {x - 1, y - 1, x + w - 1, y + fh - 1}
        # A boundary's title counts as a link's label does: with its
        # stereotypes hidden it starts 2 below the frame and reaches 0.188
        # above its extent (c4-hide-stereo-boundary-top).
        pl.titles[k].runs(x, y + (dys[k]? || 0.0), w).each do |t|
          boxes << {t.x, t.y - m.line_height(t.size) + 1.5, t.x + t.width + 1, t.y + 1.5}
        end
      end
      paths.each_with_index do |ps, j|
        # A link of several colours reaches its last copy too (12 S41).
        shift = 2.0 * {(links[j]?.try(&.paint).try(&.colours.size) || 0) - 1, 0}.max
        ps.each { |(x, y)| boxes << {x, y, x + shift, y + shift} }
        at_start, at_end = ends[j]
        plain = links[j]?.try(&.plain) || false
        hs = [] of Array(Point)
        hs << head(ps.reverse, plain) if at_start
        hs << head(ps, plain) if at_end
        hs.each { |pts| pts.each { |(x, y)| boxes << {x - 10, y, x + 10, y} } }
      end
      pl.labels.each_with_index do |lb, j|
        next unless lb
        lb.runs(*label_at[j]).each do |t|
          boxes << {t.x, t.y - m.line_height(t.size) + 1.5, t.x + t.width + 1, t.y + 1.5}
        end
      end
      boxes
    end

    # An entity's extent (12 S9, S17): a rectangle's from 1 above and left
    # of its corner to 1 short of its far one; a queue's outline its own box;
    # a database's its box and 10 more right and below (c4-db-*: every
    # page with a database 10 wider and taller than its box gives; the
    # mechanism is unread). A person's is its body's, a rectangle's from
    # `head` below its top, and its head's, an ellipse's from its corner to
    # 1 short of its far one (`LimitFinder`, read at 149874a; 12 S20).
    def self.shape_extent(shape : String, x : Float64, y : Float64, w : Float64, h : Float64, head : Float64 = 0.0) : Array({Float64, Float64, Float64, Float64})
      case shape
      when "database" then [{x, y, x + w + 10, y + h + 10}]
      when "queue"    then [{x, y, x + w, y + h}]
      when "person"
        hx = x + (w - head) / 2
        [{x - 1, y + head - 1, x + w - 1, y + h - 1}, {hx, y, hx + head - 1, y + head - 1}]
      else [{x - 1, y - 1, x + w - 1, y + h - 1}]
      end
    end

    # What the legend and the title add round Svek's drawing: how far it
    # moves, the page's size, and what they draw.
    record Wrapped, sx : Float64, sy : Float64, width : Int32, height : Int32,
      title : Array(Render::ChromeDraw), legend : Render::LegendDraw?

    # The legend, then the title, wrap the drawing, `total_w` by `total_h`
    # (`DiagramChromeFactory`; 12 S16, T17, read at 149874a and measured on
    # c4-legend-*, c4-title-*).
    def self.wrap(g : Graph, m : Render::TextMeasure, total_w : Float64, total_h : Float64) : Wrapped
      wrap(g.diagram, m, total_w, total_h)
    end

    # The same for any diagram laid out by Svek: a class diagram's page is wrapped as a
    # description page is (formal-spec 14 S4).
    def self.wrap(diagram : Diagram, m : Render::TextMeasure, total_w : Float64, total_h : Float64) : Wrapped
      ctx = Render::Context.new(diagram, m, [] of Render::Column)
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

    private def self.draw_entities(items : Array(Render::DL::Prim), g : Graph, pl : Plan, placed : Dot::Placement,
                                   flip : Proc(Point, Point), move : Proc(Point, Point),
                                   at : Array(Point), frames : Array(Frame), m : Render::TextMeasure) : Nil
      pl.order.each do |(kind, i)|
        next unless kind == :entity
        e = g.entities[i]
        image = pl.images[i]
        x, y = move.call(flip.call(placed.nodes[pl.nodes[i].id]))
        # A hidden element is laid out and not drawn (12 S34).
        next if g.hidden.includes?(e.alias)
        next port(items, e, at[i], frames[g.groups.index!(&.alias.==(e.group))], move, m) if e.port?
        next component(items, image, x, y) if e.shape == "component"
        next node(items, image, x, y) if e.shape == "node"
        next interface(items, image, x, y) if e.shape == "interface"
        p = pl.style.paint(e.stereotypes, e.shape)
        fill = p.fill
        stroke = Render::DL::Stroke.new(p.border, p.width, p.dash)
        next Actor.draw(items, image, x, y, p, e.line_number) if image.actor?
        if d = p.diagonal
          items << Render::DL::Path.new(Shapes.octagon(x, y, image.width, image.height, d), Render::DL::Paint.new(fill: fill, stroke: stroke))
        elsif e.shape == "rectangle"
          items << Render::DL::Rect.new(x, y, image.width, image.height, Render::DL::Paint.new(fill: fill, stroke: stroke), p.corner, p.corner)
        elsif e.shape == "person"
          # A dashed or thicker outline on a person is unmeasured.
          if p.dash || p.width != Style::BORDER
            raise Render::Refused.new("a border style or a border thickness on a drawn person", e.line_number)
          end
          # The head, then the body under it, rounded by the head's radius
          # (`USymbolPerson`, read at 149874a; 12 S20).
          r = image.head / 2
          paint = Render::DL::Paint.new(fill: fill, stroke: stroke)
          items << Render::DL::Ellipse.new(x + image.width / 2, y + r, r, r, paint)
          items << Render::DL::Rect.new(x, y + image.head, image.width, image.height - image.head, paint, r, r)
        else
          body, rim = Shapes.outline(e.shape, x, y, image.width, image.height)
          items << Render::DL::Path.new(body, Render::DL::Paint.new(fill: fill, stroke: stroke))
          items << Render::DL::Path.new(rim, Render::DL::Paint.new(fill: "none", stroke: stroke))
        end
        image.draw_text(items, x, y, p)
      end
    end

    private def self.draw_links(items : Array(Render::DL::Prim), g : Graph, pl : Plan, paths : Array(Array(Point)),
                                ends : Array({Bool, Bool}), label_at : Array(Point), move : Proc(Point, Point)) : Nil
      style = pl.style
      g.links.each_with_index do |l, j|
        next if l.hidden
        # A link to or from a hidden element is not drawn either (12 S34).
        next if g.hidden.includes?(l.from) || g.hidden.includes?(l.to)
        ps = paths[j].map { |p| move.call(p) }
        at_start, at_end = ends[j]
        # A head at the start is the end's rule on the reversed path: the
        # start and its control point move 8 forward (r2, r5, r6).
        if at_start
          if ps.size >= 4 && Math.hypot(ps[3][0] - ps[0][0], ps[3][1] - ps[0][1]) <= HEAD_LENGTH
            raise Render::Refused.new("a Graphviz path whose first piece is no longer than its arrowhead", l.line_number)
          end
        end
        drawn = [] of Array(Point)
        trimmed = ps
        if at_start
          drawn << head(trimmed.reverse, l.plain)
          trimmed = trim(trimmed.reverse, l.plain).reverse
        end
        if at_end
          drawn << head(ps, l.plain)
          trimmed = trim(trimmed, l.plain)
        end
        lp, colours = link_paint(style, l)
        # `..` and `..>` are dashed 7,7, `~~` 1,3, and `==` is 2 wide (12 S33, S38).
        width, dash = l.body == '=' ? 2.0 : lp.width, l.dotted ? [7.0, 7.0] : l.body == '~' ? [1.0, 3.0] : lp.dash
        head_line = Render::DL::Stroke.new(lp.colour, lp.width)
        path = ->(k : Int32) { Render::DL::Path.new(cubic(trimmed, 2.0 * k, l.line_number), Render::DL::Paint.new(fill: "none", stroke: Render::DL::Stroke.new(colours[k], width, dash))) }
        # The first colour's path, its heads, then the other colours' (12 S41).
        items << path.call(0)
        drawn.each { |pts| items << Render::DL::Poly.new(pts, Render::DL::Paint.new(fill: lp.colour, stroke: head_line)) }
        (1...colours.size).each { |k| items << path.call(k) }
        lx, ly = move.call(label_at[j])
        pl.labels[j].try &.runs(lx, ly).each { |t| Render::Draw.text(items, t, fill: lp.text) }
      end
    end
  end
end
