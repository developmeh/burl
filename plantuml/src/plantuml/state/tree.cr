module PlantUML::State
  module Draw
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
          # A composite with ports is always a cluster (S9; scxml state4:
          # Somp, which nothing crosses, is one in its parent's run).
          ported = g.entities.any? { |e| e.parent == c && e.kind.port? }
          # A frame is a package, never laid out alone (`Entity.isAutarkic`,
          # read at a00eddaf; S13, probe p05: an uncrossed frame is a cluster).
          crossed || ported || g.frames.includes?(c) ? (@clusters << c) : (@runs << c)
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
  end
end
