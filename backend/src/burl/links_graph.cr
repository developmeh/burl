require "./notes"
require "./wiki_links"
require "./link_identity"

module Burl
  # One graph over the two structures burl keeps and never used to show
  # together (ADR-0030, ticket #274): the tree (`notes.parent_id`,
  # authored containment) and the links table (authored association) —
  # plus the absences both of those hide, as *virtual* nodes.
  #
  # Built entirely at read time. Nothing here is stored, so nothing here
  # can drift: tree edges are derived from `parent_id` per call, shadow
  # edges are re-read from the bodies per call, and two calls against an
  # unchanged database return identical bytes. ADR-0030's storage
  # contract says a cache table may appear the day a second consumer
  # wants this answer; until then this module *is* the definition.
  #
  # ## Nodes are keyed by stable id, not rowid
  #
  # Edges name their endpoints by `stable_id`, because a virtual note has
  # no rowid to name — it is not a row. The `nodes` list carries the
  # mapping back: a real node has its `id` (what every other MCP tool
  # takes) beside its stable id, a virtual one has `id: nil` and
  # `virtual: true`. Consumers that only follow real notes filter on
  # that flag; nothing forces them to know about derivation.
  #
  # ## The three edge kinds, never conflated
  #
  #   - `tree` — parent to child, derived from `parent_id`, carrying the
  #     sibling `ordinal` (0-based, in `sort_key` order — the identical
  #     order `Notes#children`'s `ORDER BY sort_key` draws, which is the
  #     app's reading order) so the graph preserves it.
  #   - `link` — authored and resolved: a `links` row of kind `ref`,
  #     exactly what `burl_links_out` reports today.
  #   - `shadow` — authored and unresolved: a `[[link]]` whose target no
  #     note carries. The dst is a virtual node. There is deliberately
  #     no `broken` kind and no null dst — a link to a note nobody has
  #     written is a link to a note nobody has written *yet* (ADR-0030).
  #
  # ## What a shadow's target is
  #
  # An **unbound** unresolved link derives its target's identity:
  # `LinkIdentity.derived_stable_id` over the same resolution key
  # `Notes#resolve_title` judges by, so every spelling that would
  # resolve to one note once written is one virtual node now — two
  # notes writing `[[Beamlet]]` and `[[beamlet]]` are two shadow edges
  # into a single node, which is ADR-0030's hub-as-fan-in, unbuilt.
  #
  # A **bound** link whose id resolves to nothing (target deleted, or
  # written on a device that has not synced) is unresolved too, and it
  # would be dishonest to hide it — hiding unresolved links is the
  # exact habit ADR-0030 calls out in the old tools. But its identity
  # is not derived: the author already wrote the minted id down, and
  # deriving a second identity from the text half would re-guess what
  # binding exists to pin. So its virtual node carries the *authored*
  # id, `virtual: true`, and the link text as its title.
  #
  # ## Determinism, spelled out because specs hold it
  #
  # Nodes: real ones by rowid ascending, then virtual ones by stable id.
  # Edges: `tree` (by parent rowid, then ordinal), then `link` (by src,
  # then dst rowid), then `shadow` (by src rowid, then the order the
  # body authors its links, first mention per target). A virtual
  # node's title is the first spelling encountered scanning notes in
  # rowid order and each body left to right — a function of the
  # database, not of hash order or query timing. Shadow edges dedupe on
  # `{src, dst}`: a body mentioning the same missing target twice (or
  # under two foldings of one title) is one edge, mirroring how
  # `Notes#sync_links!` keeps one `links` row per resolved pair.
  module LinksGraph
    record Node,
      stable_id : String,
      id : Int64?,
      parent_id : Int64?,
      title : String,
      virtual : Bool

    record Edge,
      kind : String,
      src : String,
      dst : String,
      ordinal : Int32? = nil

    record Graph,
      nodes : Array(Node),
      edges : Array(Edge)

    # The whole database as one graph.
    def self.build(notes : Notes) : Graph
      Builder.new(notes).whole
    end

    # The neighbourhood of one note: everything within `depth` hops of
    # `root` following any edge kind in either direction, plus the
    # root's full ancestor chain — "where does this note sit" needs the
    # path down to it as much as the links out of it, which is the two
    # halves Paul's brief for the tool names. Edges are every edge both
    # of whose endpoints made it in, not only the ones a traversal
    # happened to walk.
    def self.around(notes : Notes, root : Int64, depth : Int32) : Graph
      Builder.new(notes).around(root, depth)
    end

    private class Builder
      @all : Array(Note)
      @by_id : Hash(Int64, Note)
      @real : Hash(String, Note)
      @virtuals : Hash(String, Node)
      @edges : Array(Edge)

      def initialize(notes : Notes)
        @all = notes.all.sort_by!(&.id)
        @by_id = @all.index_by(&.id)
        @real = @all.index_by(&.stable_id)
        @virtuals = {} of String => Node
        @edges = [] of Edge
        collect_tree_edges
        collect_link_edges(notes)
        collect_shadow_edges
      end

      def whole : Graph
        Graph.new(nodes_for(nil), @edges)
      end

      def around(root : Int64, depth : Int32) : Graph
        root_note = @by_id[root]
        keep = reachable_from(root_note.stable_id, depth)

        # The ancestor chain, always whole: it is bounded by the tree's
        # height and it is the half of "where am I" a hop budget spent
        # on links would otherwise crowd out.
        ancestor = root_note
        while parent_id = ancestor.parent_id
          ancestor = @by_id[parent_id]
          keep << ancestor.stable_id
        end

        Graph.new(
          nodes_for(keep),
          @edges.select { |edge| keep.includes?(edge.src) && keep.includes?(edge.dst) })
      end

      # Every stable id within `depth` undirected hops of `start`.
      private def reachable_from(start : String, depth : Int32) : Set(String)
        adjacency = Hash(String, Array(String)).new { |hash, key| hash[key] = [] of String }
        @edges.each do |edge|
          adjacency[edge.src] << edge.dst
          adjacency[edge.dst] << edge.src
        end

        seen = Set{start}
        frontier = [start]
        depth.times do
          break if frontier.empty?
          frontier = frontier.flat_map { |sid| adjacency[sid]? || [] of String }
            .select { |sid| seen.add?(sid) }
        end
        seen
      end

      # The node list, in the documented order, restricted to `keep`
      # when given.
      private def nodes_for(keep : Set(String)?) : Array(Node)
        nodes = [] of Node
        @all.each do |note|
          next if keep && !keep.includes?(note.stable_id)
          nodes << Node.new(note.stable_id, note.id, note.parent_id, note.title, virtual: false)
        end
        @virtuals.keys.sort!.each do |sid|
          next if keep && !keep.includes?(sid)
          nodes << @virtuals[sid]
        end
        nodes
      end

      private def collect_tree_edges : Nil
        children = Hash(Int64, Array(Note)).new { |hash, key| hash[key] = [] of Note }
        @all.each do |note|
          if parent_id = note.parent_id
            children[parent_id] << note
          end
        end
        children.keys.sort!.each do |parent_id|
          parent = @by_id[parent_id]
          # `{sort_key, id}` rather than `sort_key` alone, the same total
          # order `HtmlExport::Site` settles on: sibling keys are unique
          # in practice (the device suffix), and the rowid tie-break
          # keeps the ordinal deterministic even against a hand-written
          # duplicate.
          siblings = children[parent_id].sort_by! { |note| {note.sort_key, note.id} }
          siblings.each_with_index do |child, ordinal|
            @edges << Edge.new("tree", parent.stable_id, child.stable_id, ordinal)
          end
        end
      end

      private def collect_link_edges(notes : Notes) : Nil
        notes.ref_links.each do |(src_id, dst_id)|
          # A saved view is no node, so its links are no edges.
          next unless @by_id.has_key?(src_id) && @by_id.has_key?(dst_id)
          @edges << Edge.new("link", @by_id[src_id].stable_id, @by_id[dst_id].stable_id)
        end
      end

      private def collect_shadow_edges : Nil
        seen = Set({String, String}).new
        @all.each do |note|
          WikiLinks.distinct(note.body).each do |ref|
            # An embed's id names a *line*, never a note (plan note 188):
            # asked as a note it always missed, and every embed drew a
            # virtual node named for its line. A live embed is a `link`
            # edge from `ref_links` since slice 2; a missing line names no
            # note that could be a shadow.
            next if ref.transclude
            dst = shadow_target(ref)
            next unless dst
            @edges << Edge.new("shadow", note.stable_id, dst) if seen.add?({note.stable_id, dst})
          end
        end
      end

      # The virtual node `ref` points at — registered as a side effect —
      # or nil when the link resolves and is not a shadow at all.
      #
      # Resolution here is the same rule `Notes#resolve_ref` applies,
      # answered against the in-memory indexes rather than one query per
      # ref: a bound link by its id and only its id, an unbound one by
      # `LinkIdentity.resolution_key` — literally the function
      # `Notes#resolve_title_row` judges with and derivation hashes, so
      # this module cannot call a target unresolved that resolution
      # would find (or vice versa).
      private def shadow_target(ref : WikiLinks::Ref) : String?
        if bound_id = ref.id
          return nil if @real.has_key?(bound_id)
          register_virtual(bound_id, ref.target)
        else
          key = LinkIdentity.resolution_key(ref.target)
          return nil if resolvable_keys.includes?(key)
          register_virtual(LinkIdentity.derived_stable_id(ref.target), ref.target)
        end
      end

      private def register_virtual(stable_id : String, title : String) : String
        @virtuals[stable_id] ||= Node.new(stable_id, nil, nil, title, virtual: true)
        stable_id
      end

      # Every real note's resolution key — what "this title resolves"
      # means when only existence matters and the oldest-id tie-break
      # does not.
      @resolvable_keys : Set(String)?

      private def resolvable_keys : Set(String)
        @resolvable_keys ||= @all.map { |note| LinkIdentity.resolution_key(note.title) }.to_set
      end
    end
  end
end
