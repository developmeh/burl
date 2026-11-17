module PlantUML::State
  # A state diagram's page (plan 1355 S1): its states, start and end laid
  # out by the pinned Graphviz `dot` through the description subset's
  # bridge (`Description::Dot`), and drawn as 1.2026.8 draws them.
  module Draw
    alias Point = {Float64, Float64}

    # The defaults a state diagram draws with (`plantuml.skin`'s
    # stateDiagram, read at 149874a; measured on w41): SansSerif 14 for a
    # name and 13 for a transition's label.
    NAME_SIZE  = 14.0
    LABEL_SIZE = 13.0
    FILL       = "#F1F1F1"
    BORDER     = "#181818"
    INK        = "#000000"
    # The start's and the end's paint (`#222`).
    DOT = "#222222"
    # A state's border is 0.5, its corner 25 (drawn as a radius of 12.5).
    BORDER_WIDTH =  0.5
    CORNER       = 12.5
    # `EntityImageState`: 5 above the name, 5 between it and the line,
    # 10 either side; at least 50 by 50 (read at 149874a: MARGIN 5,
    # MARGIN_LINE 5, `atLeast(50, 50)`; measured on w41: a 61.552 by 50 box,
    # its line 29.068 down).
    MARGIN    =  5.0
    MIN_SIDE  = 50.0
    START_D   = 20.0
    END_D     = 22.0
    END_INNER =  6.0
    # The arrowhead (`ExtremityArrow`, measured on w41's four heads): its
    # tip on the path's end, its wings 9 back and 4 either side, its notch 5
    # back, where the path is cut.
    HEAD_BACK  = 9.0
    HEAD_HALF  = 4.0
    HEAD_NOTCH = 5.0
    # A label's margin, as the description subset's (`LinkLabel::MARGIN`).
    LABEL_MARGIN = 1.0
    # Where `SvekResult` moves the drawing's least corner, and the page's
    # margin right and below, as a description page's (12 S9, S16).
    SHIFT      = 6.0
    DOC_MARGIN = 5.0

    # A transition's label: one line of plain text at 13.
    record Label, text : String, width : Float64, height : Float64

    # One description line (S2): its creole pieces, none for a blank line,
    # and its ascent and descent.
    record BodyLine, pieces : Array(Render::Creole::Piece), ascent : Float64, descent : Float64

    # A state's image: its size, its name's width, its description lines,
    # and whether it is drawn as `EntityImageStateEmptyDescription` (no
    # body under `hide empty description`).
    record Image, w : Float64, h : Float64, name_w : Float64, body : Array(BodyLine) = [] of BodyLine, empty : Bool = false,
      composite : Bool = false

    # What the creole reader refuses in a state's text: the shared check
    # (`DiagramChecks::CREOLE`) less a lone `"` and a lone `_`. A `""` pair
    # is monospace, refused by the parser (S2M), so a `"` that reaches here
    # is plain, as 1.2026.8 draws it (state_monoline 03's `printf("Hello
    # world");`); only `__` underlines, so a lone `_` is plain too (scxml
    # state2's `count_val := 0`; plan 1355's Backlog, `_x` and `Data_1`).
    BODY_CREOLE = %r{[*~<>\[\]\\#|^]|__|//[^\n]+?//}
    BODY_ESCAPE = ->(t : String) do
      t.gsub(Render::Creole::LONE_BRACKET, "").matches?(BODY_CREOLE) || Render::DiagramChecks.preprocessor_call?(t)
    end

    # `hide empty description`'s state with no body: its name and 10 each
    # way, at least 50 by 40 (`EntityImageStateEmptyDescription.java:47-60`,
    # read at 149874a; w02's State2, 51.552 by 40).
    EMPTY_MIN_H = 40.0

    def self.image(e : Entity, m : Render::TextMeasure, fields : Array({String, Int32})? = nil, hide_empty : Bool = false) : Image
      case e.kind
      in .start? then Image.new(START_D, START_D, 0.0)
      in .end?   then Image.new(END_D, END_D, 0.0)
      in .state?
        tw = m.width(e.label, NAME_SIZE)
        th = m.ascent(NAME_SIZE) + m.descent(NAME_SIZE)
        if fields.nil? && hide_empty
          return Image.new({tw + 2 * MARGIN, MIN_SIDE}.max, {th + 2 * MARGIN, EMPTY_MIN_H}.max, tw, empty: true)
        end
        body = body_lines(fields, m)
        bw = body.max_of? { |l| l.pieces.sum { |p| Render::Creole.width(m, p) } } || 0.0
        bh = body.sum { |l| l.ascent + l.descent }
        # `name.mergeTB(fields)`, then 20 each way (w01: 136.037 + 20 wide,
        # 19.068 + 2 * 19.068 + 20 tall).
        Image.new({ {tw, bw}.max + 4 * MARGIN, MIN_SIDE }.max, {th + bh + 4 * MARGIN, MIN_SIDE}.max, tw, body)
      end
    end

    # The description lines, each `X : text` split at `\n`; a blank line is
    # as tall as a line of text (state_monoline 02: `\n\nline3` draws two
    # blank lines, each 19.068).
    private def self.body_lines(fields : Array({String, Int32})?, m : Render::TextMeasure) : Array(BodyLine)
      return [] of BodyLine unless fields
      fields.flat_map do |(text, at)|
        text.split("\\n").map do |line|
          if line.empty?
            BodyLine.new([] of Render::Creole::Piece, m.ascent(NAME_SIZE), m.descent(NAME_SIZE))
          else
            ps = Render::Creole.pieces(line, NAME_SIZE, "state's description", at, escape: BODY_ESCAPE)
            BodyLine.new(ps, Render::Creole.ascent(m, ps), Render::Creole.descent(m, ps))
          end
        end
      end
    end

    def self.label(l : Description::Link, m : Render::TextMeasure) : Label?
      return nil if l.label.empty?
      Label.new(l.label, m.width(l.label, LABEL_SIZE) + 2 * LABEL_MARGIN,
        m.ascent(LABEL_SIZE) + m.descent(LABEL_SIZE) + 2 * LABEL_MARGIN)
    end

    def self.page(g : Graph, m : Render::TextMeasure = Description::SvekMeasure.new, dot : String = Description::Dot::PINNED) : Render::DL::Document
      # A skinparam, a title or a legend is refused by the parser, by name
      # (S11), so the defaults above are the whole style.
      top = laid_out(g, m, dot)
      items = [] of Render::DL::Prim
      top.draw(items, 0.0, 0.0)
      Render::DL::Document.new((top.w + DOC_MARGIN + 1).to_i, (top.h + DOC_MARGIN + 1).to_i, items, kind: "STATE")
    end

    # Every dot run's `.dot` text, in the order 1.2026.8 runs them: each
    # composite's, deepest first, then the page's (S3).
    def self.dot_texts(g : Graph, m : Render::TextMeasure = Description::SvekMeasure.new, dot : String = Description::Dot::PINNED) : Array(String)
      texts = [] of String
      laid_out(g, m, dot, texts)
      texts
    end

    # One dot run laid out (S3): a composite's inside, or the page. Its size
    # is its extent plus 15 once its least corner is at `SHIFT`
    # (`SvekResult.calculateDimension`), and `draw` writes it moved by the
    # offset it is given.
    class Laid
      getter w : Float64
      getter h : Float64

      def initialize(@w, @h, @draw : Proc(Array(Render::DL::Prim), Float64, Float64, Nil))
      end

      def draw(items : Array(Render::DL::Prim), ox : Float64, oy : Float64) : Nil
        @draw.call(items, ox, oy)
      end
    end

    # Where every composite goes (S3, S4). 1.2026.8 lays out each composite
    # that no transition crosses (`Entity.isAutarkic`, read at 149874a: a
    # transition with exactly one end inside it) in its own dot run, deepest
    # first, and hands it to its parent's run as one rounded node
    # (`CucaDiagramSimplifierState`). Any other composite is a dot cluster
    # in the run its nearest such ancestor, or the page, makes.
    class Tree
      getter parent = {} of String => String?
      getter clusters = Set(String).new
      getter runs = [] of String

      def initialize(g : Graph)
        g.entities.each { |e| @parent[e.alias] = e.parent }
        filled = g.composites.select { |c| g.entities.any?(&.parent.==(c)) }
        filled.each do |c|
          crossed = g.links.any? { |l| inside?(l.from, c) != inside?(l.to, c) }
          crossed ? (@clusters << c) : (@runs << c)
        end
        order = g.entities.map(&.alias)
        @runs.sort_by! { |c| {-depth(c), order.index(c) || 0} }
      end

      # Whether `x` is inside composite `c`: a child of it, or of a
      # composite inside it.
      def inside?(x : String, c : String) : Bool
        p = @parent[x]?
        while p
          return true if p == c
          p = @parent[p]?
        end
        false
      end

      def depth(c : String) : Int32
        n, p = 0, @parent[c]?
        while p
          n += 1
          p = @parent[p]?
        end
        n
      end

      # The run `x` is laid out in: its nearest enclosing composite that has
      # a run of its own, or nil for the page. A cluster is not a run.
      def run_of(x : String) : String?
        p = @parent[x]?
        while p && @clusters.includes?(p)
          p = @parent[p]?
        end
        p
      end

      # The cluster `x` sits in within its run, or nil.
      def cluster_of(x : String) : String?
        (p = @parent[x]?) && @clusters.includes?(p) ? p : nil
      end
    end

    private def self.laid_out(g : Graph, m : Render::TextMeasure, dot : String, texts : Array(String)? = nil) : Laid
      raise Render::Refused.new("a state diagram with no state") if g.entities.empty?
      tree = Tree.new(g)
      tree.runs.each do |c|
        raise Render::Refused.new("a description on a composite state laid out in its own run") if g.fields[c]?
      end
      inner = {} of String => Laid
      tree.runs.each { |c| inner[c] = run(g, tree, c, m, dot, inner, texts) }
      run(g, tree, nil, m, dot, inner, texts)
    end

    # A composite's image (`InnerStateAutonom`, read at 149874a): its name,
    # and its inner drawing below the name's line, 20 more each way (svg/id
    # state_02: an inner drawing 66 by 65 in a frame 86 by 104.068).
    private def self.composite_image(e : Entity, laid : Laid, m : Render::TextMeasure) : Image
      tw = m.width(e.label, NAME_SIZE)
      th = m.ascent(NAME_SIZE) + m.descent(NAME_SIZE)
      Image.new({tw, laid.w}.max + 4 * MARGIN, th + laid.h + 4 * MARGIN, tw, composite: true)
    end

    # A cluster's title (`ClusterHeader`, read at 149874a): its name at 14,
    # plain, and any description lines under it. Dot gets a table of the
    # widest of them by their height less 5, truncated (svg/id state_03:
    # `A`, 8 by 14).
    record Header, name_w : Float64, name_h : Float64, body : Array(BodyLine), body_w : Float64, body_h : Float64 do
      def table_w : Int32
        {name_w, body_w}.max.to_i
      end

      def table_h : Int32
        (name_h + body_h + (body.empty? ? 0.0 : MARGIN) - MARGIN).to_i
      end
    end

    private def self.header(e : Entity, fields : Array({String, Int32})?, m : Render::TextMeasure) : Header
      body = body_lines(fields, m)
      Header.new(m.width(e.label, NAME_SIZE), m.ascent(NAME_SIZE) + m.descent(NAME_SIZE), body,
        body.max_of? { |l| l.pieces.sum { |p| Render::Creole.width(m, p) } } || 0.0,
        body.sum { |l| l.ascent + l.descent })
    end

    # One run's graph: its nodes in 1.2026.8's id order (each cluster, then
    # its members and nested clusters, depth first; then the run's other
    # entities: `GraphvizImageBuilder.java:226-263`, as the description
    # subset numbers them), its transitions in Svek's order, and dot's
    # nodes, clusters and edges. A transition's end on a cluster is the
    # cluster's point.
    record RunPlan, ents : Array(Entity), groups : Array(Entity), links : Array(Description::Link), images : Array(Image),
      headers : Array(Header), labels : Array(Label?), nodes : Array(Description::Dot::Node),
      clusters : Array(Description::Dot::Cluster), edges : Array(Description::Dot::Edge)

    private def self.plan_run(g : Graph, tree : Tree, container : String?, m : Render::TextMeasure, inner : Hash(String, Laid)) : RunPlan
      mine = g.entities.select { |e| tree.run_of(e.alias) == container }
      groups = mine.select { |e| tree.clusters.includes?(e.alias) }
      ids = {} of String => Int32
      next_id = Description::Dot::FIRST_NODE
      order = [] of Entity
      visit = uninitialized Proc(Entity, Nil)
      visit = ->(k : Entity) do
        ids[k.alias] = next_id
        next_id += Description::Dot::CLUSTER_IDS
        mine.each { |e| (ids[e.alias] = next_id; next_id += 1; order << e) if e.parent == k.alias && !groups.includes?(e) }
        groups.each { |c| visit.call(c) if c.parent == k.alias }
        nil
      end
      groups.each { |c| visit.call(c) if tree.cluster_of(c.alias).nil? }
      mine.each { |e| (ids[e.alias] = next_id; next_id += 1; order << e) if tree.cluster_of(e.alias).nil? && !groups.includes?(e) }
      ents = mine.reject { |e| groups.includes?(e) }.sort_by! { |e| ids[e.alias] }
      links = Description::Draw.svek_order(g.links.select { |l| tree.run_of(l.from) == container && mine.any?(&.alias.==(l.from)) })
      images = ents.map { |e| (laid = inner[e.alias]?) ? composite_image(e, laid, m) : image(e, m, g.fields[e.alias]?, g.hide_empty?) }
      headers = groups.map { |c| header(c, g.fields[c.alias]?, m) }
      labels = links.map { |l| label(l, m) }
      nodes = ents.map_with_index do |e, i|
        shape = e.kind.state? ? Description::Dot::Shape::Rounded : Description::Dot::Shape::Circle
        Description::Dot::Node.new(ids[e.alias], images[i].w, images[i].h, tree.cluster_of(e.alias).try { |c| ids[c] }, shape)
      end
      linked = links.flat_map { |l| [l.from, l.to] }.to_set
      clusters = groups.map_with_index do |c, k|
        Description::Dot::Cluster.new(ids[c.alias], tree.cluster_of(c.alias).try { |p| ids[p] }, headers[k].table_w, headers[k].table_h,
          linked.includes?(c.alias) ? g.uids[c.alias] : nil)
      end
      ends = ->(a : String) { groups.any?(&.alias.==(a)) ? -g.uids[a] : ids[a] }
      edges = links.map_with_index do |l, j|
        inv, length = Description::Draw.arrow(l)
        if inv && (ends.call(l.from) < 0 || ends.call(l.to) < 0)
          raise Render::Refused.new("a transition written <-- to or from a composite laid out as a cluster", l.line_number)
        end
        from, to = inv ? {ends.call(l.to), ends.call(l.from)} : {ends.call(l.from), ends.call(l.to)}
        Description::Dot::Edge.new(from, to, next_id + 4 * j, labels[j].try(&.width), labels[j].try(&.height), length - 1, inv)
      end
      RunPlan.new(ents, groups, links, images, headers, labels, nodes, clusters, edges)
    end

    # The dot run of `container` (nil: the page): its plan, the `.dot`
    # text, dot's answer, and the drawing. An inner run writes no
    # `nodesep`/`ranksep` and numbers its ids from 6 again
    # (`GroupMakerState`: a fresh `Bibliotekon`).
    private def self.run(g : Graph, tree : Tree, container : String?, m : Render::TextMeasure, dot : String,
                         inner : Hash(String, Laid), texts : Array(String)?) : Laid
      pl = plan_run(g, tree, container, m, inner)
      separations(pl.links, pl.labels, pl.edges) unless container
      text = Description::Dot.text(pl.nodes, pl.edges, pl.clusters, seps: container.nil?)
      texts.try &.<<(text)
      placed = Description::Dot.read(Description::Dot.run(text, dot), pl.nodes, pl.edges, pl.clusters)
      h = placed.height.to_f
      flip = ->(p : Point) { {p[0], p[1] + h} }
      at = pl.nodes.map { |n| flip.call(placed.nodes[n.id]) }
      frames = pl.clusters.map do |c|
        x0, y0, x1, y1 = placed.clusters[c.id]
        {x0, y0 + h, x1, y1 + h}
      end
      titles = pl.clusters.map { |c| flip.call(placed.titles[c.id]? || raise Render::Refused.new("a cluster's title burl found nowhere in dot's SVG")) }
      # A transition ending on a cluster is clipped at the cluster's frame,
      # as `DotPath.simulateCompound` clips it (S4).
      paths = pl.edges.map do |e|
        ps = placed.paths[e.id].map { |p| flip.call(p) }
        head = e.to < 0 ? frames[pl.clusters.index!(&.za.==(-e.to))] : nil
        tail = e.from < 0 ? frames[pl.clusters.index!(&.za.==(-e.from))] : nil
        clip(ps, head, tail)
      end
      at_start = pl.edges.map(&.inverted)
      label_at = pl.edges.map { |e| e.label_w ? flip.call(placed.labels[e.id]) : {0.0, 0.0} }
      boxes = extent(pl.ents, pl.images, at, paths, at_start, pl.labels, label_at, m)
      frames.each_with_index do |(x0, y0, x1, y1), k|
        boxes << {x0 - 1, y0 - 1, x1 - 1, y1 - 1}
        name_line = y0 + pl.headers[k].name_h + MARGIN
        boxes << {x0, name_line, x1, name_line}
      end
      dx = SHIFT - boxes.min_of(&.[0])
      dy = SHIFT - boxes.min_of(&.[1])
      draw = ->(items : Array(Render::DL::Prim), ox : Float64, oy : Float64) do
        move = ->(p : Point) { {p[0] + dx + ox, p[1] + dy + oy} }
        frames.each_with_index do |(x0, y0, x1, y1), k|
          draw_cluster(items, pl.groups[k], pl.headers[k], move.call({x0, y0}), x1 - x0, y1 - y0, move.call(titles[k]), m)
        end
        pl.ents.each_with_index { |e, i| draw_entity(items, e, pl.images[i], move.call(at[i]), m, inner[e.alias]?) }
        pl.links.each_with_index do |l, j|
          draw_link(items, paths[j].map { |p| move.call(p) }, at_start[j], pl.labels[j], move.call(label_at[j]), m, l.line_number)
        end
        nil
      end
      Laid.new(boxes.max_of(&.[2]) + dx - SHIFT + 15, boxes.max_of(&.[3]) + dy - SHIFT + 15, draw)
    end

    # A path clipped where it enters a cluster at its end (`head`) or
    # leaves one at its start (`tail`): `DotPath.simulateCompound` (read at
    # 149874a). The piece that crosses the frame is halved 8 times, each
    # half kept or dropped as its end is outside or inside; a frame contains
    # a point on its least sides and not on its greatest (`RectangleArea`).
    def self.clip(ps : Array(Point), head : {Float64, Float64, Float64, Float64}?, tail : {Float64, Float64, Float64, Float64}?) : Array(Point)
      raise Render::Refused.new("a Graphviz path that is not cubic") unless (ps.size - 1) % 3 == 0 && ps.size >= 4
      curves = (0...(ps.size - 1) // 3).map { |i| {ps[3 * i], ps[3 * i + 1], ps[3 * i + 2], ps[3 * i + 3]} }
      inside = ->(r : {Float64, Float64, Float64, Float64}, p : Point) { p[0] >= r[0] && p[0] < r[2] && p[1] >= r[1] && p[1] < r[3] }
      if (t = tail) && inside.call(t, curves.first[0])
        idx = 0
        while idx + 1 < curves.size && inside.call(t, curves[idx][3])
          idx += 1
        end
        unless inside.call(t, curves[idx][3])
          kept = [] of {Point, Point, Point, Point}
          current = curves[idx]
          8.times do
            a, b = halves(current)
            inside.call(t, a[3]) ? (current = b) : (kept.unshift(b); current = a)
          end
          curves = kept + curves[(idx + 1)..]
        end
      end
      if (hd = head) && inside.call(hd, curves.last[3])
        before = [] of {Point, Point, Point, Point}
        curves.each do |c|
          unless inside.call(hd, c[3])
            before << c
            next
          end
          break if inside.call(hd, c[0])
          current = c
          8.times do
            a, b = halves(current)
            inside.call(hd, a[3]) ? (current = a) : (before << a; current = b)
          end
          curves = before
          break
        end
      end
      [curves.first[0]] + curves.flat_map { |c| [c[1], c[2], c[3]] }
    end

    # De Casteljau at one half (`XCubicCurve2D.subdivide`).
    private def self.halves(c : {Point, Point, Point, Point}) : { {Point, Point, Point, Point}, {Point, Point, Point, Point} }
      p1, c1, c2, p2 = c
      mid = ->(a : Point, b : Point) { {(a[0] + b[0]) / 2.0, (a[1] + b[1]) / 2.0} }
      center = mid.call(c1, c2)
      l1 = mid.call(p1, c1)
      r2 = mid.call(p2, c2)
      l2 = mid.call(l1, center)
      r1 = mid.call(r2, center)
      m = mid.call(l2, r1)
      { {p1, l1, l2, m}, {m, r1, r2, p2} }
    end

    # A cluster as `Cluster.drawUState` draws it (read at 149874a; measured
    # on svg/id state_03): the frame dot gave, its name's band filled, the
    # outline unfilled, the line under the name, the name centred across
    # the frame at the title table's height, and any description lines at
    # 5 in, under the line.
    private def self.draw_cluster(items : Array(Render::DL::Prim), e : Entity, hd : Header, at : Point, w : Float64, h : Float64,
                                  title : Point, m : Render::TextMeasure) : Nil
      x, y = at
      line = Render::DL::Stroke.new(BORDER, BORDER_WIDTH)
      y_line = y + hd.name_h + MARGIN
      r = CORNER
      band = [
        Render::DL::Segment.new('M', [x + r, y]),
        Render::DL::Segment.new('L', [x + w - r, y]),
        Render::DL::Segment.new('A', [r, r, 0.0, 0.0, 1.0, x + w, y + r]),
        Render::DL::Segment.new('L', [x + w, y_line]),
        Render::DL::Segment.new('L', [x, y_line]),
        Render::DL::Segment.new('L', [x, y + r]),
        Render::DL::Segment.new('A', [r, r, 0.0, 0.0, 1.0, x + r, y]),
      ]
      items << Render::DL::Path.new(band, Render::DL::Paint.new(fill: FILL))
      # A description's band, stroked in its own fill 1 wide, under the
      # name's line (w37: 24.068 tall for one line, 19.068 and 5).
      desc_h = hd.body.empty? ? 0.0 : hd.body_h + MARGIN
      if desc_h > 0
        items << Render::DL::Rect.new(x, y_line, w, desc_h, Render::DL::Paint.new(fill: FILL, stroke: Render::DL::Stroke.new(FILL, 1.0)))
      end
      items << Render::DL::Rect.new(x, y, w, h, Render::DL::Paint.new(fill: "none", stroke: line), CORNER, CORNER)
      items << Render::DL::Line.new(x, y_line, x + w, y_line, Render::DL::Paint.new(stroke: line))
      if desc_h > 0
        items << Render::DL::Line.new(x, y_line + desc_h, x + w, y_line + desc_h, Render::DL::Paint.new(stroke: line))
      end
      text(items, e.label, x + (w - hd.name_w) / 2, title[1] + m.ascent(NAME_SIZE), NAME_SIZE, m, e.line_number)
      # The description at 5 in, 2.5 under the line (w37: baseline 104.534
      # under a line at 87.068).
      baseline, below = y_line + MARGIN / 2, 0.0
      hd.body.each do |l|
        baseline += below + l.ascent
        below = l.descent
        if l.pieces.empty?
          items << Render::DL::Text.new(" ", x + MARGIN, baseline, NAME_SIZE, nil, fill: INK)
        else
          Render::Creole.runs(l.pieces, x + MARGIN, baseline, below, m).each { |t| Render::Draw.text(items, t, fill: INK) }
        end
      end
    end

    private def self.draw_entity(items : Array(Render::DL::Prim), e : Entity, img : Image, at : Point, m : Render::TextMeasure,
                                 inner : Laid? = nil) : Nil
      x, y = at
      dot = Render::DL::Stroke.new(DOT, 1.0)
      if inner
        draw_composite(items, e, img, x, y, m, inner)
        return
      end
      case e.kind
      in .start?
        r = START_D / 2
        items << Render::DL::Ellipse.new(x + r, y + r, r, r, Render::DL::Paint.new(fill: DOT, stroke: dot))
      in .end?
        r = END_D / 2
        items << Render::DL::Ellipse.new(x + r, y + r, r, r, Render::DL::Paint.new(fill: "none", stroke: dot))
        items << Render::DL::Ellipse.new(x + r, y + r, END_INNER, END_INNER, Render::DL::Paint.new(fill: DOT, stroke: dot))
      in .state?
        line = Render::DL::Stroke.new(BORDER, BORDER_WIDTH)
        items << Render::DL::Rect.new(x, y, img.w, img.h, Render::DL::Paint.new(fill: FILL, stroke: line), CORNER, CORNER)
        name_h = m.ascent(NAME_SIZE) + m.descent(NAME_SIZE)
        if img.empty
          # Its name centred both ways, and no line (w02's State2).
          text(items, e.label, x + (img.w - img.name_w) / 2, y + (img.h - name_h) / 2 + m.ascent(NAME_SIZE), NAME_SIZE, m, e.line_number)
          return
        end
        # The line under the name, drawn whether or not a description
        # follows (`EntityImageState.drawU`, read at 149874a).
        y_line = y + MARGIN + name_h + MARGIN
        items << Render::DL::Line.new(x, y_line, x + img.w, y_line, Render::DL::Paint.new(stroke: line))
        text(items, e.label, x + (img.w - img.name_w) / 2, y + MARGIN + m.ascent(NAME_SIZE), NAME_SIZE, m, e.line_number)
        # The description, left at 5 in, from 5 under the line (w01).
        baseline, below = y_line + MARGIN, 0.0
        img.body.each do |l|
          baseline += below + l.ascent
          below = l.descent
          if l.pieces.empty?
            # A blank line is a no-break space, as 1.2026.8 writes it
            # (state_monoline 02: `<text …>&#160;</text>`, no textLength).
            items << Render::DL::Text.new(" ", x + MARGIN, baseline, NAME_SIZE, nil, fill: INK)
          else
            Render::Creole.runs(l.pieces, x + MARGIN, baseline, below, m).each { |t| Render::Draw.text(items, t, fill: INK) }
          end
        end
      end
    end

    # A label wide or tall enough to raise dot's separations
    # (`DotStringFactory.java:88-129`) is refused, as the description subset
    # refuses it: a one-dash transition's beyond `NODESEP_ROOM` wide, any
    # other's beyond `RANKSEP_ROOM` tall (l16 of the label sweep,
    # 2026-11-17: a 360-wide label on `A -> B` drew DIFF). Only the page's
    # run is checked: an inner run writes no separations at all (svg/id
    # state_02's capture), so a label there raises nothing.
    private def self.separations(links : Array(Description::Link), labels : Array(Label?), edges : Array(Description::Dot::Edge)) : Nil
      links.each_with_index do |l, j|
        lb = labels[j] || next
        if edges[j].minlen == 0 ? lb.width > Description::Draw::NODESEP_ROOM : lb.height > Description::Draw::RANKSEP_ROOM
          raise Render::Refused.new("a transition's label large enough to widen dot's separation", l.line_number)
        end
      end
    end

    # A run's drawing's extent, as `LimitFinder` takes it (12 S9): a rect
    # from 1 above and left of its corner to 1 short of its far one, an
    # ellipse from its corner to 1 short, a path by its points, a head 10
    # wider each way, and a label's text to 1 past its end.
    private def self.extent(ents : Array(Entity), images : Array(Image), at : Array(Point), paths : Array(Array(Point)),
                            at_start : Array(Bool), labels : Array(Label?), label_at : Array(Point),
                            m : Render::TextMeasure) : Array({Float64, Float64, Float64, Float64})
      boxes = [] of {Float64, Float64, Float64, Float64}
      ents.each_with_index do |e, i|
        x, y = at[i]
        img = images[i]
        boxes << (e.kind.state? ? {x - 1, y - 1, x + img.w - 1, y + img.h - 1} : {x, y, x + img.w - 1, y + img.h - 1})
        # The line under a state's name counts by its ends, the far one at
        # x + w, 1 past the rect's (log_basic, state_01, c0878: each page 1
        # wider than the rect alone gives).
        if e.kind.state? && !img.empty
          ly = y + MARGIN + m.ascent(NAME_SIZE) + m.descent(NAME_SIZE) + MARGIN
          boxes << {x, ly, x + img.w, ly}
        end
      end
      paths.each_with_index do |ps, j|
        ps.each { |(x, y)| boxes << {x, y, x, y} }
        head(at_start[j] ? ps.reverse : ps).each { |(x, y)| boxes << {x - 10, y, x + 10, y} }
      end
      labels.each_with_index do |lb, j|
        next unless lb
        x, y = label_at[j]
        base = y + LABEL_MARGIN + m.ascent(LABEL_SIZE)
        tx = x + LABEL_MARGIN
        boxes << {tx, base - m.line_height(LABEL_SIZE) + 1.5, tx + lb.width - 2 * LABEL_MARGIN + 1, base + 1.5}
      end
      boxes
    end

    # A composite's frame (`InnerStateAutonom` in a `RoundedContainer`,
    # read at 149874a; measured on svg/id state_02): the name's band filled,
    # its top corners rounded; the outline, unfilled; the line under the
    # name; the name centred; and the inner drawing at 5 in, 5 under the
    # line.
    private def self.draw_composite(items : Array(Render::DL::Prim), e : Entity, img : Image, x : Float64, y : Float64,
                                    m : Render::TextMeasure, inner : Laid) : Nil
      line = Render::DL::Stroke.new(BORDER, BORDER_WIDTH)
      name_h = m.ascent(NAME_SIZE) + m.descent(NAME_SIZE)
      y_line = y + MARGIN + name_h + MARGIN
      r = CORNER
      band = [
        Render::DL::Segment.new('M', [x + r, y]),
        Render::DL::Segment.new('L', [x + img.w - r, y]),
        Render::DL::Segment.new('A', [r, r, 0.0, 0.0, 1.0, x + img.w, y + r]),
        Render::DL::Segment.new('L', [x + img.w, y_line]),
        Render::DL::Segment.new('L', [x, y_line]),
        Render::DL::Segment.new('L', [x, y + r]),
        Render::DL::Segment.new('A', [r, r, 0.0, 0.0, 1.0, x + r, y]),
      ]
      items << Render::DL::Path.new(band, Render::DL::Paint.new(fill: FILL))
      items << Render::DL::Rect.new(x, y, img.w, img.h, Render::DL::Paint.new(fill: "none", stroke: line), CORNER, CORNER)
      items << Render::DL::Line.new(x, y_line, x + img.w, y_line, Render::DL::Paint.new(stroke: line))
      text(items, e.label, x + (img.w - img.name_w) / 2, y + MARGIN + m.ascent(NAME_SIZE), NAME_SIZE, m, e.line_number)
      inner.draw(items, x + MARGIN, y_line + MARGIN)
    end

    # A transition's path, cut at its head's notch, its head, and its label.
    # A head at the start is the end's rule on the reversed path (w42).
    private def self.draw_link(items : Array(Render::DL::Prim), ps : Array(Point), at_start : Bool, lb : Label?, at : Point,
                               m : Render::TextMeasure, line : Int32) : Nil
      run = at_start ? ps.reverse : ps
      tip, wing_a, notch, wing_b = head(run)
      c, s = tangent(run)
      cut = run.dup
      {-2, -1}.each { |i| cut[i] = {run[i][0] - HEAD_NOTCH * c, run[i][1] - HEAD_NOTCH * s} }
      cut = cut.reverse if at_start
      segs = [Render::DL::Segment.new('M', [cut[0][0], cut[0][1]])]
      cut[1..].each_slice(3) do |k|
        raise Render::Refused.new("a Graphviz path that is not cubic") unless k.size == 3
        segs << Render::DL::Segment.new('C', k.flat_map { |(x, y)| [x, y] })
      end
      stroke = Render::DL::Stroke.new(BORDER, 1.0)
      items << Render::DL::Path.new(segs, Render::DL::Paint.new(fill: "none", stroke: stroke))
      items << Render::DL::Poly.new([tip, wing_a, notch, wing_b, tip], Render::DL::Paint.new(fill: BORDER, stroke: stroke))
      return unless lb
      text(items, lb.text, at[0] + LABEL_MARGIN, at[1] + LABEL_MARGIN + m.ascent(LABEL_SIZE), LABEL_SIZE, m, line)
    end

    private def self.text(items : Array(Render::DL::Prim), s : String, x : Float64, base : Float64, size : Float64,
                          m : Render::TextMeasure, at : Int32?) : Nil
      pieces = Render::Creole.pieces(s, size, "state diagram's text", at || 0, escape: BODY_ESCAPE)
      Render::Creole.runs(pieces, x, base, m.descent(size), m).each { |t| Render::Draw.text(items, t, fill: INK) }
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

    # The arrowhead's tip, first wing, notch and second wing.
    def self.head(ps : Array(Point)) : {Point, Point, Point, Point}
      tip = ps[-1]
      c, s = tangent(ps)
      back = {tip[0] - HEAD_BACK * c, tip[1] - HEAD_BACK * s}
      notch = {tip[0] - HEAD_NOTCH * c, tip[1] - HEAD_NOTCH * s}
      {tip, {back[0] + HEAD_HALF * s, back[1] - HEAD_HALF * c}, notch, {back[0] - HEAD_HALF * s, back[1] + HEAD_HALF * c}}
    end
  end
end
