module PlantUML::Description
  # A description element, as `rectangle "<label>" <<stereo>> as <alias>`
  # declares it (formal-spec 12 G2).
  # `group` is the alias of the boundary it is declared in, or nil at the
  # top level.
  # `shape` is its keyword: `rectangle`, `database` (C4's `*Db`), `queue`
  # (C4's `*Queue`; 12 S17), `person` (a Person under C4's
  # `SHOW_PERSON_OUTLINE`; 12 S20) or `actor` (under `SHOW_PERSON_PORTRAIT`;
  # 12 S21).
  # `tags` are the stereotypes C4's `$tags` writes ahead of the kind,
  # `<<t1>><<t2>><<container>>`, in source order (12 S19).
  # `stereos` are a plain component's `<<s>>`s, drawn above its name (12 S44).
  # `unknown`: a link end nothing declared, an interface until the source
  # ends, and then an actor in a diagram with a use case or an actor (12 G10).
  # `business`: an actor or a use case written with its `/` (12 S53, S54).
  # `color`: an actor's or a use case's own color, as written (12 S53).
  record Entity, alias : String, label : String, stereotype : String, line_number : Int32, group : String? = nil,
    shape : String = "rectangle", tags : Array(String) = [] of String, flattened : Bool = false,
    stereos : Array(String) = [] of String, unknown : Bool = false, business : Bool = false, color : String? = nil do
    # Every stereotype, tags first, in the order they are drawn. A lookup
    # takes the key written last over all of them (`Style#first`).
    def stereotypes : Array(String)
      tags + [stereotype]
    end

    # A plain diagram's element (12 G6, G8, G9, S43): a component, a node,
    # an interface or a port, or an actor or a use case outside C4 (12 G10).
    # A `database`, `storage`, `folder` or `frame`
    # leaf is one too (12 S49); C4's database carries its kind as a
    # stereotype and is not. So is a leaf-keyword symbol (12 G11); C4's
    # rectangle and queue carry a stereotype and are not.
    def plain? : Bool
      shape.in?("component", "node", "interface", "file", "card", "usecase", "note") || port? || (shape == "actor" && stereotype.empty?) ||
        (SHAPE_LEAVES.includes?(shape) && stereotype.empty?) || (LEAF_KINDS.includes?(shape) && stereotype.empty?)
    end

    # A composite component's port (12 S43): `port` and `portin` are
    # inputs, `portout` an output.
    def port? : Bool
      shape.in?("port", "portin", "portout")
    end
  end

  # A boundary, as `rectangle "<label>" <<kind>><<boundary>> as <alias> {`
  # opens it and `}` closes it (12 G5): a dot cluster. `parent` is the
  # boundary it is nested in, or nil.
  # `anonymous`: an untitled body, `cloud {` (12 S50), named `..1` as the
  # jar names it; a second is `..2` here, unmeasured.
  record Group, alias : String, label : String, stereotypes : Array(String), parent : String?, line_number : Int32,
    anonymous : Bool = false do
    # A plain component with a body (12 S35), or a node with one (12 S45),
    # not a C4 boundary.
    def composite? : Bool
      stereotypes == COMPOSITE || node_body? || package? || !body_shape.nil?
    end

    # A package (12 S46).
    def package? : Bool
      stereotypes == PACKAGE
    end

    # A `database`, `storage`, `folder` or `frame` body's shape (12 S49),
    # or a leaf-keyword symbol's (12 S57), or nil.
    def body_shape : String?
      return nil unless stereotypes.size == 1
      (SHAPE_LEAVES + Render::USymbol::BODIES).find { |s| stereotypes[0] == "#{s} {" }
    end

    # Drawn as a package's folder: a package, or a `folder` body (12 S46,
    # S49).
    def folder? : Bool
      package? || body_shape == "folder"
    end

    # A node with a body (12 S45).
    def node_body? : Bool
      stereotypes == NODE_BODY
    end
  end

  # A composite component's mark among a group's stereotypes (12 S35).
  COMPOSITE = ["component {"]
  # A node body's mark (12 S45).
  NODE_BODY = ["node {"]
  # A package's mark (12 S46).
  PACKAGE = ["package {"]
  # The shapes that are a leaf and a body alike (12 S49); a body's mark is
  # its shape and ` {`, as a package's is.
  SHAPE_LEAVES = %w(database storage folder frame cloud)

  # A relation, as `<from> -->> <to> : <label>` writes it (12 G3).
  # A plain component diagram's link (12 G6, S33) is `plain`: its `>` head
  # is the jar's plain arrow, not C4's `>>`, and `dotted` is `..>`.
  #
  # Its arrow (12 G3): `length` is its dashes (1 or more; `Lay_Distance`
  # writes more), `direction` its
  # word (`UP`, `DOWN`, `LEFT`, `RIGHT`) or nil, `head_to` and `head_from`
  # its `>>` and `<<`, and `hidden` a `[hidden]` link, which C4's `Lay_*`
  # write and which has no label.
  # `tags` are the stereotypes `$tags` writes after its far end, `a -->> b
  # <<t>> : x` (12 S19).
  record Link, from : String, to : String, label : String, line_number : Int32,
    length : Int32 = 2, direction : String? = nil, head_to : Bool = true, head_from : Bool = false, hidden : Bool = false,
    tags : Array(String) = [] of String, plain : Bool = false, dotted : Bool = false, body : Char = '-',
    paint : PlainPaint? = nil

  # A plain link's own style (12 S41): its colours, one path each, its
  # width, its dash and its label's colour, each nil where unwritten.
  record PlainPaint, colours : Array(String), width : Float64?, dash : Array(Float64)?, text : String?

  # A description diagram: the elements the shared frame, preprocessor and
  # skinparam reading produced (its `Diagram`), and its entities and links
  # in source order.
  class Graph
    getter diagram : Diagram
    getter entities : Array(Entity)
    getter links : Array(Link)
    getter groups : Array(Group)
    # `left to right direction` (C4's `LAYOUT_LEFT_RIGHT`): dot's `rankdir=LR`.
    getter? left_to_right : Bool
    # `hide stereotype` (C4's `HIDE_STEREOTYPE`, `LAYOUT_WITH_LEGEND` and
    # `SHOW_LEGEND`): no element or boundary measures or draws one (12 T17).
    getter? hide_stereotype : Bool

    # The aliases `hide` leaves laid out and undrawn (12 S34), and how many
    # elements were written before any `remove`: one written is laid out
    # without dot, one left by a `remove` is not.
    getter hidden : Set(String)
    getter written : Int32

    def initialize(@diagram, @entities, @links, @groups = [] of Group, @left_to_right = false, @hide_stereotype = false,
                   @hidden = Set(String).new, written : Int32? = nil)
      @written = written || @entities.size
    end

    # A plain component diagram (12 G6, plan 2290): every element a plain
    # component. It is drawn with the jar's defaults, not C4's skinparams.
    def plain? : Bool
      !@entities.empty? && @entities.all?(&.plain?) && @groups.all?(&.composite?)
    end
  end

  # The description subset's line reader (formal-spec 12 G1-G4). It is the
  # sequence `Parser` with a different `dispatch`: the frame, comments,
  # line joining and the preprocessor are the same code (01, 09 S12), and
  # so are skinparam lines and blocks and C4's sprite lines (07). Every
  # other line is refused by name, as burl's gap rather than PlantUML's:
  # 1.2026.8 reads it as description syntax and burl does not draw it.
  class Parser < PlantUML::Parser
    WS = %q([ \t\n\x0B\f\r\x{00A0}])
    # The C4 stereotypes this subset draws: what `Person`, `System` and
    # their `_Ext` kinds write (12 T1, T5), and a `Node` with no body (12 S25).
    STEREOTYPES = %w(person system external_person external_system container external_container component external_component node)
    # A boundary's stereotype as C4 writes it on an element, `<<boundary>>` or
    # `AddBoundaryTag`'s `<<t_boundary>>`, unmeasured there. A tag that merely
    # contains the word (`myboundary`) is an ordinary tag, drawn EQ.
    BOUNDARY_TAG = /(?:\A|_)boundary\z/i
    # `<<&>>` alone: 1.2026.8 reads it as every stereotype. A key under it
    # paints every element, tagged or not, and `arrow<<&>>` styles a link
    # tagged `&` (burl-support's a6, a8, n01; 12 S19). Refused rather than
    # drawn: what else the wildcard matches is unmeasured.
    WILDCARD = "a stereotype <<&>>, which 1.2026.8 reads as every stereotype,"
    # An element, its stereotypes stacked as `$tags` writes them: the tags,
    # then the kind, which is the last (12 S19).
    ENTITY = /\A(rectangle|database|queue|person|actor)#{WS}+"([^"]*)"#{WS}+((?:<<[^<>]*>>#{WS}*)+?)#{WS}*as#{WS}+([\p{L}\p{N}_]+)\z/i
    # The kinds C4 writes the `person` and `actor` keywords for.
    PERSONS = %w(person external_person)
    # A link, as C4's `Rel`, `Rel_U/D/L/R`, `Rel_Back`, `BiRel`, the
    # `_Neighbor` kinds and `Lay_*` write it: `a -->> b : x`, `a -UP->> b : x`,
    # `a ->> b : x`, `a <<-- b : x`, `a <<-->> b : x`, `a -[hidden]RIGHT- b`.
    # `$tags` on a `Rel` write its stereotypes after the far end, `a -->> b
    # <<t>> : x`.
    LINK = /\A([\p{L}\p{N}_]+)#{WS}+(<<)?-(\[hidden\])?(UP|DOWN|LEFT|RIGHT)?(-*)(>>)?#{WS}+([\p{L}\p{N}_]+)((?:#{WS}*<<[^<>]*>>)*)(?:#{WS}*:#{WS}*(.*))?\z/
    # A line shaped like a link whose arrow this subset does not draw: named
    # by its arrow, as `a -DOWN->> b` (`Rel_D`) and `a -[hidden]RIGHT- b`
    # (`Lay_R`) are. The arrow starts and ends with `-`, `.`, `=`, `<` or
    # `>`, so a quoted label never reads as one.
    LINKISH = /\A[\p{L}\p{N}_]+#{WS}+([-.=<>][^ \t"$\\]*[-.=<>])#{WS}+[\p{L}\p{N}_]+/
    # An element with a `[[url]]` after its alias, as C4's `$link` writes
    # it (README-06), refused by that name.
    ELEMENT_LINK = /\A(?:rectangle|database|queue|person|actor)#{WS}+"[^"]*"#{WS}+(?:<<[^<>]*>>#{WS}*)+as#{WS}+[\p{L}\p{N}_]+#{WS}*\[\[/i
    # Any other element line with stereotypes, named by them.
    STEREOS = /\A(?:rectangle|database|queue|person|actor)#{WS}+"[^"]*"#{WS}+((?:<<[^<>]*>>#{WS}*)+)as#{WS}/i
    # The layout directions C4's `LAYOUT_*` write, refused by name.
    DIRECTION       = /\A(?:left#{WS}+to#{WS}+right|top#{WS}+to#{WS}+bottom)#{WS}+direction\z/i
    HIDE_STEREOTYPE = /\Ahide#{WS}+stereotypes?\z/i
    # A title or a legend: read by the shared frame (`frame_line`, 01), and
    # drawn round the page by the sequence page's chrome and legend (12
    # S16), and since PAGECHROME a caption, a header and a footer (12 S42).
    TITLE_OR_LEGEND = /\A(?:(?:left|right|center)[ \t]+(?=header|footer))?(?:title|legend|caption|header|footer)(?=[ \t\x{00A0}:]|\z)/i
    # A boundary's opening line, as C4's `System_Boundary`,
    # `Container_Boundary`, `Enterprise_Boundary` and `Boundary` write it,
    # and the stereotype lists this subset draws (12 G5); C4_Deployment's
    # `Deployment_Node` and `Node` with a body write `<<node>>` (12 S25).
    BOUNDARY   = /\Arectangle#{WS}+"([^"]*)"#{WS}+((?:<<[^<>]*>>#{WS}*)+)as#{WS}+([\p{L}\p{N}_]+)#{WS}*\{\z/i
    BOUNDARIES = [%w(boundary), %w(system_boundary boundary), %w(container_boundary boundary), %w(enterprise_boundary boundary), %w(node)]
    # A plain component (12 G6): `component X`, `component "L" as a`,
    # `component [L] as a`, or the shorthand `[L]` and `[L] as a`. A
    # `[L]` with no alias is named by its label.
    # Its stereotypes follow (12 S44), then its `$tags` (12 G7).
    PLAIN_STEREOS = %q(((?:[ \t]*<<[^<>]*[^<>\s][^<>]*>>)*))
    COMPONENT     = /\Acomponent#{WS}+(?:"([^"]*)"|\[([^\]]*)\]|([\p{L}\p{N}_.]+))(?:#{WS}+as#{WS}+([\p{L}\p{N}_]+))?#{PLAIN_STEREOS}((?:#{WS}+\$[\p{L}\p{N}_]+)*)\z/i
    # A composite component's opening line, `component A {` (12 S35).
    COMPOSITE_OPEN = /\Acomponent#{WS}+(?:"([^"]*)"|([\p{L}\p{N}_.]+))#{WS}*\{\z/i
    # A node's opening line, `node N {` (12 S45).
    NODE_OPEN = /\Anode#{WS}+(?:"([^"]*)"|([\p{L}\p{N}_.]+))#{WS}*\{\z/i
    # A file (12 S45): `file f` or `file "L" as f`, and any `file` line.
    FILE      = /\Afile#{WS}+(?:"([^"]*)"#{WS}+as#{WS}+([\p{L}\p{N}_]+)|([\p{L}\p{N}_.]+))\z/i
    FILE_LINE = /\Afile#{WS}/i
    # A card (12 S46): `card c` or `card "L" as c`, and any `card` line.
    CARD      = /\Acard#{WS}+(?:"([^"]*)"#{WS}+as#{WS}+([\p{L}\p{N}_]+)|([\p{L}\p{N}_.]+))\z/i
    CARD_LINE = /\Acard#{WS}/i
    # A card named by a quoted label alone, `card "L"`: unmeasured (12 S46).
    CARD_QUOTED = /\Acard#{WS}+"[^"]*"#{WS}*\z/i
    # A package's opening line (12 S46), and any `package` line.
    PACKAGE_OPEN = /\Apackage#{WS}+(?:"([^"]*)"|([\p{L}\p{N}_.]+))#{WS}*\{\z/i
    PACKAGE_LINE = /\Apackage#{WS}/i
    # A `database`, `storage`, `folder`, `frame` or `cloud` leaf (12 S49,
    # S50), read as a card is, and its body's opening line, as a package's is.
    SHAPE_LEAF = /\A(database|storage|folder|frame|cloud)#{WS}+(?:"([^"]*)"#{WS}+as#{WS}+([\p{L}\p{N}_]+)|([\p{L}\p{N}_.]+))\z/i
    SHAPE_OPEN = /\A(database|storage|folder|frame|cloud)#{WS}+(?:"([^"]*)"|([\p{L}\p{N}_.]+))#{WS}*\{\z/i
    # One named by a quoted label alone, `folder "L"`: unmeasured (12 S49, S50).
    SHAPE_QUOTED = /\A(database|storage|folder|frame|cloud)#{WS}+"[^"]*"#{WS}*\z/i
    # Any other `storage`, `folder`, `frame` or `cloud` line, refused by
    # name. A `database` line is not: C4's is read after this (12 S17).
    # An untitled cloud body, `cloud {` (12 S50), and any other untitled
    # unmeasured, and refused as a line of their kind.
    SHAPE_ANON       = /\Acloud#{WS}*\{\z/i
    SHAPE_ANON_OTHER = /\A(database|storage|folder|frame)#{WS}*\{\z/i
    SHAPE_LINE       = /\A(storage|folder|frame|cloud)#{WS}/i
    # The elements read alike, `x X` or `x "L" as a`, and their shapes.
    SHAPED = [{CARD, "card"}, {FILE, "file"}, {INTERFACE, "interface"}]
    # Any other element line, refused by name: G6's and G8's with a
    # stereotype, a colour or a body, and S45's and S46's.
    REFUSED_LINES = [
      {COMPONENT_LINE, "a component with a stereotype, a color or a body"},
      {NODE_LINE, "a node with a stereotype, a color or a body"},
      {FILE_ALIAS_FIRST, "a file named alias-first"},
      {FILE_LINE, "a file with a stereotype, a color or a body"},
      {CARD_QUOTED, "a card named by a quoted label alone"},
      {CARD_LINE, "a card with a stereotype, a color or a body"},
      {PACKAGE_LINE, "a package with a stereotype or a color"},
    ]
    # A file named alias-first, `file f1 as "File 1"`: unmeasured (12 S45).
    FILE_ALIAS_FIRST = /\Afile#{WS}+[\p{L}\p{N}_.]+#{WS}+as#{WS}+"/i
    # A component whose label is the lines up to a `]` (12 S35):
    # `component A.5 [` then `A.5]`.
    BODY_OPEN = /\Acomponent#{WS}+(?:"([^"]*)"|([\p{L}\p{N}_.]+))#{WS}+\[(.*)\z/i
    # `remove`, `hide` and `restore` (12 G7, S34): a `$tag`, a name, `*`
    # or `@unlinked`. `hide stereotype` is read before this, as C4's.
    FILTER = /\A(remove|hide|restore)#{WS}+(\$[\p{L}\p{N}_]+|\*|@unlinked|[\p{L}\p{N}_]+)\z/i
    # Any `component` line: the hand-off takes it (12 G6), and one outside
    # G6 (a stereotype, a colour, a body) is refused by name.
    COMPONENT_LINE = /\Acomponent#{WS}/i
    # A node (12 G8), and any `node` line, as `component` above.
    NODE      = /\Anode#{WS}+(?:"([^"]*)"|([\p{L}\p{N}_.]+))(?:#{WS}+as#{WS}+([\p{L}\p{N}_]+))?\z/i
    NODE_LINE = /\Anode#{WS}/i
    # An interface (12 G9): `() X`, `() "L" as a`, `interface X`.
    INTERFACE      = /\A(?:\(\)|interface)#{WS}+(?:"([^"]*)"#{WS}+as#{WS}+([\p{L}\p{N}_.]+)|([\p{L}\p{N}_.]+))\z/i
    INTERFACE_LINE = /\A(?:\(\)|interface#{WS})/i
    # A port in a composite component's body (12 S43).
    PORT      = /\A(portin|portout|port)#{WS}+([\p{L}\p{N}_.]+)\z/i
    SHORTHAND = /\A\[([^\]\[*][^\]\[]*)\](?:#{WS}+as#{WS}+([\p{L}\p{N}_]+))?#{PLAIN_STEREOS}\z/
    # A plain link (12 G6, S33): an end is an alias or a `[L]`; its arrow may
    # be `-[...]->` or name a direction, `-left->` (12 S48), and an inline
    # style may follow its far end (12 S41).
    PLAIN_DIR  = %q((?i:left|right|down|up|le|ri|do|l|r|u|d))
    DIRECTIONS = {'l' => "LEFT", 'r' => "RIGHT", 'u' => "UP", 'd' => "DOWN"}
    # An end may also be an actor's `:L:` or a use case's `(L)` (12 G10),
    # and an arrow of three dashes or more is that long (use-case-diagram-10's
    # `--->`).
    PLAIN_END  = %q((\[[^\]\[*][^\]\[]*\]|\(\)[ \t]*[\p{L}\p{N}_.]+|\([^()]+\)|:[^:]+:|[\p{L}\p{N}_.]+))
    PLAIN_LINK = /\A#{PLAIN_END}#{WS}*(---+>?|<---+|-|--|->|-->|<--|<-|<\.\.|\.\.>|\.\.|~~|==|-\[[^\]\[]*\]->|<?(?:-+#{PLAIN_DIR}-+|\.+#{PLAIN_DIR}\.+)>?)#{WS}*#{PLAIN_END}(?:#{WS}+(#\S+))?(?:#{WS}*:#{WS}*(.*))?\z/
    # A line shaped like a plain link whose arrow G6 does not draw (`--o`,
    # `-[#red]->`): named by its arrow.
    PLAIN_LINKISH = /\A#{PLAIN_END}#{WS}+(\S*[-.]\S*)#{WS}+#{PLAIN_END}/

    @usecases : Bool

    def initialize(source : String)
      super(source)
      @entities = [] of Entity
      @links = [] of Link
      @groups = [] of Group
      @open = [] of String
      @anonymous = 0
      # Whether the source has an actor or a use case line (12 G10): a link
      # between two names nothing declares is a plain link there.
      @usecases = source.lines.any? { |l| s = l.strip; Parser.usecase_line?(s) || Parser.actor_line?(s) }
      @left_to_right = false
      @hide_stereotype = false
      @filters = [] of {String, String, Int32}
    end

    def graph : Graph
      d = parse
      flatten_empty_composites
      # A link end nothing declared is an actor in a diagram with a use
      # case or an actor, as `makeDiagramReady` decides it (12 G10).
      if @entities.any? { |e| e.plain? && e.shape.in?("usecase", "actor") }
        @entities.map! { |e| e.unknown ? e.copy_with(shape: "actor", unknown: false) : e }
      end
      written = @entities.size
      if (f = @filters.first?) && @entities.any? { |e| !e.plain? }
        # Unmeasured beside C4's elements.
        gap(f[2], "", "#{f[0]} #{f[1]} beside C4 elements")
      end
      check_notes
      hidden = filtered
      Graph.new(d, @entities, @links, @groups, @left_to_right, @hide_stereotype, hidden, written)
    end

    # The filters, read at the end over the whole diagram in source order
    # (12 S34), by the class path's rule (`ElementFilter`, the jar's
    # `HideOrShow`): over `remove` and `restore`, the last that applies to
    # an element says whether it is in the diagram; over `hide`, whether it
    # is drawn. An element is `@unlinked` when no link joins it to one that
    # a rule other than `@unlinked` leaves in (`isAloneAndUnlinked`). A
    # removed element and every link to or from it leave the graph. Returns
    # the hidden aliases left.
    private def filtered : Set(String)
      rule = ->(verb : String, what : String) { ElementFilter::Rule.new(what, verb == "restore") }
      keep = @filters.select { |f| f[0] != "hide" }.map { |f| rule.call(f[0], f[1]) }
      hide = @filters.select { |f| f[0] == "hide" }.map { |f| rule.call(f[0], f[1]) }
      subject = ->(e : Entity, unlinked : Bool) { ElementFilter::Subject.new(e.alias, [] of String, e.tags, unlinked) }
      named = keep.reject { |r| ElementFilter.unlinked?(r) }
      out = @entities.select { |e| ElementFilter.filtered?(named, subject.call(e, false)) }.map(&.alias).to_set
      unlinked = ->(e : Entity) do
        @links.none? { |l| (l.from == e.alias && !out.includes?(l.to)) || (l.to == e.alias && !out.includes?(l.from)) }
      end
      removed = @entities.select { |e| ElementFilter.filtered?(keep, subject.call(e, unlinked.call(e))) }.map(&.alias).to_set
      hidden = @entities.select { |e| ElementFilter.filtered?(hide, subject.call(e, unlinked.call(e))) }.map(&.alias).to_set
      @entities.reject! { |e| removed.includes?(e.alias) }
      @links.reject! { |l| removed.includes?(l.from) || removed.includes?(l.to) }
      hidden - removed
    end

    # The frame as the sequence parser reads it, less its "empty diagram"
    # refusal for a diagram with no participants (01 D4): a description
    # diagram has entities, not participants.
    private def read_frame(lines : Array(String)) : Bool
      complete = super
      unless @entities.empty?
        @elements.reject! { |e| e.is_a?(Unsupported) && e.construct == "empty diagram" && e.detail.try(&.starts_with?("a diagram with no participants")) }
      end
      if name = @open.last?
        grp = @groups.find! { |x| x.alias == name }
        gap(grp.line_number, "", "a boundary #{name} that is never closed")
      end
      # A warning is drawn as a banner above the diagram (`Banner`), which
      # only the sequence renderer draws; 1.2026.10 draws it on a
      # description page too. Refused, named by its first line, rather than
      # drawn without it (burl-coordinator's ruling, plan 1354 M5b; the
      # banner is on plan 1277's backlog).
      warned = @preproc_warnings + @elements.compact_map(&.warning)
      if first = warned.first?
        gap(1, "", "a warning banner (#{first[0].inspect}), which the shard draws on sequence pages only,")
      end
      complete
    end

    private def dispatch(text, raw, number, lines, index) : Int32
      case
      when vt_only?(text, raw, number)
      when why = Pragma.graph_refusal(text)
        # The page is laid out with dot, and a pragma the jar's layout
        # reads is refused, not recorded and ignored: 1.2026.8 and
        # 1.2026.10 honour `layout smetana`, and desc-regression
        # 95ed4b58e290 draws 524x763 on both jars, 538x800 laid out by dot.
        gap(number, raw, why)
      when text.starts_with?('!')
        preprocessor(number, raw, text)
      when SKINPARAM_OPEN.matches?(text), SKINPARAM_LINE.matches?(text), C4_SPRITE.matches?(text)
        if i = skinparam_area(text, raw, number, lines, index)
          return i
        end
      when m = BOUNDARY.match(text)
        boundary(m, raw, number)
      when text == "}"
        close(raw, number)
      when after = plain_line(text, raw, number, lines, index)
        return after
      when m = ENTITY.match(text)
        entity(m, raw, number)
      when m = LINK.match(text)
        link(m, raw, number)
      when m = LINKISH.match(text)
        gap(number, raw, "a link written #{m[1]}")
      when ELEMENT_LINK.matches?(text)
        gap(number, raw, "a [[link]] on an element, as C4's $link writes it,")
      when m = STEREOS.match(text)
        gap(number, raw, "rectangle #{m[1].strip.split(/#{WS}+/).join(' ')}")
      when TITLE_OR_LEGEND.matches?(text) && (after = frame_line(text, raw, number, lines, index))
        return after
      when HIDE_STEREOTYPE.matches?(text)
        @hide_stereotype = true
      when m = FILTER.match(text)
        @filters << {m[1].downcase, m[2], number}
      when DIRECTION.matches?(text)
        # The last direction written wins; `top to bottom` is dot's default
        # and writes nothing (12 T15).
        @left_to_right = text.downcase.starts_with?("left")
      else
        gap(number, raw, text.split(/#{WS}+/).first)
      end
      index
    end

    # A plain component diagram's line (12 G6, G7, S35): read, and the
    # index to go on from; nil when the line is none of its forms.
    private def plain_line(text, raw, number, lines, index) : Int32?
      case
      when m = COMPOSITE_OPEN.match(text) || NODE_OPEN.match(text) || PACKAGE_OPEN.match(text)
        open_group(m[1]? || m[2], text.split(/#{WS}/, 2).first.downcase, raw, number)
      when shape_line(text, raw, number)
      when m = BODY_OPEN.match(text)
        return body(m[1]? || m[2], m[3], raw, number, lines, index)
      when m = COMPONENT.match(text)
        component(m[1]? || m[2]? || m[3], m[4]?, raw, number, m[6].scan(/\$([\p{L}\p{N}_]+)/).map(&.[1]), stereos: plain_stereos(m[5]))
      when m = SHORTHAND.match(text)
        component(m[1], m[2]?, raw, number, stereos: plain_stereos(m[3]))
      when (shaped = SHAPED.find { |(re, _)| re.matches?(text) })
        m = shaped[0].match!(text)
        component(m[1]? || m[3], m[2]?, raw, number, shape: shaped[1])
      when m = NODE.match(text)
        component(m[1]? || m[2], m[3]?, raw, number, shape: "node")
      when m = PORT.match(text)
        port(m[1].downcase, m[2], raw, number)
      when usecase_declared?(text, raw, number)
      when (m = PLAIN_LINK.match(text)) && plain_ends?(m[1], m[3])
        plain_link(m, raw, number)
      when (m = PLAIN_LINKISH.match(text)) && plain_ends?(m[1], m[3])
        gap(number, raw, "a link written #{m[2]}")
      when after = note_line(text, raw, number, lines, index)
        return after
      when (refusal = Parser.usecase_refusal(text))
        gap(number, raw, refusal)
      when leaf_line(text, raw, number)
      when (refused = REFUSED_LINES.find { |(re, _)| re.matches?(text) })
        gap(number, raw, refused[1])
      else
        return nil
      end
      index
    end

    # A `database`, `storage`, `folder` or `frame` line (12 S49): a body's
    # opening line, a leaf, or one refused by name. False when it is none.
    private def shape_line(text, raw, number) : Bool
      case
      when SHAPE_ANON.matches?(text)
        open_group("..#{@anonymous += 1}", "cloud", raw, number, anonymous: true)
      when m = SHAPE_ANON_OTHER.match(text)
        gap(number, raw, "an untitled #{m[1].downcase} body")
      when m = SHAPE_OPEN.match(text)
        open_group(m[2]? || m[3], m[1].downcase, raw, number)
      when m = SHAPE_LEAF.match(text)
        label = m[2]? || m[4]
        return true.tap { gap(number, raw, "a #{m[1].downcase} name of more than one line") } if label.includes?("\\n")
        component(label, m[3]?, raw, number, shape: m[1].downcase)
      when m = SHAPE_QUOTED.match(text)
        gap(number, raw, "a #{m[1].downcase} named by a quoted label alone")
      when m = SHAPE_LINE.match(text)
        gap(number, raw, "a #{m[1].downcase} with a stereotype or a color")
      else
        return false
      end
      true
    end

    # A composite component's, a node body's, a package's or a shape body's
    # opening line (12 S35, S45, S46, S49).
    private def open_group(name : String, kind : String, raw, number, anonymous : Bool = false) : Nil
      return gap(number, raw, "a second #{kind} #{name}") if taken?(name)
      shaped = SHAPE_LEAVES.includes?(kind) || Render::USymbol::BODIES.includes?(kind)
      multi = kind == "package" || shaped
      return gap(number, raw, "a #{kind} name of more than one line") if multi && name.includes?("\\n")
      mark = shaped ? ["#{kind} {"] : {"node" => NODE_BODY, "package" => PACKAGE}[kind]?
      @groups << Group.new(name, name, mark || COMPOSITE, @open.last?, number, anonymous)
      @open << name
    end

    # A port, in a composite component's or a node's body only (12 S43, S45).
    private def port(kind : String, name : String, raw, number) : Nil
      unless @open.last?.try { |o| @groups.find(&.alias.==(o)).try { |g| g.composite? && !g.package? && g.body_shape.nil? } }
        return gap(number, raw, "a #{kind} outside a composite component")
      end
      component(name, nil, raw, number, shape: kind)
    end

    private def gap(number, raw, construct)
      unsupported(number, raw, "#{construct} in a description diagram", Unsupported::Reason::NotImplemented)
    end

    private def taken?(name : String) : Bool
      @entities.any?(&.alias.==(name)) || @groups.any?(&.alias.==(name))
    end

    private def entity(m, raw, number)
      shape, label, name = m[1].downcase, m[2], m[4]
      stereos = m[3].scan(/<<([^<>]*)>>/).map(&.[1].strip)
      stereo = stereos.last
      unless STEREOTYPES.includes?(stereo) && stereos[0...-1].none? { |t| t.empty? || STEREOTYPES.includes?(t) || BOUNDARY_TAG.matches?(t) }
        return gap(number, raw, "#{shape} #{stereos.map { |s| "<<#{s}>>" }.join}")
      end
      return gap(number, raw, WILDCARD) if stereos.includes?("&")
      # The kind is the last stereotype, after any tags.
      return gap(number, raw, "#{shape} <<#{stereo}>>") if {"person", "actor"}.includes?(shape) && !PERSONS.includes?(stereo)
      # C4 writes a node as a `rectangle` only; its other shapes are unmeasured.
      return gap(number, raw, "#{shape} <<node>>") if stereo == "node" && shape != "rectangle"
      return gap(number, raw, "a second rectangle #{name}") if taken?(name)
      @entities << Entity.new(name, label, stereo, number, @open.last?, shape, stereos[0...-1])
    end

    # A plain component (12 G6, S32), named by its alias, or by its label
    # when it has none. It carries no stereotype.
    private def component(label : String, name : String?, raw, number, tags = [] of String, shape = "component", stereos = [] of String)
      name ||= label
      return gap(number, raw, "a second #{shape} #{name}") if taken?(name)
      @entities << Entity.new(name, label, "", number, @open.last?, shape, tags, stereos: stereos)
    end

    # A plain component's stereotypes, `<<s>>` each, trimmed (12 S44).
    private def plain_stereos(s : String) : Array(String)
      s.scan(/<<([^<>]*)>>/).map(&.[1].strip)
    end

    # Whether a link is a plain one (12 G6, G9): each end a plain element,
    # a `[L]` or a `() X`, which declare one, or a name nothing declares,
    # which becomes an interface, and at least one end not that last kind.
    # Any other line is left to C4's link reading, which names it.
    #
    # A `:L:` or a `(L)` declares an actor or a use case as `[L]` does a
    # component, and where the source has an actor or a use case, a link
    # between two names nothing declares is a plain one too (12 G10, u04).
    private def plain_ends?(a : String, b : String) : Bool
      plain = ->(e : String) { e.starts_with?('[') || e.starts_with?("()") || Parser.usecase_end?(e) || @entities.any? { |x| x.alias == e && x.plain? } }
      return false unless {a, b}.all? { |e| plain.call(e) || !taken?(e) }
      {a, b}.any? { |e| plain.call(e) } || @usecases
    end

    # A plain link (12 G6, S33): `--` and `-->` are length 2, `-`, `->` and
    # `<-` (S47) length 1; `>` heads at the far end, `<--` at the near
    # one; `..>` is dotted. `-[...]->` is `-->` with a bracket (12 S41). A
    # direction, `-left->`, sets its own length, its dashes or dots (12 S48).
    private def plain_link(m, raw, number)
      arrow, bracket = m[2], nil
      arrow, bracket = "-->", arrow[2...-3] if arrow.starts_with?("-[")
      style = LinkStyle.read(bracket, m[4]?)
      return gap(number, raw, style) if style.is_a?(String)
      return gap(number, raw, "a link written #{arrow} with an inline style") if m[4]? && !arrow.lchop('<').starts_with?('-')
      from, to, label = end_alias(m[1], raw, number), end_alias(m[3], raw, number), m[5]?
      return if from.nil? || to.nil?
      return gap(number, raw, "a link from #{from} to itself") if from == to
      return gap(number, raw, "a link written #{arrow}") if arrow.starts_with?('<') && arrow.ends_with?('>')
      length, dir = arrow.in?("-", "->", "<-") ? 1 : 2, arrow[/\p{L}+/]?
      length = arrow.count(arrow.lchop('<')[0]) if dir || arrow.count('-') > 2
      @links << Link.new(from, to, label || "", number, length, dir.try { |d| DIRECTIONS[d[0].downcase] },
        arrow.ends_with?('>'), arrow.starts_with?('<'), style.hidden,
        plain: true, dotted: arrow.lchop('<').starts_with?('.'), body: arrow.lchop('<')[0], paint: style.paint)
    end

    # A link end's alias: a `[L]` names the component labelled `L`, a
    # `() X` the interface `X`, a `:L:` the actor `L` and a `(L)` the use
    # case `L` (12 G10), and each declares it if it is not yet; a name
    # nothing declares is an interface until the source ends (12 G9, S39,
    # G10).
    private def end_alias(e : String, raw, number) : String?
      if e.starts_with?('[')
        label = e[1...-1]
        component(label, nil, raw, number) unless @entities.any?(&.alias.==(label))
        return label
      end
      if Parser.usecase_end?(e)
        label = e[1...-1]
        component(label, nil, raw, number, shape: e.starts_with?(':') ? "actor" : "usecase") unless taken?(label)
        return label
      end
      name = e.starts_with?("()") ? e[2..].strip : e
      unless taken?(name)
        @entities << Entity.new(name, name, "", number, @open.last?, "interface", unknown: !e.starts_with?("()"))
      end
      name
    end

    # A boundary opens a group the lines up to its `}` are declared in. A
    # group with no entity in it is a leaf to 1.2026.8 (`EMPTY_PACKAGE`,
    # GraphvizImageBuilder.java:416-418, read at 149874a), refused here.
    private def boundary(m, raw, number)
      label, name = m[1], m[3]
      stereos = m[2].scan(/<<([^<>]*)>>/).map(&.[1].strip)
      unless BOUNDARIES.includes?(stereos) || tagged_node?(stereos)
        return gap(number, raw, "rectangle #{stereos.map { |s| "<<#{s}>>" }.join} with a body")
      end
      return gap(number, raw, "a second rectangle #{name}") if taken?(name)
      @groups << Group.new(name, label, stereos, @open.last?, number)
      @open << name
    end

    # A node's `$tags`, `<<t1>><<t2>><<node>>`: the tags an element may
    # carry (`entity`), ahead of `node` (12 S25; t1). Tags on a boundary
    # are unmeasured.
    private def tagged_node?(stereos : Array(String)) : Bool
      stereos.size > 1 && stereos.last == "node" &&
        stereos[0...-1].none? { |t| t.empty? || t == "&" || STEREOTYPES.includes?(t) || BOUNDARY_TAG.matches?(t) }
    end

    private def close(raw, number)
      name = @open.pop? || return gap(number, raw, "a } with no boundary open")
      # An empty composite is a plain component (12 S35), made so at the end.
      grp = @groups.find(&.alias.==(name))
      if grp && (grp.node_body? || grp.package? || grp.body_shape) && @entities.none?(&.group.==(name)) && @groups.none?(&.parent.==(name))
        kind = grp.package? ? "package" : grp.body_shape.try { |s| "#{s} body" } || "node body"
        return gap(number, raw, "a #{kind} with no member")
      end
      return if grp.try(&.composite?)
      unless @entities.any?(&.group.==(name)) || @groups.any?(&.parent.==(name))
        gap(number, raw, "an empty boundary #{name}")
      end
    end

    # A component whose label runs to a `]` (12 S35): the lines are its
    # label's, joined by `\n`; none at all is an empty box. Returns the
    # index after the `]` line.
    private def body(name : String, first : String, raw, number, lines, index) : Int32
      parts = [first]
      i = index
      until parts.last.rstrip.ends_with?(']')
        return index.tap { gap(number, raw, "a component body never closed") } if i >= lines.size
        parts << lines[i].strip
        i += 1
      end
      parts[-1] = parts.last.rstrip.rchop(']')
      label = parts.map(&.strip).reject(&.empty?).join("\\n")
      component(label, name, raw, number)
      i
    end

    # Every composite left with no member becomes a plain component of its
    # name, after the components written (12 S35; -21's `A.1`, drawn last
    # of its parent's, as the jar's ids show).
    private def flatten_empty_composites : Nil
      loop do
        empty = @groups.find { |g| g.composite? && @entities.none?(&.group.==(g.alias)) && @groups.none?(&.parent.==(g.alias)) }
        break unless empty
        @groups.delete(empty)
        @entities << Entity.new(empty.alias, empty.label, "", empty.line_number, empty.parent, "component", flattened: true)
      end
    end

    private def link(m, raw, number)
      from, to, label = m[1], m[7], m[9]?
      tags = m[8].scan(/<<([^<>]*)>>/).map(&.[1].strip)
      head_from, hidden, direction, length, head_to = !m[2]?.nil?, !m[3]?.nil?, m[4]?, 1 + m[5].size, !m[6]?.nil?
      arrow = "#{m[2]?}-#{m[3]?}#{m[4]?}#{m[5]?}#{m[6]?}"
      # What C4 writes: a hidden link has no head and no label, every other
      # one has a head and a label (`$getRel`, `Lay_*`).
      if hidden
        return gap(number, raw, "a link written #{arrow}") if head_from || head_to || label || !tags.empty?
      else
        return gap(number, raw, "a link written #{arrow}") unless (head_from || head_to) && label
      end
      {from, to}.each do |a|
        return gap(number, raw, "a link to the boundary #{a}") if @groups.any?(&.alias.==(a))
        return gap(number, raw, "a link to an undeclared #{a}") unless @entities.any?(&.alias.==(a))
      end
      return gap(number, raw, "a link from #{from} to itself") if from == to
      return gap(number, raw, "a link's empty stereotype <<>>") if tags.any?(&.empty?)
      return gap(number, raw, WILDCARD) if tags.includes?("&")
      @links << Link.new(from, to, label || "", number, length, direction, head_to, head_from, hidden, tags)
    end
  end

  # The predicate the CLI hands a source over on (formal-spec 12 G1): the
  # sequence parse's first refusal is its dispatch's catch-all, on a line
  # that begins `rectangle`. No sequence command matches such a line (the
  # participant kinds are `CommandParticipant.java:80-86`, and no command
  # under `sequencediagram/command/` names a rectangle; read at 149874a),
  # so 1.2026.8's sequence factory fails there and PSystemBuilder moves on
  # (01 G7).
  #
  # The catch-all alone is not enough: it also refuses lines 1.2026.8's
  # sequence factory reads and burl does not, such as `@pause`. Four
  # sources of pop25013 that the jar draws as SEQUENCE were refused there,
  # and handing them over renamed their refusal (the control, 2026-11-08).
  #
  # A layout direction C4's `LAYOUT_*` writes (`left to right direction`)
  # is not sequence syntax either. Where one is the first catch-all and a
  # `rectangle` catch-all follows it, the source is handed over too, so its
  # refusal names the direction as a description construct.
  #
  # A `database` or `queue` line in C4's form (`database "…" <<container>> as
  # db`, what `ContainerDb` and `SystemQueue` write) is not a sequence
  # participant either: both parsers want the stereotype after `as`, and
  # the sequence parser refuses it as no declaration the jar accepts. A
  # source whose first refusal is that is handed over too (12 G1;
  # c4-db-first, which 1.2026.8 draws as a description diagram).
  #
  # So is an actor whose color goes on past its first part (`actor b
  # #pink;line:red`, 12 G10's U1b hand-off), which the sequence parse
  # refuses as no such color, not at its catch-all (w05,
  # use-case-diagram-26).
  def self.handoff?(d : Diagram) : Bool
    u = d.unsupported.first?
    return false unless u
    return true if c4_shape?(u) || c4_person?(u)
    return true if plain_body?(u, d) || Parser::ACTOR_PAINTED.matches?(u.source.strip)
    return false unless catch_all?(u)
    return true if rectangle?(u) || plain_component?(u) || plain_interface?(u, d) || plain_package?(u, d)
    # A direction first, then a rectangle (12 T15) or a plain element (P2e).
    Parser::DIRECTION.matches?(u.source.strip) && (d.unsupported.any? { |x| catch_all?(x) && rectangle?(x) } || plain_after?(d))
  end

  #
  # So is an `actor` line in C4's form for a person (`actor "== Admin"
  # <<person>> as a`, what `Person` writes under `SHOW_PERSON_PORTRAIT`).
  # `actor` is a sequence participant kind, and `actor Bob <<person>>` and
  # `actor "B" as b <<person>>` stay sequence diagrams, to the jar and here
  # (a3, a4, 2026-11-08). Only a stereotype ahead of `as` is no sequence
  # declaration, and only C4's person kinds there are handed over.
  private def self.c4_shape?(u : Unsupported) : Bool
    return false unless u.reason.out_of_scope? && {"database", "queue", "actor"}.includes?(u.construct.downcase) &&
                        u.detail.try(&.starts_with?("not a declaration the reference implementation accepts")) == true
    m = Parser::ENTITY.match(u.source.strip) || return false
    m[1].downcase != "actor" || Parser::PERSONS.includes?(m[3].scan(/<<([^<>]*)>>/).last[1].strip)
  end

  # A `person` line in C4's form (`person "…" <<person>> as admin`, what
  # `Person` writes under `SHOW_PERSON_OUTLINE`). `person` is no sequence
  # keyword: the sequence parser's catch-all refuses it, and 1.2026.8 draws
  # every source with a `person` line as a description diagram, even
  # `person Bob` beside `Alice -> Bob` (c4-person-outline-first; h1-h3,
  # 2026-11-08). Only C4's form is handed over, as for `database` above;
  # any other `person` line keeps its sequence refusal (12 G1).
  private def self.c4_person?(u : Unsupported) : Bool
    catch_all?(u) && u.construct.compare("person", case_insensitive: true) == 0 &&
      Parser::ENTITY.match(u.source.strip).try(&.[1].downcase) == "person"
  end

  # A plain component diagram's line (12 G6's hand-off, plan 2290): a
  # `component` line, a `[L]` shorthand, or a link from a `[L]`. `[*]`
  # is a state diagram's start and never matches; a `[->` is a sequence
  # message, read before the catch-all.
  # An interface line first (12 G9), with a plain element's line after it: a
  # `component`, `node` or `file` line, a `[L]`, or a link from one (12
  # G9; P2e, component-diagram-13). A source of interfaces alone is the
  # class path's (14 S28), which the CLI tries first.
  private def self.plain_interface?(u : Unsupported, d : Diagram) : Bool
    return false unless Parser::INTERFACE.matches?(u.source.strip)
    plain_after?(d)
  end

  # A package line first (12 S46), with a plain element's line after it, as
  # an interface line is taken: a class diagram has packages too (C4's
  # c4m_code, CLASS to the jar, has no plain element and stays put).
  private def self.plain_package?(u : Unsupported, d : Diagram) : Bool
    Parser::PACKAGE_LINE.matches?(u.source.strip) && plain_after?(d)
  end

  # A `database`, `storage`, `folder` or `frame` body first (12 S49), on
  # the same terms as a package: with a class in it the jar draws a CLASS
  # diagram (t05 to t07), with a `[L]` a DESCRIPTION one (t08 to t10).
  # The sequence parse refuses a `database` body as no declaration, not at
  # its catch-all, so any refusal of the line counts. So is a leaf-keyword
  # symbol's body (12 G11), a `queue` body refused as no declaration too.
  private def self.plain_body?(u : Unsupported, d : Diagram) : Bool
    s = u.source.strip
    u.reason.out_of_scope? && (Parser::SHAPE_OPEN.matches?(s) || Parser::SHAPE_ANON.matches?(s) || Parser::LEAF_OPEN.matches?(s)) && plain_after?(d)
  end

  # Whether the sequence parse refuses a plain element's line at its
  # catch-all. An actor's or a use case's line is one (12 G10).
  private def self.plain_after?(d : Diagram) : Bool
    d.unsupported.any? { |x| catch_all?(x) && plain_component?(x) }
  end

  private def self.plain_component?(u : Unsupported) : Bool
    s = u.source.strip
    Parser::COMPONENT_LINE.matches?(s) || Parser::NODE_LINE.matches?(s) || Parser::FILE_LINE.matches?(s) || Parser::CARD_LINE.matches?(s) ||
      Parser::SHAPE_LEAF.matches?(s) || Parser::SHORTHAND.matches?(s) || shorthand_link?(s) || Parser.usecase_line?(s) ||
      Parser.leaf_line?(s)
  end

  # A plain link with a `[L]` at either end (12 S33, S47): `[a] --> b`,
  # `DataAccess - [First Component]`.
  private def self.shorthand_link?(s : String) : Bool
    Parser::PLAIN_LINK.match(s).try { |m| m[1].starts_with?('[') || m[3].starts_with?('[') } || false
  end

  private def self.catch_all?(u : Unsupported) : Bool
    u.reason.out_of_scope? && u.detail == PlantUML::Parser::NOT_SEQUENCE
  end

  private def self.rectangle?(u : Unsupported) : Bool
    u.construct.compare("rectangle", case_insensitive: true) == 0
  end

  def self.parse(source : String) : Graph
    Parser.new(source).graph
  end
end
