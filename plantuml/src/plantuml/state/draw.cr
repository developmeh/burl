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
    SELF_MARGIN  = 6.0
    # Where `SvekResult` moves the drawing's least corner, and the page's
    # margin right and below, as a description page's (12 S9, S16).
    SHIFT      = 6.0
    DOC_MARGIN = 5.0

    # A transition's label at 13: its lines (`\n` breaks it, S6; w12), each
    # line's width, and the margined block's size.
    record Label, lines : Array(Array(Render::Creole::Piece)), widths : Array(Float64), width : Float64, height : Float64,
      margin : Float64 = LABEL_MARGIN, note : Image? = nil

    # One description line (S2): its creole pieces, none for a blank line,
    # and its ascent and descent.
    record BodyLine, pieces : Array(Render::Creole::Piece), ascent : Float64, descent : Float64,
      tabs : Array(Array(Render::Creole::Piece)) = [] of Array(Render::Creole::Piece)

    # A state's image: its size, its name's width, its description lines,
    # and whether it is drawn as `EntityImageStateEmptyDescription` (no
    # body under `hide empty description`).
    # `json` is a json entity's data (S13).
    record Image, w : Float64, h : Float64, name_w : Float64, body : Array(BodyLine) = [] of BodyLine, empty : Bool = false,
      composite : Bool = false, json : JsonValue? = nil

    # What the creole reader refuses in a state's text: the shared check
    # (`DiagramChecks::CREOLE`) less a lone `"` and a lone `_`. A `""` pair
    # is monospace, refused by the parser (S2M), so a `"` that reaches here
    # is plain, as 1.2026.8 draws it (state_monoline 03's `printf("Hello
    # world");`); only `__` underlines, so a lone `_` is plain too (scxml
    # state2's `count_val := 0`; plan 1355's Backlog, `_x` and `Data_1`).
    BODY_CREOLE = %r{[*~\[\]\\#|^]|<(?![ =0-9])|__|//[^\n]+?//}
    BODY_ESCAPE = ->(t : String) do
      t.gsub(Render::Creole::LONE_BRACKET, "").matches?(BODY_CREOLE) || Render::DiagramChecks.preprocessor_call?(t)
    end

    # `hide empty description`'s state with no body: its name and 10 each
    # way, at least 50 by 40 (`EntityImageStateEmptyDescription.java:47-60`,
    # read at 149874a; w02's State2, 51.552 by 40).
    EMPTY_MIN_H = 40.0

    def self.image(e : Entity, m : Render::TextMeasure, fields : Array({String, Int32})? = nil, hide_empty : Bool = false) : Image
      # A name broken by `\n` is measured on a plain state only (S11).
      raise Render::Refused.new("a line break in a pseudo-state's or a port's name", e.line_number) if e.label.includes?("\\n") && !e.kind.state? && !e.kind.transition_label?
      case e.kind
      in .start?                                                 then Image.new(START_D, START_D, 0.0)
      in .end?                                                   then Image.new(END_D, END_D, 0.0)
      in .choice?, .fork_join?, .history?, .deep_history?, .sdl? then pseudo_image(e, m, hide_empty)
      in .entry_point?, .exit_point?, .input_pin?, .output_pin?, .expansion_input?, .expansion_output?
        port_image(e, m)
      in .note?             then raise Render::Refused.new("a note with no lines", e.line_number)
      in .json?             then raise Render::Refused.new("a json entity with no data", e.line_number)
      in .transition_label? then label_node_image(e, m)
      in .state?
        names = e.label.split("\\n")
        tw = names.max_of { |n| m.width(n, name_size, bold: skin.bold) }
        th = names.size * text_h(m, name_size)
        if fields.nil? && hide_empty
          raise Render::Refused.new("a line break in a state's name under hide empty description", e.line_number) if names.size > 1
          return Image.new({tw + 2 * MARGIN, MIN_SIDE}.max, {th + 2 * MARGIN, EMPTY_MIN_H}.max, tw, empty: true)
        end
        body = body_lines(fields, m)
        bw = body.max_of? { |l| line_width(l, m) } || 0.0
        bh = body.sum { |l| (l.ascent.to_f32 + l.descent.to_f32).to_f64 }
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
          body_line(line, at, m)
        end
      end
    end

    def self.label(l : Description::Link, m : Render::TextMeasure, note : Array(String)? = nil) : Label?
      return link_note_label(l, note, m) if note
      return nil if l.label.empty?
      # Measured by its creole pieces, so `<U+0020>` is one space (w20).
      lines = l.label.split("\\n").map do |t|
        raise Render::Refused.new("an empty line in a transition's label", l.line_number) if t.empty?
        Render::Creole.pieces(t, LABEL_SIZE, "state diagram's text", l.line_number, unicode: true, escape: BODY_ESCAPE)
      end
      widths = lines.map { |ps| ps.sum { |p| Render::Creole.width(m, p) } }
      # A transition from a state to itself has 6 of margin, not 1
      # (`SvekEdge.addVisibilityModifier`, read at 149874a; w07's capture:
      # tables 10 wider and taller).
      mg = l.from == l.to ? SELF_MARGIN : LABEL_MARGIN
      height = lines.sum { |ps| Render::Creole.ascent(m, ps) + Render::Creole.descent(m, ps) }
      Label.new(lines, widths, widths.max + 2 * mg, height + 2 * mg, mg)
    end

    # Each line of a label whose margined block's corner is `at`: where its
    # text starts, centred in the block (`LinkLabel`), its baseline, and its
    # descent. A line is as tall as its own runs, so a line of monospace
    # alone is 15.133 at 13 points where a sans line is 17.706 (1.2026.10,
    # 2026-11-17: `A --> B : ""a""\n""bb""`, fixture s2m-label-lines).
    def self.label_lines(lb : Label, at : Point, m : Render::TextMeasure) : Array({Float64, Float64, Int32, Float64})
      block = lb.width - 2 * lb.margin
      top = at[1] + lb.margin
      lb.lines.map_with_index do |ps, k|
        ascent, descent = Render::Creole.ascent(m, ps), Render::Creole.descent(m, ps)
        line = {at[0] + lb.margin + (block - lb.widths[k]) / 2, top + ascent, k, descent}
        top += ascent + descent
        line
      end
    end

    def self.page(g : Graph, m : Render::TextMeasure = Description::SvekMeasure.new, dot : String = Description::Dot::PINNED) : Render::DL::Document
      # The skinparams a state page draws are its skin (S11); a title or a
      # legend is refused by the parser, by name.
      with_skin(g) do
        top = laid_out(g, m, dot)
        items = [] of Render::DL::Prim
        fw, fh = top.w, top.h
        gradients = with_gradients(g.seed) do
          if mf = g.mainframe
            fw, fh = mainframe(items, top, mf, m)
          else
            top.draw(items, 0.0, 0.0)
          end
          nil
        end
        w, h = (fw + DOC_MARGIN + 1).to_i, (fh + DOC_MARGIN + 1).to_i
        # `skinparam backgroundColor` (w27): the page's colour, and a rect of
        # it under everything, unstroked.
        if bg = skin.page
          items.unshift(Render::DL::Rect.new(0.0, 0.0, w.to_f, h.to_f, Render::DL::Paint.new(fill: bg, stroke: Render::DL::Stroke.new(Render::DL::NONE, 1.0, widthless: true))))
        end
        doc = Render::DL::Document.new(w, h, items, kind: "STATE", gradients: gradients, background: skin.page || "#FFFFFF")
        # `scale` (S11): the whole page times the factor, a `width` or `height`
        # one against the page before its last pixel (w03: 350 over 605.33,
        # the canvas 606).
        doc.scaled(Render::OutputScale.of(g.diagram, fw + DOC_MARGIN, fh + DOC_MARGIN))
      end
    end

    # Every dot run's `.dot` text, in the order 1.2026.8 runs them: each
    # composite's, deepest first, then the page's (S3).
    def self.dot_texts(g : Graph, m : Render::TextMeasure = Description::SvekMeasure.new, dot : String = Description::Dot::PINNED) : Array(String)
      texts = [] of String
      with_skin(g) { laid_out(g, m, dot, texts) }
      texts
    end

    # One dot run laid out (S3): a composite's inside, or the page. Its size
    # is its extent plus 15 once its least corner is at `SHIFT`
    # (`SvekResult.calculateDimension`), and `draw` writes it moved by the
    # offset it is given.
    #
    # `raw` is the run's extent where dot put it, before that move, and
    # `shift` is the move: a mainframe draws the page's run unmoved (S13).
    class Laid
      getter w : Float64
      getter h : Float64
      getter raw : {Float64, Float64, Float64, Float64}
      getter shift : Point

      def initialize(@w, @h, @draw : Proc(Array(Render::DL::Prim), Float64, Float64, Nil),
                     raw : {Float64, Float64, Float64, Float64}? = nil, @shift = {0.0, 0.0})
        @raw = raw || {SHIFT, SHIFT, w + SHIFT - 15, h + SHIFT - 15}
      end

      def draw(items : Array(Render::DL::Prim), ox : Float64, oy : Float64) : Nil
        @draw.call(items, ox, oy)
      end
    end

    private def self.laid_out(g : Graph, m : Render::TextMeasure, dot : String, texts : Array(String)? = nil) : Laid
      raise Render::Refused.new("a state diagram with no state") if g.entities.empty?
      tree = Tree.new(g)
      check_regions(g, tree)
      check_frames(g)
      check_skin(g, tree)
      raise Render::Refused.new("skinparam ranksep beside a composite state laid out in its own run") if ranksep_of(g) && !tree.runs.empty?
      paints = Styled.new(g)
      tree.runs.each do |c|
        raise Render::Refused.new("a description on a composite state laid out in its own run") if g.fields[c]?
      end
      inner = {} of String => Laid
      tree.runs.each do |c|
        inner[c] = run(g, tree, c, m, dot, inner, texts, paints)
        # A composite with regions is its own part, then each region; the
        # regions, deeper, ran first (w09's capture: CapsLock's run, then
        # ScrollLock's, then the composite's own NumLock part).
        if rs = g.regions[c]?
          inner[c] = concurrent([inner[c]] + rs.map { |r| inner[r] }, g.separators[c])
        end
      end
      run(g, tree, nil, m, dot, inner, texts, paints)
    end

    # A composite's image (`InnerStateAutonom`, read at 149874a): its name,
    # and its inner drawing below the name's line, 20 more each way (svg/id
    # state_02: an inner drawing 66 by 65 in a frame 86 by 104.068).
    private def self.composite_image(e : Entity, laid : Laid, m : Render::TextMeasure) : Image
      raise Render::Refused.new("a line break in a composite state's name", e.line_number) if e.label.includes?("\\n")
      tw = m.width(e.label, name_size, bold: skin.bold)
      th = text_h(m, name_size)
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
      raise Render::Refused.new("a line break in a composite state's name", e.line_number) if e.label.includes?("\\n")
      body = body_lines(fields, m)
      Header.new(m.width(e.label, NAME_SIZE), m.ascent(NAME_SIZE) + m.descent(NAME_SIZE), body,
        body.max_of? { |l| line_width(l, m) } || 0.0,
        body.sum { |l| (l.ascent.to_f32 + l.descent.to_f32).to_f64 })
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
      regions = g.regions.values.flatten.to_set
      mine = g.entities.select { |e| tree.run_of(e.alias) == container && !regions.includes?(e.alias) }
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
      images = ents.map do |e|
        if laid = inner[e.alias]?
          composite_image(e, laid, m)
        elsif e.kind.note?
          note_image(e, g.notes[e.alias], m)
        elsif e.kind.json?
          json_image(e, g.json[e.alias], m)
        else
          image(e, m, g.fields[e.alias]?, g.hide_empty?)
        end
      end
      headers = groups.map { |c| g.frames.includes?(c.alias) ? frame_header(c, m) : header(c, g.fields[c.alias]?, m) }
      labels = links.map { |l| label(l, m, g.link_notes[l]?) }
      nodes = ents.map_with_index do |e, i|
        cluster = tree.cluster_of(e.alias).try { |c| ids[c] }
        next port_node(e, images[i], ids[e.alias], cluster) if e.kind.port?
        Description::Dot::Node.new(ids[e.alias], images[i].w, images[i].h, cluster, shape_of(e.kind))
      end
      linked = links.flat_map { |l| [l.from, l.to] }.to_set
      check_ports(g, groups, links, linked)
      clusters = groups.map_with_index do |c, k|
        Description::Dot::Cluster.new(ids[c.alias], tree.cluster_of(c.alias).try { |p| ids[p] }, headers[k].table_w, headers[k].table_h,
          linked.includes?(c.alias) ? g.uids[c.alias] : nil, g.uids[c.alias])
      end
      ends = ->(a : String) { groups.any?(&.alias.==(a)) ? -g.uids[a] : ids[a] }
      edges = links.map_with_index do |l, j|
        inv, length = Description::Draw.arrow(l)
        check_note_link(g, l, ends)
        if inv && (ends.call(l.from) < 0 || ends.call(l.to) < 0)
          raise Render::Refused.new("a transition written <--, -up-> or -left-> to or from a composite laid out as a cluster", l.line_number)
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
                         inner : Hash(String, Laid), texts : Array(String)?, paints : Styled) : Laid
      pl = plan_run(g, tree, container, m, inner)
      separations(pl.links, pl.labels, pl.edges, ranksep_of(g)) unless container
      text = Description::Dot.text(pl.nodes, pl.edges, pl.clusters, seps: container.nil?, ranksep: ranksep_of(g))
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
      # Frames redrawn around their ports (S9): as measured, then as drawn.
      measured, drawn, ups, draw_ups = port_passes(pl, at, frames)
      # A transition ending on a cluster is clipped at the cluster's frame,
      # as `DotPath.simulateCompound` clips it (S4).
      paths = pl.edges.map do |e|
        ps = placed.paths[e.id].map { |p| flip.call(p) }
        head = e.to < 0 ? frames[pl.clusters.index!(&.za.==(-e.to))] : nil
        tail = e.from < 0 ? frames[pl.clusters.index!(&.za.==(-e.from))] : nil
        clip(ps, head, tail)
      end
      at_start = pl.edges.map(&.inverted)
      pointers = note_pointers(pl, paths, at)
      label_at = pl.edges.map { |e| e.label_w ? flip.call(placed.labels[e.id]) : {0.0, 0.0} }
      measure = -> do
        bs = extent(pl.ents, pl.images, at, paths, at_start, pl.links, pl.labels, label_at, m, pointers, g.separators, ups, styles_of(g, paints))
        measured.each_with_index do |(x0, y0, x1, y1), k|
          bs << {x0, y0, x1, y1} if styles_of(g, paints)[pl.groups[k].alias]?.try { |s| s.back && !s.body_none }
          bs << {x0 - 1, y0 - 1, x1 - 1, y1 - 1}
          next frame_boxes(bs, pl.headers[k], x0, y0, x1 - x0, m) if g.frames.includes?(pl.groups[k].alias)
          name_line = y0 + pl.headers[k].name_h + MARGIN
          bs << {x0, name_line, x1, name_line}
        end
        bs
      end
      boxes = measure.call
      dx = SHIFT - boxes.min_of(&.[0])
      dy = SHIFT - boxes.min_of(&.[1])
      # A cluster's self-transitions: measured where `LimitFinder` takes
      # them, then drawn `dx` further (`loop_shifts`). The move is
      # rightward, so the page's left edge and `dx` stand; its far edge is
      # measured again.
      shifts = loop_shifts(pl, paths, frames)
      shift_loops(paths, label_at, shifts)
      boxes = measure.call unless shifts.empty?
      shift_loops(paths, label_at, shifts.transform_values { dx })
      draw = ->(items : Array(Render::DL::Prim), ox : Float64, oy : Float64) do
        move = ->(p : Point) { {p[0] + dx + ox, p[1] + dy + oy} }
        drawn.each_with_index do |(x0, y0, x1, y1), k|
          title = ported?(pl, k) ? {0.0, y0 + MARGIN} : titles[k]
          next draw_frame(items, pl.groups[k], pl.headers[k], move.call({x0, y0}), x1 - x0, y1 - y0, m) if g.frames.includes?(pl.groups[k].alias)
          draw_cluster(items, pl.groups[k], pl.headers[k], move.call({x0, y0}), x1 - x0, y1 - y0, move.call(title), m, styles_of(g, paints)[pl.groups[k].alias]?)
        end
        draw_ents(items, pl, at.map { |p| move.call(p) }, pointers, draw_ups, inner, m, styles_of(g, paints), paints)
        pl.links.each_with_index do |l, j|
          draw_link(items, paths[j].map { |p| move.call(p) }, at_start[j], l, pl.labels[j], move.call(label_at[j]), m, paints)
        end
        nil
      end
      raw = {boxes.min_of(&.[0]), boxes.min_of(&.[1]), boxes.max_of(&.[2]), boxes.max_of(&.[3])}
      # `MinMax.getDimension().delta(15, 15)`: the extent's span, then 15,
      # in that order (an 18 pt composite's height differs in the sixth
      # decimal of its inches otherwise; S11).
      Laid.new((raw[2] - raw[0]) + 15, (raw[3] - raw[1]) + 15, draw, raw, {dx, dy})
    end

    # A run's entities at their drawn corners: a port by its frame (S9), a
    # note with its pointer (S7), anything else as itself.
    private def self.draw_ents(items : Array(Render::DL::Prim), pl : RunPlan, at : Array(Point), pointers : Hash(String, Pointer),
                               ups : Hash(String, Bool), inner : Hash(String, Laid), m : Render::TextMeasure, styles : Hash(String, Style),
                               paints : Styled) : Nil
      pl.ents.each_with_index do |e, i|
        if e.kind.port?
          draw_port(items, e, pl.images[i], at[i], ups[e.alias], m)
        elsif e.kind.transition_label?
          draw_label_node(items, e, pl.images[i], at[i], m)
        elsif e.kind.note?
          draw_note(items, pl.images[i], at[i], pointers[e.alias]?, m)
        elsif e.kind.json?
          draw_json(items, e, pl.images[i], at[i], m)
        else
          draw_entity(items, e, pl.images[i], at[i], m, inner[e.alias]?, styles[e.alias]?, paints)
        end
      end
    end

    # A cluster as `Cluster.drawUState` draws it (read at 149874a; measured
    # on svg/id state_03): the frame dot gave, its name's band filled, the
    # outline unfilled, the line under the name, the name centred across
    # the frame at the title table's height, and any description lines at
    # 5 in, under the line.
    private def self.draw_cluster(items : Array(Render::DL::Prim), e : Entity, hd : Header, at : Point, w : Float64, h : Float64,
                                  title : Point, m : Render::TextMeasure, st : Style? = nil) : Nil
      x, y = at
      y_line = y + hd.name_h + MARGIN
      desc_h = hd.body.empty? ? 0.0 : hd.body_h + MARGIN
      line = container(items, x, y, w, h, y_line, desc_h, st)
      if desc_h > 0
        items << Render::DL::Line.new(x, y_line + desc_h, x + w, y_line + desc_h, Render::DL::Paint.new(stroke: line))
      end
      text(items, e.label, x + (w - hd.name_w) / 2, title[1] + m.ascent(NAME_SIZE), NAME_SIZE, m, e.line_number, ink: st.try(&.title) || INK)
      # The description at 5 in, 2.5 under the line (w37: baseline 104.534
      # under a line at 87.068).
      baseline, below = y_line + MARGIN / 2, 0.0
      hd.body.each do |l|
        baseline += below + l.ascent
        below = l.descent
        draw_body_line(items, l, x + MARGIN, baseline, below, m, skin.ink || INK)
      end
    end

    private def self.draw_entity(items : Array(Render::DL::Prim), e : Entity, img : Image, at : Point, m : Render::TextMeasure,
                                 inner : Laid? = nil, st : Style? = nil, paints : Styled? = nil) : Nil
      x, y = at
      dot = Render::DL::Stroke.new(DOT, 1.0)
      if inner
        draw_composite(items, e, img, x, y, m, inner, st)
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
      in .choice?, .fork_join?, .history?, .deep_history?, .sdl?
        draw_pseudo(items, e, img, x, y, m, paints)
      in .note?, .entry_point?, .exit_point?, .input_pin?, .output_pin?, .expansion_input?, .expansion_output?, .json?, .transition_label?
        nil # drawn by `run`: a note with its pointer, a port by its frame, json with its data, a label node as itself
      in .state?
        # Its colours (S10; w33): the background, the border on the box and
        # the name's line, and the name's ink; the description keeps the
        # default ink. A `skinparam state` colour (S11) is in `st` under the
        # inline ones. Without either, the `<style>` paint (S12a); `Styled`
        # refuses a state with an inline colour, and `check_skin` a
        # `<style>` beside a skinparam, both unmeasured.
        pt = paints.try(&.state_of(e.alias)) || Styled::Paint.new(FILL, BORDER, BORDER_WIDTH, INK)
        line = st ? border(st) : Render::DL::Stroke.new(pt.line, pt.width)
        items << Render::DL::Rect.new(x, y, img.w, img.h, Render::DL::Paint.new(fill: st ? back(st, FILL) : pt.fill, stroke: line), CORNER, CORNER)
        names = e.label.split("\\n")
        line_h = text_h(m, name_size)
        name_h = names.size * line_h
        if img.empty
          raise Render::Refused.new("a colour or a line style on a state under hide empty description", e.line_number) if st
          # Its name centred both ways, and no line (w02's State2).
          text(items, e.label, x + (img.w - img.name_w) / 2, y + (img.h - name_h) / 2 + m.ascent(name_size), name_size, m, e.line_number, bold: skin.bold, ink: pt.ink)
          return
        end
        # The line under the name, drawn whether or not a description
        # follows (`EntityImageState.drawU`, read at 149874a).
        y_line = y + MARGIN + name_h + MARGIN
        items << Render::DL::Line.new(x, y_line, x + img.w, y_line, Render::DL::Paint.new(stroke: line))
        # A name broken by `\n` (S11; w06): its lines left-aligned in a
        # block centred across the box.
        names.each_with_index do |n, k|
          text(items, n, x + (img.w - img.name_w) / 2, y + MARGIN + m.ascent(name_size) + k * line_h, name_size, m, e.line_number, ink: st ? ink(st) : pt.ink, bold: skin.bold)
        end
        # The description, left at 5 in, from 5 under the line (w01).
        baseline, below = y_line + MARGIN, 0.0
        img.body.each do |l|
          baseline += below + l.ascent
          below = l.descent
          draw_body_line(items, l, x + MARGIN, baseline, below, m, skin.ink || pt.ink)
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
    private def self.separations(links : Array(Description::Link), labels : Array(Label?), edges : Array(Description::Dot::Edge),
                                 ranksep : Float64? = nil) : Nil
      links.each_with_index do |l, j|
        lb = labels[j] || next
        # A `skinparam ranksep` replaces the vertical separation outright
        # (`DotStringFactory.createDotString`), so no label raises it.
        next if edges[j].minlen != 0 && ranksep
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
                            at_start : Array(Bool), links : Array(Description::Link), labels : Array(Label?), label_at : Array(Point),
                            m : Render::TextMeasure, pointers : Hash(String, Pointer), seps : Hash(String, Char),
                            ups : Hash(String, Bool), styles : Hash(String, Style)) : Array({Float64, Float64, Float64, Float64})
      boxes = [] of {Float64, Float64, Float64, Float64}
      ents.each_with_index do |e, i|
        x, y = at[i]
        img = images[i]
        (boxes.concat(port_boxes(e, img, at[i], ups[e.alias], m)); next) if e.kind.port?
        (boxes.concat(label_node_boxes(e, img, at[i], m)); next) if e.kind.transition_label?
        boxes << case e.kind
        when .state?        then {x - 1, y - 1, x + img.w - 1, y + img.h - 1}
        when .start?, .end? then {x, y, x + img.w - 1, y + img.h - 1}
        when .note?         then note_box(img, at[i], pointers[e.alias]?)
          # json's rules run to x + w and its middle line to y + h, 1 past
          # its rect each way (w36's page).
        when .json? then (boxes << {x, y, x + img.w, y + img.h}; {x - 1, y - 1, x + img.w - 1, y + img.h - 1})
        else             pseudo_box(e, img, x, y, m)
        end
        # The line under a state's name counts by its ends, the far one at
        # x + w, 1 past the rect's (log_basic, state_01, c0878: each page 1
        # wider than the rect alone gives).
        # A `||` composite's separators run 8 past its parts' height, 3
        # below its frame (S8; w10: the page 4 taller than the frame gives).
        boxes << {x, y, x, y + img.h - MARGIN + SEPARATOR_OVER} if seps[e.alias]? == '|' && img.composite
        # A composite with a background fills its body with a path, which
        # counts to its far edge, 1 past its outline (S10; w26: two such, the
        # page 2 taller).
        boxes << {x, y, x + img.w, y + img.h} if img.composite && styles[e.alias]?.try(&.back)
        if e.kind.state? && !img.empty
          ly = y + MARGIN + e.label.split("\\n").size * text_h(m, name_size) + MARGIN
          boxes << {x, ly, x + img.w, ly}
        end
      end
      paths.each_with_index do |ps, j|
        next if opale?(links[j], ps) # drawn as the note's pointer (S7)
        if links[j].tags.includes?(NOTE_TAG)
          ps.each { |(x, y)| boxes << {x, y, x, y} }
          next
        end
        st = style(links[j])
        # The path as drawn, its ends pulled by their decorations: a pulled
        # control point can reach past dot's (burl-support's break pass on
        # eb2653e2: an unlabelled loop on a history 3 short). A hidden one
        # has no decorations.
        drawn = if links[j].hidden
                  ps
                else
                  head_pull = !st.head ? 0.0 : st.circle ? DECOR_PULL : HEAD_NOTCH
                  cross_pull = st.cross ? DECOR_PULL : 0.0
                  at_start[j] ? pulled(ps, head_pull, cross_pull) : pulled(ps, cross_pull, head_pull)
                end
        drawn.each { |(x, y)| boxes << {x, y, x, y} }
        run = at_start[j] ? ps.reverse : ps
        c, s = tangent(run)
        dest = run[-1]
        tip = st.circle ? {dest[0] - RING_R * c, dest[1] - RING_R * s} : dest
        head_at(tip, c, s).each { |(x, y)| boxes << {x - 10, y, x + 10, y} } if st.head
        boxes << {dest[0] - RING_R, dest[1] - RING_R, dest[0] + RING_R - 1, dest[1] + RING_R - 1} if st.circle
        boxes << {run[0][0] - CROSS_R, run[0][1] - CROSS_R, run[0][0] + CROSS_R - 1, run[0][1] + CROSS_R - 1} if st.cross
      end
      labels.each_with_index do |lb, j|
        next unless lb
        # The margined block counts whole (`TextBlockMarged` draws a
        # `UEmpty` its size): wider than its text by a self-loop's 6 (S6).
        boxes << {label_at[j][0], label_at[j][1], label_at[j][0] + lb.width, label_at[j][1] + lb.height} unless lb.note
        if lb.note
          nx, ny, nw, nh = link_note_ink(lb, label_at[j])
          boxes << {nx, ny, nx + nw, ny + nh}
        end
        label_lines(lb, label_at[j], m).each do |(tx, base, k, _)|
          boxes << {tx, base - m.line_height(LABEL_SIZE) + 1.5, tx + lb.widths[k] + 1, base + 1.5}
        end
      end
      boxes
    end

    # A composite's frame (`InnerStateAutonom` in a `RoundedContainer`,
    # read at 149874a; measured on svg/id state_02): the name's band filled,
    # its top corners rounded; the outline, unfilled; the line under the
    # name; the name centred; and the inner drawing at 5 in, 5 under the
    # line.
    private def self.draw_composite(items : Array(Render::DL::Prim), e : Entity, img : Image, x : Float64, y : Float64,
                                    m : Render::TextMeasure, inner : Laid, st : Style? = nil) : Nil
      name_h = text_h(m, name_size)
      y_line = y + MARGIN + name_h + MARGIN
      container(items, x, y, img.w, img.h, y_line, 0.0, st)
      text(items, e.label, x + (img.w - img.name_w) / 2, y + MARGIN + m.ascent(name_size), name_size, m, e.line_number, bold: skin.bold, ink: st.try(&.title) || skin.ink || INK)
      inner.draw(items, x + MARGIN, y_line + MARGIN)
    end

    private def self.text(items : Array(Render::DL::Prim), s : String, x : Float64, base : Float64, size : Float64,
                          m : Render::TextMeasure, at : Int32?, plain : Bool = false, ink : String = INK, bold : Bool = false) : Nil
      # `plain`: text 1.2026.8 draws as written, never creole (a history's `H*`).
      escape = plain ? ->(_t : String) { false } : BODY_ESCAPE
      pieces = Render::Creole.pieces(s, size, "state diagram's text", at || 0, bold: bold, unicode: true, escape: escape)
      Render::Creole.runs(pieces, x, base, m.descent(size), m).each { |t| Render::Draw.text(items, t, fill: ink, family: skin.family) }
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
