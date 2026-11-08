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

    # A node to place: its color id and its size in px.
    record Node, id : Int32, w : Float64, h : Float64

    # An edge to route: its ends' node ids, its color id (the label's is
    # the next one) and its label's placeholder size in px.
    record Edge, from : Int32, to : Int32, id : Int32, label_w : Float64, label_h : Float64

    # The first color id Svek hands out (`DotStringFactory`'s counter
    # starts at 2) and what the root group takes before the first node.
    FIRST_NODE = 6

    # Svek's `%6.6f` of a px length in inches (`SvekUtils.pixelToInches`).
    def self.inches(px : Float64) : String
      "%.6f" % (px / 72)
    end

    # The graph's text (12 T2, captured off 1.2026.8's stdin to dot): the
    # header, the nodes in order, then the edges, each label an empty
    # fixed-size table whose sides are the label's size truncated.
    def self.text(nodes : Array(Node), edges : Array(Edge)) : String
      String.build do |io|
        io << "digraph unix {\n"
        io << "nodesep=" << inches(35.0) << ";\n"
        io << "ranksep=" << inches(60.0) << ";\n"
        io << "remincross=true;\n"
        io << "searchsize=500;\n"
        nodes.each do |n|
          io << "sh" << n.id.to_s.rjust(4, '0') << " [shape=rect,label=\"\",width=" << inches(n.w) << ",height=" << inches(n.h)
          io << ",color=\"" << colour(n.id) << "\"];\n"
        end
        edges.each do |e|
          io << "sh" << e.from.to_s.rjust(4, '0') << "->sh" << e.to.to_s.rjust(4, '0')
          io << "[arrowtail=none,arrowhead=none,minlen=1,color=\"" << colour(e.id) << "\",label=<<TABLE BGCOLOR=\""
          io << colour(e.id + 1) << "\" FIXEDSIZE=\"TRUE\" WIDTH=\"" << e.label_w.to_i << "\" HEIGHT=\"" << e.label_h.to_i
          io << "\"><TR><TD></TD></TR></TABLE>>];\n"
        end
        io << "\n}"
      end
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
      status = Process.run(dot, ["-Tsvg"], input: IO::Memory.new(text), output: svg, error: err)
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
    def self.read(svg : String, nodes : Array(Node), edges : Array(Edge)) : Placement
      h = svg[/<svg[^>]*\sheight="(\d+)pt"/m, 1]? || raise Render::Refused.new("a Graphviz SVG with no height")
      pl = Placement.new(h.to_i)
      nodes.each do |n|
        tag = svg[/<polygon fill="none" stroke="#{colour(n.id)}" points="[^"]*"/i]? || raise Render::Refused.new("a node whose color id #{colour(n.id)} burl found nowhere in dot's SVG")
        pl.nodes[n.id] = min_corner(points(tag[POINTS, 1]))
      end
      edges.each do |e|
        d = svg[/<path fill="none" stroke="#{colour(e.id)}" d="([^"]*)"/i, 1]? || raise Render::Refused.new("an edge whose color id #{colour(e.id)} burl found nowhere in dot's SVG")
        pl.paths[e.id] = d.scan(NUMBER).map(&.[0].to_f).each_slice(2).map { |p| {p[0], p[1]} }.to_a
        tag = svg[/<polygon fill="#{colour(e.id + 1)}" stroke="none" points="[^"]*"/i]? || raise Render::Refused.new("an edge label whose color id #{colour(e.id + 1)} burl found nowhere in dot's SVG")
        pl.labels[e.id] = min_corner(points(tag[POINTS, 1]))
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
