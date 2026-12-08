module PlantUML::Description
  # The bridge to Graphviz (plan 1277, D1(a); formal-spec 12 §Layout):
  # Svek's `.dot` text in, dot's placements out. `text` writes what
  # 1.2026.8 writes on dot's stdin, byte for byte; `run` pipes it to the
  # pinned `dot -Tsvg`, as the jar does with no other argument; `read`
  # takes the positions back out of dot's SVG by color id, as
  # `SvgResult` does. Binding `libgvc` instead would replace `run` alone.
  module Dot
    # The `dot` this build was compiled against: the flake's own Graphviz,
    # the oracle wrapper's `GRAPHVIZ_DOT` (`plantuml/flake-module.nix`),
    # baked in from `BURL_PLANTUML_DOT`. Never looked up on PATH: a
    # Graphviz bump moves every layout, so the pin is part of
    # conformance. Empty in a build that had none.
    PINNED = {{ env("BURL_PLANTUML_DOT") || "" }}

    # A node to place: its color id, its size in px, the cluster it is
    # declared in (its color id), or nil at the top level, and its dot
    # shape: `Rect` for every description entity; `Rounded` (a state) and
    # `Circle` (a state diagram's start and end), as `SvekNode` writes a
    # state diagram's (plan 1355; captured off 1.2026.8's stdin to dot).
    # `Ellipse` is a use case (12 S52), read back as a circle is.
    # `Hexagon` is a leaf `hexagon` (12 S55), read back by its polygon, which
    # is kept: the jar draws dot's own.
    # `Diamond` is a state diagram's `<<choice>>` (S6; w14's capture), read
    # back by its polygon, as a rect is. `Table` is a plaintext node of one
    # cell on a background in its color, read back by that background: a
    # state diagram's `json` entity (S13; w36's capture,
    # `ShapeType.RECTANGLE_HTML_FOR_PORTS`).
    enum Shape
      Rect
      Rounded
      Circle
      Ellipse
      Diamond
      Hexagon
      Table
    end

    # Where a node sits in its cluster: a state diagram's entry and exit
    # points, pins and expansion nodes (plan 1355 S9) are `Input`, ranked
    # first, or `Output`, ranked last (`EntityPosition.getInputs`,
    # `getOutputs`); every other node is `Normal`.
    enum Position
      Normal
      Input
      Output
    end

    # `port_p`: an edge names the node's port `P` (`usePortP`: an entry or
    # exit point). `port_pad`: the node is a plaintext table of a port
    # cell, padded by rows this wide (`SvekNode.appendLabelHtmlSpecialForPortHtml`).
    # `together`: the index of the top-level `together { }` block a class diagram's node
    # is declared in (formal-spec 14 T4), or nil. `shield`: a class's margins left, right,
    # top and bottom for its links' roles (14 S18): the node is a plaintext table whose
    # middle cell, port `h`, is the box, and its links name that port (`SvekNode.appendHtml`).
    record Node, id : Int32, w : Float64, h : Float64, cluster : Int32? = nil, shape : Shape = Shape::Rect,
      position : Position = Position::Normal, port_p : Bool = false, port_pad : Int32? = nil, together : Int32? = nil,
      shield : {Float64, Float64, Float64, Float64}? = nil,
      ports : Array({String, Float64, Float64})? = nil

    # An edge to route: its ends' node ids, as dot gets them (an `UP` or
    # `LEFT` link's ends swapped), its color id (the label's is the next
    # one), its label's placeholder size in px, or nil for a hidden link,
    # which has none, its `minlen`, whether it is inverted, and whether it
    # is one of the invisible edges Svek adds to arrange unlinked entities
    # (`invis`: `style=invis`, routed by dot and never drawn; 12 S14). `tail_w`..`head_h`:
    # a class link's cardinalities at dot's tail and head, written as `taillabel` and
    # `headlabel` tables in the next two color ids (`SvekEdge.appendLine`; 14 S16).
    record Edge, from : Int32, to : Int32, id : Int32, label_w : Float64?, label_h : Float64?,
      minlen : Int32 = 1, inverted : Bool = false, invis : Bool = false,
      tail_w : Float64? = nil, tail_h : Float64? = nil, head_w : Float64? = nil, head_h : Float64? = nil,
      from_port : String? = nil, to_port : String? = nil, sametail : String? = nil

    # A boundary to draw around its members (12 S13): its color id (its
    # title table's is the next one), the cluster it is nested in, and its
    # title table's sides, already truncated as Svek writes them.
    # `za`, a state diagram's (plan 1355 S4), is the entity number of a
    # cluster a link ends on: dot gets a point `zaent<za>` for the link to
    # end at, inside `a` and `i` wrappers (`ClusterDotString`, captured on
    # svg/id state_03 and state_05). An edge names that point by `-za`.
    # `uid`, a state diagram's, is the cluster's entity number, which a
    # cluster with positioned nodes names its placeholder point by
    # (`ClusterDotString.empty`) when no normal node of its own is written.
    # `ported`: a composite component with ports (12 S43; `ClusterDotString.hasPort`):
    # each rank chained to the title's point, which carries the title in an `ee` cluster
    # with no label.
    # `untitled`: an anonymous body (12 S50), written with an empty label and
    # no title table.
    record Cluster, id : Int32, parent : Int32?, title_w : Int32, title_h : Int32, za : Int32? = nil, uid : Int32 = 0,
      ported : Bool = false, untitled : Bool = false

    # The first color id Svek hands out (`DotStringFactory`'s counter
    # starts at 2) and what the root group takes before the first node.
    FIRST_NODE = 6

    # The ids a cluster takes: its stroke, its title, and two for notes
    # (`Cluster.java:162-165`, read at 149874a).
    CLUSTER_IDS = 4

    # Svek's `%6.6f` of a px length in inches (`SvekUtils.pixelToInches`).
    def self.inches(px : Float64) : String
      "%.6f" % (px / 72)
    end

    # The graph's text (12 T2, T13-T15, captured off 1.2026.8's stdin to
    # dot), in `DotStringFactory`'s order (`DotStringFactory.java:184-193`,
    # read at 149874a): the header; the top level's first nodes (each that
    # starts an inverted link, latest link first, once per link); the
    # edges of `minlen` 0; the top level's other nodes, then each
    # top-level cluster with its members in the same order; then the other
    # edges. Each label is an empty fixed-size table whose sides are the
    # label's size truncated. `seps` false leaves out `nodesep` and
    # `ranksep`, as a state diagram's inner run writes it (plan 1355 S3;
    # captured on svg/id state_02: dot's own defaults apply there).
    def self.text(nodes : Array(Node), edges : Array(Edge), clusters : Array(Cluster) = [] of Cluster, left_to_right : Bool = false,
                  seps : Bool = true, ranksep : Float64? = nil) : String
      String.build do |io|
        io << "digraph unix {\n"
        if seps
          io << "nodesep=" << inches(35.0) << ";\n"
          io << "ranksep=" << inches(ranksep || 60.0) << ";\n"
        end
        io << "remincross=true;\n"
        io << "searchsize=500;\n"
        io << "rankdir=LR;\n" if left_to_right
        firsts = members(io, nil, nodes, edges)
        # The port each edge names on a node: `P` on an entry or exit point, `h` on a
        # shielded class (`SvekNode.appendHtml`).
        ports = {} of Int32 => String
        nodes.each { |n| ports[n.id] = ":P" if n.port_p; ports[n.id] = ":h" if n.shield }
        edges.each { |e| edge(io, e, ports) if e.minlen == 0 }
        nodes.each { |n| node(io, n) if n.cluster.nil? && n.together.nil? && !firsts.includes?(n.id) }
        # A class diagram's `together` blocks, after the top level's other nodes: each a
        # subgraph of the root cluster, whose id is 2 (`Cluster.printTogether`, a00eddaf;
        # c2-w56's capture).
        nodes.compact_map(&.together).uniq!.sort!.each do |k|
          io << "subgraph cluster2t" << k << " {\n"
          nodes.each { |n| node(io, n) if n.cluster.nil? && n.together == k && !firsts.includes?(n.id) }
          io << "}\n"
        end
        clusters.each { |c| cluster(io, c, nodes, edges, clusters) if c.parent.nil? }
        edges.each { |e| edge(io, e, ports) unless e.minlen == 0 }
        io << "\n}"
      end
    end

    # The nodes of `cluster` (nil: the top level) that start an inverted
    # link, written latest link first, once per link (`Cluster.java:195-216`
    # adds each at the front); returns their ids.
    private def self.members(io : IO, cluster : Int32?, nodes : Array(Node), edges : Array(Edge)) : Array(Int32)
      firsts = [] of Int32
      edges.reverse_each do |e|
        next unless e.inverted
        n = nodes.find { |x| x.id == e.from } || next
        next unless n.cluster == cluster && n.position.normal?
        node(io, n)
        firsts << n.id
      end
      firsts
    end

    # A node's name, or a cluster's point's for a negative id (`za`).
    private def self.point(id : Int32) : String
      id < 0 ? "zaent#{(-id).to_s.rjust(4, '0')}" : "sh#{id.to_s.rjust(4, '0')}"
    end

    private def self.edge(io : IO, e : Edge, ports : Hash(Int32, String) = {} of Int32 => String) : Nil
      io << point(e.from) << (e.from_port.try { |p| ":#{p}" } || ports.fetch(e.from, "")) << "->"
      io << point(e.to) << (e.to_port.try { |p| ":#{p}" } || ports.fetch(e.to, ""))
      io << "[arrowtail=none,arrowhead=none,minlen=" << e.minlen << ",color=\"" << colour(e.id) << "\""
      if (w = e.label_w) && (h = e.label_h)
        io << ",label="
        table(io, e.id + 1, w.to_i, h.to_i)
      end
      if (w = e.tail_w) && (h = e.tail_h)
        io << ",taillabel="
        table(io, e.id + 2, w.to_i, h.to_i)
      end
      if (w = e.head_w) && (h = e.head_h)
        io << ",headlabel="
        table(io, e.id + 3, w.to_i, h.to_i)
      end
      io << ",style=invis" if e.invis
      # A class diagram's grouped extension links (14 S36): one tail, after `style`.
      e.sametail.try { |t| io << ",sametail=" << t }
      io << "];\n"
    end

    private def self.node(io : IO, n : Node) : Nil
      if rows = n.ports
        port_rows(io, n, rows)
        return
      end
      if pad = n.port_pad
        port_table(io, n, pad)
        return
      end
      if s = n.shield
        shielded(io, n, s)
        return
      end
      # Its width as Java prints the double, its height truncated, two
      # spaces before FIXEDSIZE, and a blank line after it, as w36's
      # capture writes them (`SvekNode.appendLabelHtmlSpecialForLink` ends
      # its line, then `appendShape` ends another).
      if n.shape.table?
        io << "sh" << n.id.to_s.rjust(4, '0') << " [shape=plaintext,label=<<TABLE BGCOLOR=\"" << colour(n.id)
        io << "\" BORDER=\"0\" CELLBORDER=\"0\" CELLSPACING=\"0\" CELLPADDING=\"0\"><TR><TD  FIXEDSIZE=\"TRUE\" WIDTH=\""
        io << n.w << "\" HEIGHT=\"" << n.h.to_i << "\"></TD></TR></TABLE>>];\n\n"
        return
      end
      shape = case n.shape
              in .rect?    then "shape=rect"
              in .rounded? then "shape=rect,style=rounded"
              in .circle?  then "shape=circle"
              in .ellipse? then "shape=ellipse"
              in .diamond? then "shape=diamond"
              in .hexagon? then "shape=hexagon"
              in .table?   then raise "unreachable: a table node is written above"
              end
      io << "sh" << n.id.to_s.rjust(4, '0') << " [" << shape << ",label=\"\",width=" << inches(n.w) << ",height=" << inches(n.h)
      io << ",color=\"" << colour(n.id) << "\"];\n"
    end

    # An entry or exit point whose label is wider than 40: a plaintext
    # table whose middle cell is the port `P`, the node's size, between
    # two padding rows (plan 1355 S9; captured on w15).
    private def self.port_table(io : IO, n : Node, pad : Int32) : Nil
      row = "<TR><TD WIDTH=\"#{pad}\" HEIGHT=\"1\" COLSPAN=\"3\"></TD></TR>"
      io << "sh" << n.id.to_s.rjust(4, '0') << " [shape=plaintext,label=<<TABLE BORDER=\"0\" CELLBORDER=\"0\" CELLSPACING=\"0\" CELLPADDING=\"0\">"
      io << row << "<TR><TD></TD><TD FIXEDSIZE=\"TRUE\" PORT=\"P\"  BORDER=\"1\" COLOR=\"" << colour(n.id) << "\" WIDTH=\""
      io << n.w.to_i << "\" HEIGHT=\"" << n.h.to_i << "\"></TD><TD></TD></TR>" << row << "</TABLE>>];\n"
    end

    # A class with margins for its roles (14 S18; c5-w86's capture): a 3 by 3 table of
    # empty cells round the box's cell, port `h`, filled in the node's color, the sides
    # and the box's size as Java prints the doubles (text widths are Java2D floats, so most
    # print as floats widened; c5-qualified002's widened Shop does not), and a
    # blank line after it (`SvekNode.appendHtml`, `appendLabelHtml`).
    private def self.shielded(io : IO, n : Node, s : {Float64, Float64, Float64, Float64}) : Nil
      x1, x2, y1, y2 = s
      td = ->(w : Float64, h : Float64) { "<TD FIXEDSIZE=\"TRUE\" WIDTH=\"#{w}\" HEIGHT=\"#{h}\"></TD>" }
      io << "sh" << n.id.to_s.rjust(4, '0') << " [shape=plaintext,label=<<TABLE BORDER=\"0\" CELLBORDER=\"0\" CELLSPACING=\"0\" CELLPADDING=\"0\">"
      io << "<TR><TD></TD>" << td.call(1.0, y1) << "<TD></TD></TR>"
      io << "<TR>" << td.call(x1, 1.0) << "<TD BGCOLOR=\"" << colour(n.id) << "\" FIXEDSIZE=\"TRUE\" WIDTH=\""
      io << n.w << "\" HEIGHT=\"" << n.h << "\" PORT=\"h\"></TD>" << td.call(x2, 1.0) << "</TR>"
      io << "<TR><TD></TD>" << td.call(1.0, y2) << "<TD></TD></TR>"
      io << "</TABLE>>];\n\n"
    end

    private def self.table(io : IO, id : Int32, w : Int32, h : Int32) : Nil
      io << "<<TABLE BGCOLOR=\"" << colour(id) << "\" FIXEDSIZE=\"TRUE\" WIDTH=\"" << w << "\" HEIGHT=\"" << h
      io << "\"><TR><TD></TD></TR></TABLE>>"
    end

    # A cluster as `ClusterDotString` writes it: inside two invisible
    # protection clusters (`p0`, `p1`), its members (its first nodes, then
    # the rest), then its own nested clusters.
    # A cluster a link ends on (`za`) adds an `a` wrapper outside, its
    # point and an `i` wrapper inside (svg/id state_03).
    private def self.cluster(io : IO, c : Cluster, nodes : Array(Node), edges : Array(Edge), clusters : Array(Cluster)) : Nil
      if nodes.any? { |n| n.cluster == c.id && !n.position.normal? }
        positioned_cluster(io, c, nodes, edges, clusters)
        return
      end
      io << "subgraph cluster" << c.id << "a {label=\"\";" if c.za
      io << "subgraph cluster" << c.id << "p0 {label=\"\";subgraph cluster" << c.id << " {style=solid;color=\"" << colour(c.id)
      if c.untitled
        io << "\";label=\"\";\n"
      else
        io << "\";labeljust=\"c\";label="
        table(io, c.id + 1, c.title_w, c.title_h)
        io << ";\n"
      end
      if za = c.za
        io << point(-za) << " [shape=point,width=.01,label=\"\"];subgraph cluster" << c.id << "i {label=\"\";"
      end
      io << "subgraph cluster" << c.id << "p1 {label=\"\";\n"
      firsts = members(io, c.id, nodes, edges)
      nodes.each { |n| node(io, n) if n.cluster == c.id && !firsts.includes?(n.id) }
      clusters.each { |k| cluster(io, k, nodes, edges, clusters) if k.parent == c.id }
      io << (c.za ? "\n}}}}}\n" : "\n}}}\n")
    end

    # A cluster with positioned nodes (plan 1355 S9; `ClusterDotString`,
    # read at a00edda, captured on w15 and scxml state3): no protections;
    # its inputs ranked `source` and its outputs `sink`, each rank's nodes
    # after it; its title and other members in a nested `ee` cluster, with
    # a placeholder point when no normal node of its own is written there.
    # Nothing links to such a cluster itself (refused by the state subset).
    private def self.positioned_cluster(io : IO, c : Cluster, nodes : Array(Node), edges : Array(Edge), clusters : Array(Cluster)) : Nil
      io << "subgraph cluster" << c.id << " {style=solid;color=\"" << colour(c.id) << "\";labeljust=\"c\";"
      {Position::Input, Position::Output}.each do |pos|
        ranked = nodes.select { |n| n.cluster == c.id && n.position == pos }
        next if ranked.empty?
        io << "{rank=" << (pos.input? ? "source" : "sink") << ";"
        ranked.each { |n| io << "sh" << n.id.to_s.rjust(4, '0') << ";" }
        io << "}\n"
        ranked.each { |n| node(io, n) }
        io << "\n"
        next unless c.ported
        io << ranked.map { |n| point(n.id) }.join("->") << " [arrowhead=none];\n"
        io << point(ranked.last.id) << "->" << point(-c.uid) << ";\n"
      end
      io << "subgraph cluster" << c.id << "ee {label="
      c.ported ? (io << %("")) : table(io, c.id + 1, c.title_w, c.title_h)
      io << ";\n"
      firsts = members(io, c.id, nodes, edges)
      rest = nodes.select { |n| n.cluster == c.id && n.position.normal? && !firsts.includes?(n.id) }
      rest.each { |n| node(io, n) }
      clusters.each { |k| cluster(io, k, nodes, edges, clusters) if k.parent == c.id }
      if c.ported
        io << point(-c.uid) << " [shape=rect,width=.01,height=.01,label="
        table(io, c.id + 1, c.title_w, c.title_h)
        io << "];"
      elsif rest.empty?
        io << point(-c.uid) << " [shape=point,width=.01,label=\"\"];"
      end
      io << "\n}}\n"
    end

    def self.colour(id : Int32) : String
      "#%06X" % id
    end

    # dot's SVG for `text`, or a refusal naming dot's exit. 1.2026.8 does
    # not check dot's exit status and parses its merged stderr as SVG,
    # which fails, and then draws its crash page (12 T9); burl refuses by
    # name instead.
    def self.run(text : String, dot : String = PINNED) : String
      raise Render::Refused.new("a description diagram, in a build with no pinned Graphviz dot") if dot.empty?
      svg, err = IO::Memory.new, IO::Memory.new
      begin
        status = Process.run(dot, ["-Tsvg"], input: IO::Memory.new(text), output: svg, error: err)
      rescue File::Error | IO::Error
        # A dot path that is missing or will not run is refused like no
        # dot at all, not raised out of the CLI.
        raise Render::Refused.new("a description diagram, with no Graphviz dot that runs at #{dot}")
      end
      unless status.success?
        first = err.to_s.lines.first?.try(&.strip) || ""
        how = if sig = status.exit_signal?
                "killed by signal #{sig.value}, SIG#{sig}"
              else
                "exit #{status.exit_code}"
              end
        raise Render::Refused.new("a layout Graphviz dot gave up on (#{how}: #{first})")
      end
      svg.to_s
    end

    # What dot placed, in dot's own coordinates (y up from the bottom
    # edge, so negative): each node's polygon's minimum corner, each
    # edge's path, each label's placeholder's minimum corner, and the
    # canvas height the read-back flips y by.
    class Placement
      getter height : Int32
      getter nodes = {} of Int32 => {Float64, Float64}
      getter paths = {} of Int32 => Array({Float64, Float64})
      getter labels = {} of Int32 => {Float64, Float64}
      # A class link's tail and head label tables' minimum corners (14 S16).
      getter tails = {} of Int32 => {Float64, Float64}
      getter heads = {} of Int32 => {Float64, Float64}
      # Each cluster's frame: its minimum corner and its far one.
      getter clusters = {} of Int32 => {Float64, Float64, Float64, Float64}
      # Each cluster's title table's minimum corner (`xyTitle`), which a
      # state cluster's title is drawn at (plan 1355 S4).
      getter titles = {} of Int32 => {Float64, Float64}
      # A hexagon leaf's polygon as dot drew it (12 S55), which the jar draws.
      getter polygons = {} of Int32 => Array({Float64, Float64})

      def initialize(@height)
      end
    end

    POINTS = /points="([^"]*)"/
    NUMBER = /-?\d+(?:\.\d+)?/

    # The placements in dot's SVG, by color id (`SvgResult` finds each
    # element by `indexOf` on its color): a node's or an edge's stroke, a
    # label's fill. The canvas height is the integer of `height="…pt"`.
    # Each id is matched in either case: the `.dot` text writes `#00000C`,
    # as Svek does, and dot 15.1.0 writes it back as `#00000c`.
    def self.read(svg : String, nodes : Array(Node), edges : Array(Edge), clusters : Array(Cluster) = [] of Cluster) : Placement
      h = svg[/<svg[^>]*\sheight="(\d+)pt"/m, 1]? || raise Render::Refused.new("a Graphviz SVG with no height")
      pl = Placement.new(h.to_i)
      nodes.each do |n|
        missing = "a node whose color id #{colour(n.id)} burl found nowhere in dot's SVG"
        pl.nodes[n.id] = case n.shape
                         in .rect?, .diamond?
                           # A shielded class's box is its port cell, filled in its color, and a class
                           # with member ports a table in it (14 S27).
                           tag = (n.shield || n.ports ? svg[/<polygon fill="#{colour(n.id)}" stroke="[^"]*" points="[^"]*"/i]? : svg[/<polygon fill="none" stroke="#{colour(n.id)}" points="[^"]*"/i]?) || raise Render::Refused.new(missing)
                           min_corner(points(tag[POINTS, 1]))
                         in .hexagon?
                           tag = svg[/<polygon fill="none" stroke="#{colour(n.id)}" points="[^"]*"/i]? || raise Render::Refused.new(missing)
                           pl.polygons[n.id] = points(tag[POINTS, 1])
                           min_corner(pl.polygons[n.id])
                         in .table?
                           tag = svg[/<polygon fill="#{colour(n.id)}" stroke="[^"]*" points="[^"]*"/i]? || raise Render::Refused.new(missing)
                           min_corner(points(tag[POINTS, 1]))
                         in .rounded?
                           # dot draws a rounded box as one path, its
                           # corners as curves inside the box.
                           d = svg[/<path fill="none" stroke="#{colour(n.id)}" d="([^"]*)"/i, 1]? || raise Render::Refused.new(missing)
                           min_corner(points(d))
                         in .circle?, .ellipse?
                           num = NUMBER.source
                           m = svg.match(/<ellipse fill="none" stroke="#{colour(n.id)}" cx="(#{num})" cy="(#{num})" rx="(#{num})" ry="(#{num})"/i) || raise Render::Refused.new(missing)
                           {m[1].to_f - m[3].to_f, m[2].to_f - m[4].to_f}
                         end
      end
      edges.each do |e|
        next if e.invis # dot draws no path for it
        d = svg[/<path fill="none" stroke="#{colour(e.id)}" d="([^"]*)"/i, 1]? || raise Render::Refused.new("an edge whose color id #{colour(e.id)} burl found nowhere in dot's SVG")
        pl.paths[e.id] = d.scan(NUMBER).map(&.[0].to_f).each_slice(2).map { |p| {p[0], p[1]} }.to_a
        {e.tail_w ? e.id + 2 : nil, e.head_w ? e.id + 3 : nil}.each_with_index do |id, k|
          next unless id
          tag = svg[/<polygon fill="#{colour(id)}" stroke="none" points="[^"]*"/i]? || raise Render::Refused.new("an edge's end label whose color id #{colour(id)} burl found nowhere in dot's SVG")
          (k == 0 ? pl.tails : pl.heads)[e.id] = min_corner(points(tag[POINTS, 1]))
        end
        next unless e.label_w
        tag = svg[/<polygon fill="#{colour(e.id + 1)}" stroke="none" points="[^"]*"/i]? || raise Render::Refused.new("an edge label whose color id #{colour(e.id + 1)} burl found nowhere in dot's SVG")
        pl.labels[e.id] = min_corner(points(tag[POINTS, 1]))
      end
      # A cluster's frame is the first polygon stroked in its color
      # (`DotStringFactory.java:414-423`); its title table comes after it.
      clusters.each do |c|
        tag = svg[/<polygon fill="none" stroke="#{colour(c.id)}" points="[^"]*"/i]? || raise Render::Refused.new("a cluster whose color id #{colour(c.id)} burl found nowhere in dot's SVG")
        ps = points(tag[POINTS, 1])
        pl.clusters[c.id] = {ps.min_of(&.[0]), ps.min_of(&.[1]), ps.max_of(&.[0]), ps.max_of(&.[1])}
        if t = svg[/<polygon fill="#{colour(c.id + 1)}" stroke="none" points="[^"]*"/i]?
          pl.titles[c.id] = min_corner(points(t[POINTS, 1]))
        end
      end
      pl
    end

    private def self.points(s : String) : Array({Float64, Float64})
      s.scan(NUMBER).map(&.[0].to_f).each_slice(2).map { |p| {p[0], p[1]} }.to_a
    end

    private def self.min_corner(ps : Array({Float64, Float64})) : {Float64, Float64}
      {ps.min_of(&.[0]), ps.min_of(&.[1])}
    end
  end
