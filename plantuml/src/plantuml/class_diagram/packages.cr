module PlantUML::ClassDiagram
  # A class diagram's packages as Svek lays them out and draws them (formal-spec 14 S20,
  # S21): each a dot cluster in the description's form (12 S13), framed by its shape
  # over dot's whole cluster, with its label in bold.
  module Packages
    alias Point = {Float64, Float64}
    alias Rect = {Float64, Float64, Float64, Float64}

    SIZE = 14.0
    # Each shape's stroke: the folder's is the package style's, black and 1.5; every other
    # shape's is its own style's, `#181818` and 1 (14 S21).
    FOLDER_STROKE = 1.5
    # The round corner the folder and the rectangles are drawn with (`ClusterDecoration`).
    CORNER = 5.0
    # `USymbolFolder`: the tab is the title's width and 3 each side, as high as the title
    # and 3 above and below, and slants out 7 at its foot.
    TAB_X = 3.0
    TAB_Y = 3.0
    SLANT = 7.0
    # What each shape adds to its title's table (`suppWidthBecauseOfShape`,
    # `suppHeightBecauseOfShape`): the node 60 by 5, the database 15 high.
    SUPP = {"node" => {60, 5}, "database" => {0, 15}}
    # A node's depth and a database's cap.
    DEPTH = 10.0
    # What an empty package adds round its title each side (`EntityImageEmptyPackage.MARGIN`).
    EMPTY_MARGIN = 10.0
    EMPTY_STROKE =  0.5

    # A package's title: its visibility's icon, filled as a method's, in a block 11 wide
    # and 15 high with 4 above it, then its label in bold at 14 pt, centred on each other
    # (`ClusterHeader.getTitleBlock`); a label of its name's words is drawn as written.
    class Title
      ICON_W = 11.0
      ICON_H = 15.0

      getter width : Float64
      getter height : Float64
      getter visibility : Char?
      # Its lines: one, or as `wrapWidth` cut it (14 S26, c8-group2995).
      @lines : Array(Array(Render::Creole::Piece))

      def initialize(grp : Group, @m : Render::TextMeasure, wrap : Float64? = nil)
        @visibility = grp.visibility
        pieces = if grp.plain?
                   [Render::Creole::Piece.new(grp.label, bold: true, size: SIZE)]
                 else
                   Render::Creole.pieces(grp.label, SIZE, "package's name", grp.line_number, plain_chars: true).map(&.copy_with(bold: true))
                 end
        @lines = [pieces]
        if wrap && line_w(pieces) > wrap
          raise Render::Refused.new("a package's mark on a title wrapWidth cuts", grp.line_number) if @visibility
          @lines = Description::EntityImage.wrap(pieces, wrap, grp.line_number, @m, "package's name")
        end
        @width = text_w + (@visibility ? ICON_W : 0.0)
        @height = {text_h, @visibility ? ICON_H : 0.0}.max
      end

      private def line_w(ps : Array(Render::Creole::Piece)) : Float64
        ps.sum { |p| Render::Creole.width(@m, p) }
      end

      private def line_h(ps : Array(Render::Creole::Piece)) : Float64
        Render::Creole.ascent(@m, ps) + Render::Creole.descent(@m, ps)
      end

      private def text_w : Float64
        @lines.max_of { |ps| line_w(ps) }
      end

      private def text_h : Float64
        @lines.sum { |ps| line_h(ps) }
      end

      # Each line centred on the widest (`TextBlockSimple`, centred).
      def runs(x : Float64, y : Float64) : Array(Render::TextRun)
        tx = x + (@visibility ? ICON_W : 0.0)
        ty = y + (@height - text_h) / 2
        w = text_w
        @lines.flat_map do |ps|
          out = Render::Creole.runs(ps, tx + (w - line_w(ps)) / 2, ty + Render::Creole.ascent(@m, ps), Render::Creole.descent(@m, ps), @m)
          ty += line_h(ps)
          out
        end
      end

      # The icon, stroked as its shape is, and the reach of its block and shape
      # (`LimitFinder`), or nothing.
      def icon(x : Float64, y : Float64, stroke : Float64 = 1.0) : {Array(Render::DL::Prim), Array(Rect)}
        prims = [] of Render::DL::Prim
        reach = [] of Rect
        if v = @visibility
          top = y + (@height - ICON_H) / 2
          Box.icon(prims, v, true, x, top + 4, stroke)
          reach << {x, top, x + ICON_W, top + ICON_H}
        end
        prims.each do |p|
          case p
          when Render::DL::Rect    then reach << {p.x - 1, p.y - 1, p.x + p.w - 1, p.y + p.h - 1}
          when Render::DL::Ellipse then reach << {p.cx - p.rx, p.cy - p.ry, p.cx + p.rx - 1, p.cy + p.ry - 1}
          when Render::DL::Poly    then p.points.each { |(px, py)| reach << {px - 10, py, px + 10, py} }
          end
        end
        {prims, reach}
      end
    end

    # The dot ids, in Svek's order (14 S20): each package, from the top down and in the order
    # they were made, takes 4 (`Cluster`), then each of its own classes one, then its own
    # packages in turn; then the classes at the top level. Returns each class's id, by its
    # key, and each package's.
    def self.ids(g : Graph, first : Int32) : {Hash(String, Int32), Hash(String, Int32)}
      classes = {} of String => Int32
      groups = {} of String => Int32
      at = first
      visit = uninitialized Proc(Group, Nil)
      visit = ->(grp : Group) do
        at += Description::Dot::CLUSTER_IDS * grp.hidden
        groups[grp.key] = at
        # An empty package is one node, `EntityImageEmptyPackage` (14 S40): one id.
        if Packages.empty?(g, grp)
          at += 1
        else
          at += Description::Dot::CLUSTER_IDS
          g.entities.each { |e| (classes[e.name] = at; at += 1) if e.group == grp.key }
          g.groups.each { |k| visit.call(k) if k.parent == grp.key }
        end
        nil
      end
      g.groups.each { |k| visit.call(k) if k.parent.nil? }
      g.entities.each { |e| (classes[e.name] = at; at += 1) if e.group.nil? }
      {classes, groups}
    end

    # Each package as dot's cluster: its id, its parent's, and its title's table, as wide
    # as the title and as high as it less 5, both truncated, with its shape's supplement
    # (`ClusterDotString`, `ClusterHeader`).
    def self.clusters(g : Graph, groups : Hash(String, Int32), titles : Hash(String, Title), links : Array(Link)) : Array(Description::Dot::Cluster)
      ends = links.flat_map { |l| [l.from, l.to] }.select(&.starts_with?(PACKAGE_END)).map(&.lchop(PACKAGE_END)).to_set
      g.groups.reject { |k| empty?(g, k) }.map do |k|
        t = titles[k.key]
        sw, sh = SUPP[k.style]? || {0, 0}
        # A package a link ends on gets a point for it, named by its number (14 S22).
        za = ends.includes?(k.key) ? k.uid : nil
        Description::Dot::Cluster.new(groups[k.key], k.parent.try { |p| groups[p] }, t.width.to_i + sw, (t.height + sh).to_i - 5, za)
      end
    end

    # The package a link's end names.
    def self.group(g : Graph, end_name : String) : Group
      key = end_name.lchop(PACKAGE_END)
      g.groups.find(&.key.==(key)) || raise "a link's end names no package: #{key}"
    end

    # A path that leaves or reaches a package, clipped at its frame as
    # `DotPath.simulateCompound` clips it (14 S22; the state subset's `clip`).
    def self.clipped(e : Description::Dot::Edge, ps : Array(Point), g : Graph, groups : Hash(String, Int32),
                     placed : Description::Dot::Placement, flip : Point -> Point) : Array(Point)
      return ps unless e.from < 0 || e.to < 0
      frame = ->(id : Int32) do
        k = g.groups.find(&.uid.==(-id)) || raise "a za point with no package"
        x0, y0, x1, y1 = placed.clusters[groups[k.key]]
        a, b = flip.call({x0, y0}), flip.call({x1, y1})
        {a[0], a[1], b[0], b[1]}
      end
      State::Draw.clip(ps, e.to < 0 ? frame.call(e.to) : nil, e.from < 0 ? frame.call(e.from) : nil)
    end

    # Each package with its frame, dot's cluster flipped as top-left, width and height, in
    # id order: Svek draws them before the classes, outer first (12 S13).
    def self.frames(g : Graph, groups : Hash(String, Int32), placed : Description::Dot::Placement, flip : Point -> Point) : Array({Group, Rect})
      g.groups.reject { |k| empty?(g, k) }.sort_by! { |k| groups[k.key] }.map do |k|
        x0, y0, x1, y1 = placed.clusters[groups[k.key]]
        x, y = flip.call({x0, y0})
        {k, {x, y, x1 - x0, y1 - y0}}
      end
    end

    # A package that holds no class and no package (14 S40): Svek draws it as one node,
    # `EntityImageEmptyPackage`, inside its parent's cluster, not as a cluster of its own.
    def self.empty?(g : Graph, k : Group) : Bool
      g.entities.none? { |e| e.group == k.key } && g.groups.none? { |c| c.parent == k.key }
    end

    # The ids Svek hands its packages and classes: a package 4, an empty one 1, a class 1,
    # and 4 for each package `useIntermediatePackages false` leaves undrawn.
    def self.id_count(g : Graph) : Int32
      g.entities.size + g.groups.sum { |k| Description::Dot::CLUSTER_IDS * k.hidden + (empty?(g, k) ? 1 : Description::Dot::CLUSTER_IDS) }
    end

    # An empty package's node (`EntityImageEmptyPackage.calculateDimensionSlow`): its title,
    # at least twice its title's height, and 10 each side. What the jar draws differently
    # (a fill, a stereotype, a shape, a mark, packages left undrawn above it) is refused.
    def self.empty_node(k : Group, t : Title, id : Int32, groups : Hash(String, Int32)) : Description::Dot::Node
      why = if k.fill
              "a color"
            elsif k.style != "folder" || k.shaped?
              "a shape other than a folder"
            elsif k.visibility
              "a mark"
            elsif k.hidden > 0
              "packages left undrawn above it"
            end
      raise Render::Refused.new("an empty package with #{why}", k.line_number) if why
      Description::Dot::Node.new(id, t.width + 2 * EMPTY_MARGIN, {t.height, 2 * t.height}.max + 2 * EMPTY_MARGIN, cluster: k.parent.try { |p| groups[p] })
    end

    # Each empty package's node, placed among `nodes` before the first node of its cluster
    # with a larger id, so dot reads each cluster's nodes in Svek's order.
    def self.with_empties(g : Graph, nodes : Array(Description::Dot::Node), titles : Hash(String, Title),
                          groups : Hash(String, Int32)) : Array(Description::Dot::Node)
      all = nodes.dup
      g.groups.select { |k| empty?(g, k) }.sort_by! { |k| groups[k.key] }.each do |k|
        n = empty_node(k, titles[k.key], groups[k.key], groups)
        at = all.index { |o| o.cluster == n.cluster && o.id > n.id } || all.size
        all.insert(at, n)
      end
      all
    end

    # Each empty package with its node's box, top-left, width and height, by its id.
    def self.empties(g : Graph, groups : Hash(String, Int32), all : Array(Description::Dot::Node), placed : Description::Dot::Placement,
                     flip : Point -> Point) : Hash(Int32, {Group, Rect})
      out = {} of Int32 => {Group, Rect}
      g.groups.each do |k|
        next unless empty?(g, k)
        id = groups[k.key]
        n = all.find(&.id.==(id)) || raise "an empty package with no node"
        x, y = flip.call(placed.nodes[id])
        out[id] = {k, {x, y, n.w, n.h}}
      end
      out
    end

    # What the packages add to the drawing's extent: each frame, then each empty package.
    def self.reach(frames : Array({Group, Rect}), empties : Hash(Int32, {Group, Rect}), titles : Hash(String, Title),
                   m : Render::TextMeasure) : Array(Rect)
      out = [] of Rect
      frames.each { |(k, (x, y, w, h))| out.concat(extent(k, titles[k.key], x, y, w, h, m)) }
      empties.each_value { |(k, (x, y, w, h))| out.concat(extent(k, titles[k.key], x, y, w, h, m, true)) }
      out
    end

    # An empty package drawn at its node, moved by `move` (14 S40).
    def self.draw_empty(items : Array(Render::DL::Prim), empty : {Group, Rect}, titles : Hash(String, Title), move : Point -> Point) : Nil
      k, r = empty
      x, y, w, h = r
      draw(items, k, titles[k.key], *move.call({x, y}), w, h, true)
    end

    # Where each shape draws its title, from its frame's corner (`USymbol*.asBig`).
    private def self.title_at(style : String, t : Title, w : Float64) : Point
      case style
      when "folder"   then {4.0, 2.0}
      when "frame"    then {3.0, 1.0}
      when "node"     then {(w - t.width) / 2 - 4, 13.0}
      when "database" then {(w - t.width) / 2, 22.0}
      else                 {(w - t.width) / 2, 2.0}
      end
    end

    # A package's frame, then its title (14 S21): its shape over `x`, `y`, `w` by `h`,
    # filled with its colour or nothing.
    def self.draw(items : Array(Render::DL::Prim), grp : Group, t : Title, x : Float64, y : Float64, w : Float64, h : Float64, empty : Bool = false) : Nil
      items.concat(shape(grp, t, x, y, w, h, empty))
      tx, ty = title_at(grp.style, t, w)
      items.concat(t.icon(x + tx, y + ty, Packages.package_stroke?(grp) ? FOLDER_STROKE : 1.0)[0])
      t.runs(x + tx, y + ty).each { |run| Render::Draw.text(items, run, fill: INK) }
    end

    # A folder, or any shape `packageStyle` gave, is stroked as a package: black, 1.5.
    def self.package_stroke?(grp : Group) : Bool
      grp.style == "folder" || !grp.shaped?
    end

    # An empty package is the package title's style instead: `#181818` and 0.5, filled
    # `#F1F1F1` (`EntityImageEmptyPackage`; 14 S40).
    private def self.shape(grp : Group, t : Title, x : Float64, y : Float64, w : Float64, h : Float64, empty : Bool = false) : Array(Render::DL::Prim)
      folder = Packages.package_stroke?(grp)
      line = if empty
               Render::DL::Stroke.new(LINE, EMPTY_STROKE)
             elsif folder
               Render::DL::Stroke.new("#000000", FOLDER_STROKE)
             else
               Render::DL::Stroke.new(LINE, 1.0)
             end
      paint = Render::DL::Paint.new(fill: empty ? Box::FILL : grp.fill || "none", stroke: line)
      edge = Render::DL::Paint.new(stroke: line)
      seg = ->(op : Char, ps : Array(Float64)) { Render::DL::Segment.new(op, ps) }
      case grp.style
      when "folder"
        wt, ht, r = t.width + 2 * TAB_X, t.height + 2 * TAB_Y, CORNER / 2
        arc = ->(rr : Float64, px : Float64, py : Float64) { seg.call('A', [rr, rr, 0.0, 0.0, 1.0, px, py]) }
        segs = [seg.call('M', [x + r, y]), seg.call('L', [x + wt - r, y]), arc.call(r * 1.5, x + wt, y + r),
                seg.call('L', [x + wt + SLANT, y + ht]), seg.call('L', [x + w - r, y + ht]), arc.call(r, x + w, y + ht + r),
                seg.call('L', [x + w, y + h - r]), arc.call(r, x + w - r, y + h), seg.call('L', [x + r, y + h]),
                arc.call(r, x, y + h - r), seg.call('L', [x, y + r]), arc.call(r, x + r, y)]
        [Render::DL::Path.new(segs, paint), Render::DL::Line.new(x, y + ht, x + wt + SLANT, y + ht, edge)] of Render::DL::Prim
      when "frame"
        tw, th, c = t.width + 10, t.height + 3, 10.0
        [Render::DL::Rect.new(x, y, w, h, paint, CORNER / 2, CORNER / 2),
         Render::DL::Path.new([seg.call('M', [x + tw, y]), seg.call('L', [x + tw, y + th - c]), seg.call('L', [x + tw - c, y + th]),
                               seg.call('L', [x, y + th])], Render::DL::Paint.new(fill: "none", stroke: line))] of Render::DL::Prim
      when "node"
        d = DEPTH
        [Render::DL::Poly.new([{x, y + d}, {x + d, y}, {x + w, y}, {x + w, y + h - d}, {x + w - d, y + h}, {x, y + h}, {x, y + d}], paint),
         Render::DL::Line.new(x + w - d, y + d, x + w, y, edge), Render::DL::Line.new(x, y + d, x + w - d, y + d, edge),
         Render::DL::Line.new(x + w - d, y + d, x + w - d, y + h, edge)] of Render::DL::Prim
      when "database"
        d, xm = DEPTH, x + w / 2
        body = [seg.call('M', [x, y + d]), seg.call('C', [x, y, xm, y, xm, y]), seg.call('C', [xm, y, x + w, y, x + w, y + d]),
                seg.call('L', [x + w, y + h - d]), seg.call('C', [x + w, y + h, xm, y + h, xm, y + h]),
                seg.call('C', [xm, y + h, x, y + h, x, y + h - d]), seg.call('L', [x, y + d])]
        lip = [seg.call('M', [x, y + d]), seg.call('C', [x, y + 2 * d, xm, y + 2 * d, xm, y + 2 * d]),
               seg.call('C', [xm, y + 2 * d, x + w, y + 2 * d, x + w, y + d])]
        [Render::DL::Path.new(body, paint), Render::DL::Path.new(lip, Render::DL::Paint.new(fill: "none", stroke: line))] of Render::DL::Prim
      else
        [Render::DL::Rect.new(x, y, w, h, paint, CORNER / 2, CORNER / 2)] of Render::DL::Prim
      end
    end

    # What a package adds to the drawing's extent (`LimitFinder`): a path by its points, a
    # rectangle from 1 above and left of its corner to 1 short of its far one, a polygon
    # 10 wider each way, a line by its ends; then its title's icon and text.
    def self.extent(grp : Group, t : Title, x : Float64, y : Float64, w : Float64, h : Float64, m : Render::TextMeasure, empty : Bool = false) : Array(Rect)
      reach = [] of Rect
      shape(grp, t, x, y, w, h, empty).each do |p|
        case p
        when Render::DL::Rect then reach << {p.x - 1, p.y - 1, p.x + p.w - 1, p.y + p.h - 1}
        when Render::DL::Poly then p.points.each { |(px, py)| reach << {px - 10, py, px + 10, py} }
        when Render::DL::Line then reach << { {p.x1, p.x2}.min, {p.y1, p.y2}.min, {p.x1, p.x2}.max, {p.y1, p.y2}.max }
        when Render::DL::Path then p.segments.each { |sg| sg.args.last(2).each_slice(2) { |(px, py)| reach << {px, py, px, py} } }
        end
      end
      # A database and a node reach 10 more right and below, as a description diagram's
      # database does (12 S17; c6-p-styles, c6-p-vis).
      reach << {x, y, x + w + 10, y + h + 10} if grp.style.in?("database", "node")
      # A frame at least 25 wider than its title draws it as a `SpecialText`, which
      # `LimitFinder` ignores (`BigFrame.drawU`; c6-group2846-bug).
      return reach if grp.style == "frame" && w - t.width >= 25
      tx, ty = title_at(grp.style, t, w)
      reach.concat(t.icon(x + tx, y + ty)[1])
      t.runs(x + tx, y + ty).each { |run| reach << {run.x, run.y - m.line_height(run.size) + 1.5, run.x + run.width, run.y + 1.5} }
      reach
    end
  end
end