end

module PlantUML::Description
  module Dot
    # A class whose members links end on (`SvekNode.appendLabelHtmlSpecialForLink`;
    # formal-spec 14 S27): a plaintext table in the node's color, one row per port at
    # its member's place, `p` and the md5 of the member's name as written, with a row
    # for each gap before it and one for the rest, each as tall as its int part.
    private def self.port_rows(io : IO, n : Node, rows : Array({String, Float64, Float64})) : Nil
      tr = ->(h : Int32, port : String?) do
        if h > 0
          io << "<TR><TD  FIXEDSIZE=\"TRUE\" WIDTH=\"" << n.w << "\" HEIGHT=\"" << h << "\""
          port.try { |p| io << " PORT=\"" << p << "\"" }
          io << "></TD></TR>"
        end
      end
      io << "sh" << n.id.to_s.rjust(4, '0') << " [shape=plaintext,label=<<TABLE BGCOLOR=\"" << colour(n.id)
      io << "\" BORDER=\"0\" CELLBORDER=\"0\" CELLSPACING=\"0\" CELLPADDING=\"0\">"
      sum = 0
      rows.sort_by { |(_, at, _)| at }.each do |(id, at, h)|
        missing = (at - sum).to_i
        tr.call(missing, nil)
        sum += missing
        tr.call(h.to_i, id)
        sum += h.to_i
      end
      tr.call((n.h - sum).to_i, nil)
      # A blank line after it, as `appendShape` ends another (c9-w69's capture).
      io << "</TABLE>>];\n\n"
    end
  end
end
