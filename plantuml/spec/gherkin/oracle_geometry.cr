require "../../src/plantuml"
require "./geometry_steps"
require "./oracle_svg"
require "../../src/plantuml/render/metrics"
require "../../src/plantuml/render/font_tables"
require "../../src/plantuml/render/font_tables_italic"
require "../../src/plantuml/render/skin"

# What a `<ref>` is on the oracle's SVG: one recovery rule per ref kind.
#
# Every `@oracle` geometry scenario carries `!pragma teoz true`, and teoz
# SVG is flat. Nothing is grouped by participant or message; only the
# lifelines sit in a `<g>` with a `<title>`. So each rule below says
# which drawn shapes make up a ref, and cites the `08-layout.md`
# transcript the rule was read from. Elements and messages are numbered
# by `PlantUML.parse`, as README.md numbers them, and are matched to
# what is drawn by order within their kind. A count that disagrees is a
# failure, never a guess at which one was meant.
#
# Two kinds of ref are drawn nowhere, so no rule can read them, and a
# scenario naming one is pending with the reason (`static_reason`):
#
# - **A row** (a tile's y span) is the layout's bookkeeping, not ink.
#   08 measured message, divider and created-head rows by arithmetic on
#   A5's contact offset and padding (T25, T35, T43, T48), so reading
#   one back would assert the model against itself. A delay's row is
#   the exception: the delay redraws every lifeline in its own dotted
#   style for exactly its height (T44).
# - **A glyph head's size** (actor, boundary, control, entity, database,
#   collections, queue) is the component's preferred size. T14 read an
#   actor's 27 off the lifeline's position by A4; the glyph's ink is 26
#   (`M10.5..36.5`).
class OracleGeometry < GeometrySteps::Geometry
  alias Span = GeometrySteps::Span
  alias Box = GeometrySteps::Box
  alias Failure = GeometrySteps::Failure

  # The reason a ref can never be read off the oracle's SVG, or nil.
  # Decided from the source alone, before the oracle runs.
  def self.static_reason(ref : GeometrySteps::Ref, d : PlantUML::Diagram) : String?
    GeometrySteps.chain(ref).each do |r|
      case r.kind
      when "message row"
        return "#{r.text}: a message's row is not drawn; 08 measured it from A5's contact offset (T25, T35, T48)"
      when "row"
        el = d.elements[r.n.not_nil! - 1]?
        unless el.is_a?(PlantUML::Spacer) && el.kind.delay?
          return "#{r.text}: only a delay's row is drawn (its dotted lifeline segment, T44); " \
                 "this element is a #{el.class.name.sub("PlantUML::", "")}, whose row 08 derived (T43)"
        end
      when "head", "footbox"
        if (p = d.participant?(r.name.not_nil!)) && !p.kind.participant?
          return "#{r.text}: #{r.name} is a #{p.kind.to_s.downcase}, whose head is its preferred size, drawn nowhere " \
                 "(T14 read an actor's 27 off the lifeline by A4; the glyph's ink is 26)"
        end
      when "arrow"
        if (msg = d.messages[r.n.not_nil! - 1]?) && msg.from == msg.to
          return "#{r.text}: a self-message has two legs and no single arrow; use its self-loop"
        end
      when "tab", "else line", "divider"
        return "#{r.text}: no recovery rule is written for this ref yet (no @oracle scenario reads one)"
      end
    end
    nil
  end

  # A drawn primitive in document order: its node, the title of the
  # lifeline group it sits in ("" outside one), and the x of the last
  # lifeline drawn before it in the document (nil before any). Teoz draws
  # a participant's activation bars in an untitled `<g>` straight after
  # that participant's lifeline group, nested bars included (measured
  # 2026-10-05, 1.2026.3 and 1.2026.8, plan 318 slice 3), so `follows` is
  # a bar's owner. An x, not a title: titles collide (two `<<S>>`
  # participants are both `..S..`) and are mapped (burl-fb, slice 2).
  record Prim, node : OracleSvg::Node, group : String, follows : Float64?

  getter svg : OracleSvg::Node
  getter diagram : PlantUML::Diagram
  # The paints the recovery rules key on, resolved from the diagram's own
  # skinparams (plan 318 slice 8). A spec hands in a default skin to show
  # the rules go blind without it (the absence control).
  getter skin : PlantUML::Render::Skin
  @prims = [] of Prim
  @last_lifeline : Float64? = nil

  # `page`: read one page of a `newpage` diagram (0-based), whose SVG holds
  # only that page: what the reader counts and ranks from the diagram (its
  # messages and returns, notes, groups, delays) is then that page's, the
  # elements between its `newpage` lines. Columns stay the whole diagram's:
  # every page draws every head (plan 318 lane-puml-f1pages, 2026-10-16).
  @first = 0
  @last = 0

  def initialize(@svg, @diagram, skin : PlantUML::Render::Skin? = nil, page : Int32? = nil)
    breaks = @diagram.elements.each_index.select { |i| @diagram.elements[i].is_a?(PlantUML::Newpage) }.to_a
    starts = [0] + breaks.map(&.+(1))
    ends = breaks + [@diagram.elements.size]
    p = page || 0
    raise Failure.new("page #{p}: the diagram has #{starts.size}") unless p < starts.size
    @first, @last = page ? {starts[p], ends[p]} : {0, @diagram.elements.size}
    @skin = skin || PlantUML::Render::Skin.for(@diagram)
    collect(@svg, "")
  end

  # The group a primitive inside an activation bar's untitled `<g><title/>`
  # gets: neither a lifeline group nor the top level, so a delay-cut bar's
  # edge lines (T60) pass neither for a lifeline nor for a message's shape.
  BAR_GROUP = "\u0001bar"

  private def collect(n : OracleSvg::Node, group : String) : Nil
    n.children.each do |c|
      case c.name
      when "g"
        # A legend is drawn around the diagram, not in it: no ref reads it
        # (`OracleRender.legend` compares it), and its rect would
        # otherwise pass for a head or a footbox (slice 5).
        next if c.classes.includes?("legend")
        title = c.children.find(&.name.==("title"))
        collect(c, title ? (title.text.strip.empty? ? BAR_GROUP : title.text) : group)
        if title && !title.text.empty? && (dash = c.children.find { |k| k.name == "line" && k.style("stroke-dasharray") == "5,5" })
          @last_lifeline = dash.f("x1")
        end
      when "title", "defs", "a"
        collect(c, group) if c.name == "a"
      else
        next if c["fill-opacity"]? == "0.00000" || c["fill-opacity"]? == "0"
        @prims << Prim.new(c, group, @last_lifeline)
      end
    end
  end

  def size : {Float64, Float64}
    {@svg["width"].rchop("px").to_f, @svg["height"].rchop("px").to_f}
  end

  # ------------------------------------------------------------ shapes

  # A text's drawn width: its `textLength`, which 1.2026.8 leaves off a
  # one-character text (`A`, `x`; measured 2026-10-11, and `svg_geometry.cr`
  # skips it there for the same reason). Such a text is one glyph's
  # advance, so it is read off the width tables, which `plantumlChecks.plantuml-
  # oracle` holds to the fonts the oracle measures with (decision E).
  def self.text_length(t : OracleSvg::Node, fm : PlantUML::Render::TextMeasure) : Float64
    return t.f("textLength") if t["textLength"]?
    raise Failure.new("a text of #{t.text.size} characters with no textLength: #{t.text.inspect}") unless t.text.size == 1
    fm.width(t.text, t.f("font-size"), bold: t["font-weight"]? == "bold" || t["font-weight"]? == "700",
      mono: t["font-family"]? == "monospace", italic: t["font-style"]? == "italic")
  end

  # A shape's outline points. A path takes `M`, `L` and the cubic `C`,
  # every one of whose numbers comes in x,y pairs; a curve contributes its
  # control points as well as its ends, so its box is its control
  # polygon's, which holds the curve and can reach past the ink. Both SVGs
  # are read the same way, so a comparison stays like for like. A
  # database's drum and a queue's ends are `C` curves, and refusing them
  # left those pages unread past their bands (plan 318
  # lane-puml-glyphreaders, 2026-10-15). `m` and `l` are read as before; any
  # other command (an arc, whose flags are not pairs) is refused by name.
  def self.points(n : OracleSvg::Node) : Array({Float64, Float64})
    case n.name
    when "polygon"
      n["points"].split(',').map(&.to_f).each_slice(2).map { |p| {p[0], p[1]} }.to_a
    when "path"
      d = n["d"]
      raise Failure.new("a path with commands other than M, L and C: #{d[0, 60]}") if d.matches?(/[^MLmlC\d.,\s-]/)
      d.scan(/(-?[\d.]+),(-?[\d.]+)/).map { |m| {m[1].to_f, m[2].to_f} }
    when "line"
      [{n.f("x1"), n.f("y1")}, {n.f("x2"), n.f("y2")}]
    when "rect"
      [{n.f("x"), n.f("y")}, {n.f("x") + n.f("width"), n.f("y") + n.f("height")}]
    when "ellipse"
      [{n.f("cx") - n.f("rx"), n.f("cy") - n.f("ry")}, {n.f("cx") + n.f("rx"), n.f("cy") + n.f("ry")}]
    else
      raise Failure.new("no outline for <#{n.name}>")
    end
  end

  def self.bbox(nodes : Array(OracleSvg::Node)) : Box
    pts = nodes.flat_map { |n| points(n) }
    raise Failure.new("an empty ref") if pts.empty?
    xs, ys = pts.map(&.[0]), pts.map(&.[1])
    Box.new(Span.new(xs.min, xs.max), Span.new(ys.min, ys.max))
  end

  # A node's stroke and fill, as `hex` spells them.
  private def stroke(n : OracleSvg::Node) : String?
    OracleGeometry.hex(n.style("stroke"))
  end

  private def fill(n : OracleSvg::Node) : String?
    OracleGeometry.hex(n["fill"]?)
  end

  # A colour as one spelling: 1.2026.8 shortens `#FF0000` to `#F00` and
  # `#000000` to `#000` where 1.2026.3 writes all six digits (measured
  # 2026-10-11), so every colour the reader compares, the skin's and the
  # SVG's, is read as six upper-case digits. Anything else (`none`, a
  # name) is left as it is.
  def self.hex(c : String?) : String?
    return c unless c
    if m = /\A#([0-9A-Fa-f])([0-9A-Fa-f])([0-9A-Fa-f])\z/.match(c)
      "##{m[1] * 2}#{m[2] * 2}#{m[3] * 2}".upcase
    elsif c.matches?(/\A#[0-9A-Fa-f]{6}\z/)
      c.upcase
    else
      c
    end
  end

  # ------------------------------------------------------------ lifelines

  # **The lifeline of a participant** is the dashed `<line>`s inside the
  # `<g>`s titled with its display name (a delay splits it into two,
  # with one title): one x, and the y span from the
  # first segment's top to the last one's bottom, delay segments
  # included (T1 p02: `line 32.393,44.068 -> 32.393,93.774`; T44: three
  # pieces).
  #
  # Which lifeline is whose is decided by POSITION: the Nth distinct x of
  # the titled lifeline groups, left to right, is the Nth participant.
  # A title cannot decide it: two participants with one stereotype share
  # a title (`<<S>>` twice: `..S..` twice), and 1.2026.3 writes no
  # `data-entity-uid` to key on (measured 2026-10-05). The title stays a
  # check, and a mismatch is a failure, never a guess: it is the
  # participant's name, or `<<stereotype>>` when it has one (`actor "Act
  # Or" as AO <<Human>>` is `..Human..`, burl-ff), with every character
  # but a letter, a digit, a space, `-`, `_` and `.` as `.` (`Ünïcødé`
  # is `.n.c.d.`, `a b-c_d.e(f)g:h/i` is `a b-c_d.e.f.g.h.i`). The
  # parser's participants are already in drawn order, `order` included
  # (`B order 30`, `C order 10`: A, C, B on both sides, 2026-10-05).
  def lifeline(id : String) : Box
    p = @diagram.participant?(id) || raise Failure.new("no participant #{id.inspect}")
    want = OracleGeometry.title(p, @diagram.hides.stereotype?, @skin.underline?)
    cols = lifeline_columns
    drawn = PlantUML::UnlinkedFold.columns(@diagram)
    n = drawn.index { |q| q.same?(p) } || raise Failure.new("#{id.inspect} is hidden (`hide unlinked`), so it has no lifeline")
    unless cols.size == drawn.size
      raise Failure.new("#{cols.size} lifelines drawn for #{drawn.size} participants")
    end
    _, title, lines = cols[n]
    raise Failure.new("the lifeline of #{id.inspect} (column #{n + 1}) is titled #{title.inspect}, not #{want.inspect}") unless title == want
    x = lines[0].f("x1")
    Box.new(Span.new(x, x), Span.new(lines.min_of(&.f("y1")), lines.max_of(&.f("y2"))))
  end

  # A participant's lifeline title as the oracle writes it: its name, or
  # its stereotype's `<<...>>` parts with nothing between them
  # (`<<A>> <<B>>` is titled `..A....B..`, 1.2026.3 and 1.2026.8,
  # 2026-10-11). Under `sequenceParticipant underline` the name carries
  # `<u>` in front (`.u.Alice`, measured 2026-10-11) and a stereotype does
  # not (`..X..`, the same day).
  def self.title(p : PlantUML::Participant, hide_stereotype : Bool = false, underline : Bool = false) : String
    text = if (s = p.stereotype) && !hide_stereotype
             "<<#{s}>>".scan(/<<.*?>>/).join(&.[0])
           else
             first = p.name.split(/\\n|\n/).first? || ""
             underline ? "<u>#{first}" : first
           end
    text.gsub { |ch| ch.ascii_alphanumeric? || ch.in?(' ', '-', '_', '.') ? ch : '.' }
  end

  # Every lifeline column, left to right: its x, its title, its dashed
  # lines (a delay draws several pieces at one x). Two titles at one x
  # are a failure.
  private def lifeline_columns : Array({Float64, String, Array(OracleSvg::Node)})
    by_x = @prims.select { |q| !q.group.empty? && q.group != BAR_GROUP && q.node.name == "line" }.group_by(&.node.f("x1"))
    by_x.keys.sort.map do |x|
      titles = by_x[x].map(&.group).uniq
      raise Failure.new("lifelines titled #{titles.inspect} share x #{x}") unless titles.size == 1
      {x, titles[0], by_x[x].map(&.node)}
    end
  end

  # **A participant's head** is the `<rect>` above the top of its
  # lifeline whose x span contains the lifeline; **its footbox** is the
  # one below the lifeline's bottom (T7: heads at 10..32.946; T1 p02).
  # Each touches the lifeline: a head's bottom is 1 above its top (43.068
  # against 44.068), a footbox starts at its bottom. So a rect that only
  # spans the lifeline's x from further away is not a candidate: under
  # `skinparam padding N`, the warning banner (fill #FFC, x 8, the
  # diagram's width, 8..24.641) spans every lifeline above the heads, and
  # read as a second head of each (plan 318 lane-puml-glyphreaders,
  # measured 2026-10-15 on 1.2026.8 and the shard alike).
  private def head(id : String, foot : Bool) : Box?
    head_node(id, foot).try { |n| OracleGeometry.bbox([n]) }
  end

  private def head_node(id : String, foot : Bool) : OracleSvg::Node?
    life = lifeline(id)
    x, top, bottom = life.x!.lo, life.y!.lo, life.y!.hi
    found = @prims.select do |p|
      n = p.node
      next false unless p.group.empty? && n.name == "rect" && n["width"]? && n.f("x") <= x <= n.f("x") + n.f("width")
      foot ? bottom - 0.5 <= n.f("y") <= bottom + 1.5 : top - 1.5 <= n.f("y") + n.f("height") <= top + 1.5
    end
    return nil if found.empty?
    raise Failure.new("#{found.size} rects could be the #{foot ? "footbox" : "head"} of #{id.inspect}") if found.size > 1
    found[0].node
  end

  # ------------------------------------------------------------ messages

  # One drawn message: its shapes in document order, the y of each of its
  # legs, the label texts drawn after them, and its autonumber (a bold
  # text of the same size, drawn before the label's lines).
  class Drawn
    getter shapes = [] of OracleSvg::Node
    getter ys = [] of Float64
    getter labels = [] of OracleSvg::Node
    getter numbers = [] of OracleSvg::Node
    # The `x`s and `o`s drawn at its ends (`decoration?`), compared by
    # `OracleRender.compare` shape by shape.
    getter decorations = [] of OracleSvg::Node

    def leg?(y : Float64) : Bool
      @ys.any? { |v| (v - y).abs < 0.01 }
    end

    def texts? : Bool
      !@labels.empty? || !@numbers.empty?
    end
  end

  # **The messages** are read off the stream outside the lifeline groups.
  # A message shape is a line in the arrow colour at the arrow thickness, or
  # a polygon filled in the arrow colour: `#181818` and 1 by default, and
  # the diagram's `ArrowColor` and `ArrowThickness` when set (`skin`;
  # 07 T29, T77). The head polygon keeps stroke width 1 whatever the
  # thickness (measured 2026-10-11). A delay's dotted lifeline piece (`1,4`) is
  # never one, though teoz draws it outside the lifeline groups, `#181818`
  # and 0.5 wide, so at `ArrowThickness 0.5` it is every other way an
  # arrow's line (burl-ff's p205, p243, p352; no arrow is drawn `1,4`: a
  # reply is 2,2, `ArrowStyle dashed` 7,7 and `dotted` 1,1). A shape continues the current message if its y is one of
  # that message's legs, or if it is the vertical leg joining a new y.
  # Any other shape starts a new message. Size-13 texts drawn straight
  # after a message's shapes are its label, one per line, and a bold one
  # its autonumber; anything else ends it. A polygon's y is the y its
  # points repeat: a head's tip line (T1 p02: the polygon at 75.774 and
  # the line at 75.774; T21: a self-message's legs at 75.774 and 88.774,
  # joined by a vertical leg).
  #
  # **A `&` row** draws its members on one leg y, each whole before the
  # next: polygon, line, texts (T58; slice 2's `parallel.svg`). So a
  # shape on the current leg still starts a new message once the current
  # one has drawn its texts, or when it is a polygon and the current one
  # already has a polygon and a line on that leg. Where that cannot tell
  # the members apart (an unlabelled pair with another head), the count
  # below disagrees and the failure says so.
  def messages : Array(Drawn)
    @messages ||= read_messages
  end

  @messages : Array(Drawn)? = nil

  # The y span every message is drawn in: from the topmost lifeline's top
  # to the bottommost one's bottom. A head or a footbox lies wholly outside
  # it, so a glyph's own shapes are never read as a message's: a control's
  # head is a circle with a filled `#181818` polygon on it, the arrow
  # colour, and was counted as an arrowhead ("groups the SVG's arrow shapes
  # into 3 and the parser has 1", plan 318 lane-puml-glyphreaders,
  # 2026-10-15). nil when no lifeline is drawn.
  private def body_span : {Float64, Float64}?
    ends = @prims.select { |p| !p.group.empty? && p.group != BAR_GROUP && p.node.name == "line" && p.node.style("stroke-dasharray") }
      .flat_map { |p| [p.node.f("y1"), p.node.f("y2")] }
    ends.empty? ? nil : {ends.min, ends.max}
  end

  # Where a created column's head is drawn, as {x, top, bottom}: on its own
  # lifeline, from that lifeline's top down by the head row's height (as
  # `OracleRender.created_bands` cuts it). A created control's polygon is
  # in the body span, so this keeps it from the arrows too (cr_control,
  # 2026-10-15).
  private def created_windows(span : {Float64, Float64}?) : Array({Float64, Float64, Float64})
    return [] of {Float64, Float64, Float64} unless span
    top = span[0]
    heads = @prims.select { |p| p.group.empty? && p.node.name.in?("rect", "line", "polygon", "path", "ellipse") }
      .flat_map { |p| OracleGeometry.points(p.node).map(&.[1]) }.select(&.<=(top + 0.5))
    return [] of {Float64, Float64, Float64} if heads.empty?
    row = top - heads.min
    @prims.select { |p| !p.group.empty? && p.group != BAR_GROUP && p.node.name == "line" && p.node.style("stroke-dasharray") }
      .group_by(&.group).compact_map do |_, ls|
      from = ls.min_of { |l| {l.node.f("y1"), l.node.f("y2")}.min }
      {ls[0].node.f("x1"), from, from + row} if from > top + 0.5
    end
  end

  private def in_body?(n : OracleSvg::Node, span : {Float64, Float64}?, created : Array({Float64, Float64, Float64})) : Bool
    return true unless span
    pts = OracleGeometry.points(n)
    ys = pts.map(&.[1])
    return false if ys.max < span[0] - 0.5 || ys.min > span[1] + 0.5
    xs = pts.map(&.[0])
    created.none? { |x, from, to| xs.min - 0.5 <= x <= xs.max + 0.5 && ys.min >= from - 1.5 && ys.max <= to + 0.5 }
  end

  private def read_messages : Array(Drawn)
    found = [] of Drawn
    current = nil.as(Drawn?)
    pending = [] of OracleSvg::Node # decorations drawn before their message's first shape
    span = body_span
    created = created_windows(span)
    @prims.each do |p|
      n = p.node
      if p.group.empty? && decoration?(n)
        # Drawn among a message's own shapes; neither one of them nor its end.
        # Tested first: under `ArrowThickness 2` an `x`'s strokes are the
        # arrow thickness too, and read as message shapes (q061, q064, q070).
        if (c = current) && on_leg?(n, c)
          c.decorations << n
        else
          current = nil
          pending << n
        end
      elsif p.group.empty? && n.name == "line" && stroke(n) == "none"
        # An invisible stroke (a `#transparent` arrow's shaft) is drawn among
        # its message's shapes and ends nothing: neither side's is read
        # (`message_shape?`), and ending the message there left its label on
        # no message (burl-ff's c04).
        next
      elsif p.group.empty? && message_shape?(n) && in_body?(n, span, created)
        y = shape_y(n)
        if (c = current) && (c.leg?(y) || vertical_join?(n, c) || slant_join?(n, c)) && !next_member?(n, y, c)
          c.ys << n.f("y2") if n.name == "line" && n["x1"] == n["x2"] && !c.leg?(n.f("y2"))
          c.ys << y unless c.leg?(y)
          c.shapes << n
        else
          current = Drawn.new
          current.decorations.concat(pending)
          pending.clear
          current.ys << y
          current.ys << n.f("y2") if n.name == "line" && n["x1"] == n["x2"]
          current.shapes << n
          found << current
        end
      elsif (c = current) && n.name == "text" && n["font-size"]? == "13"
        n["font-weight"]? ? c.numbers << n : c.labels << n
      else
        current = nil
      end
    end
    unless pending.empty?
      raise Failure.new("#{pending.size} arrow decorations drawn after every message's shapes: no message to put them on")
    end
    arrows = drawn_elements
    unless found.size == arrows.size
      parallel = arrows.index { |el| el.is_a?(PlantUML::Message) ? el.parallel? : el.as(PlantUML::Return).parallel? }
      # The count is of what this rule grouped, not of what the SVG draws:
      # a `&` pair whose heads are drawn as lines (`->>`, `x`) and that has
      # no label groups into one (coordinator, 2026-10-05, from burl-ff).
      raise Failure.new("this rule groups the SVG's arrow shapes into #{found.size} and the parser has #{arrows.size} " \
                        "(messages and returns); the rule cannot say which is which" \
                        "#{parallel ? " (arrow #{parallel + 1} is drawn in parallel, `&`, and its members were not told apart: " \
                           "an unlabelled member with a head drawn as lines cannot be split from its neighbour)" : ""}")
    end
    found
  end

  # Whether `n`, on leg `y` of the current message, starts the next
  # member of a `&` row instead (see `messages`).
  private def next_member?(n : OracleSvg::Node, y : Float64, c : Drawn) : Bool
    return true if c.texts?
    return false unless n.name == "polygon"
    on = c.shapes.select { |s| (shape_y(s) - y).abs < 0.01 }
    on.any?(&.name.==("polygon")) && on.any? { |s| s.name == "line" && s["y1"] == s["y2"] }
  end

  # What draws an arrow, in stream order: every `Message` and every
  # `Return`. A return is drawn but is not a message, so counting
  # messages alone could balance a merged `&` pair against a return and
  # hand message 2 the return's arrow (burl-ff, 2026-10-04). A hidden
  # message (`-[hidden]>`) keeps its row and draws nothing, so it is not
  # here: a shard that drew it groups one arrow more than this and fails
  # on the count (plan 318, lane-puml-f1paint, 2026-10-16).
  private def drawn_elements : Array(PlantUML::Element)
    page_elements.select { |el| (el.is_a?(PlantUML::Message) && !el.arrow.hidden?) || el.is_a?(PlantUML::Return) }
  end

  # Whether message n is hidden, and so has no arrow to read.
  def hidden?(n : Int32) : Bool
    @diagram.messages[n - 1]?.try(&.arrow.hidden?) || false
  end

  # Every colour an arrow is drawn in: the diagram's (`ArrowColor`, or
  # `#181818`), and each message's and return's own (`-[#red]>`, `return
  # #red`; 08 A5b), as the shard resolves them (`MessageTile.colour`,
  # through monochrome). A return with no colour of its own reuses the
  # answered message's, which is here already. The reader knew the
  # diagram's alone, so a coloured arrow grouped into nothing ("into 0 and
  # the parser has 1": c0229, c0367 and 10 more, lane-puml-f1paint).
  private def arrow_colours : Array(String)
    @arrow_colours ||= begin
      own = @diagram.elements.compact_map do |el|
        case el
        when PlantUML::Message then PlantUML::Render::MessageTile.colour(el)
        when PlantUML::Return  then el.color.try { |c| PlantUML::Render::Colour.parse?(c) }
        end
      end
      ([OracleGeometry.hex(@skin.colour!("arrow", PlantUML::Render::Skin::LINE))] + own.map { |c| OracleGeometry.hex(@skin.mono(c)) }).compact
    end
  end

  @arrow_colours : Array(String)? = nil

  # The elements of the page being read (`initialize`'s `page`), or all.
  private def page_elements : Array(PlantUML::Element)
    @diagram.elements[@first...@last]
  end

  # The numbers (1-based, over the whole diagram, as README.md counts
  # them) of the messages on the page being read.
  def message_numbers : Array(Int32)
    mine = page_elements.select(&.is_a?(PlantUML::Message))
    @diagram.messages.each_with_index(1).select { |m, _| mine.any?(&.same?(m)) }.map(&.[1]).to_a
  end

  # The numbers (1-based, over the whole diagram, in `Return` elements
  # alone) of the returns on the page being read. A return is drawn and is
  # no message, so `message_numbers` never named one, and F1 compared no
  # return at all (burl-ff, 2026-10-16: `A -> B ++` / `return r`, its head
  # and shaft moved 5, passed; plan 318 lane-puml-f1return).
  def return_numbers : Array(Int32)
    mine = page_elements.select(&.is_a?(PlantUML::Return))
    all_returns.each_with_index(1).select { |r, _| mine.any?(&.same?(r)) }.map(&.[1]).to_a
  end

  # Return k (as `return_numbers` counts) is the drawn arrow at its place
  # among messages and returns, as `message` finds a message's.
  def return_drawn(k : Int32) : Drawn
    r = all_returns[k - 1]? || raise Failure.new("return #{k}: the parser has #{all_returns.size}")
    messages[drawn_elements.index!(&.same?(r))]
  end

  private def all_returns : Array(PlantUML::Element)
    @diagram.elements.select(&.is_a?(PlantUML::Return))
  end

  # The fills a note outline may have: each shape's skin fill, and each
  # note's inline `#colour` (plan 318, lane-puml-stereo), as drawn.
  private def note_fills : Array(String?)
    fills = PlantUML::Render::Skin::NOTES.map { |k| OracleGeometry.hex(@skin.colour(k, PlantUML::Render::Skin::FILL)) }
    @diagram.elements.each do |el|
      next unless el.is_a?(PlantUML::Note) && (c = el.color) && (v = PlantUML::Render::Colour.parse?(c))
      fills << OracleGeometry.hex(@skin.mono(v))
    end
    fills
  end

  private def message_shape?(n : OracleSvg::Node) : Bool
    case n.name
    when "line"
      # An invisible stroke is no arrow stroke, on either side: 1.2026.8 writes
      # `-[#transparent]->`'s shaft `stroke:none;` with no width, the shard
      # `stroke:none;stroke-width:1;`, and keying on the width read the
      # shard's alone (burl-ff's c04, a false red; lane-puml-f1paint).
      stroke(n) != "none" && arrow_colours.includes?(stroke(n)) && n.style("stroke-width").try(&.to_f?) == @skin.number("arrow", PlantUML::Render::Skin::THICKNESS) &&
        n.style("stroke-dasharray") != "1,4"
    when "polygon"
      arrow_colours.includes?(fill(n))
    else
      false
    end
  end

  private def shape_y(n : OracleSvg::Node) : Float64
    if n.name == "line"
      n.f("y1")
    else
      ys = OracleGeometry.points(n).map(&.[1])
      # A rotated head repeats no y: its tip's, the second point in both
      # writers' order (08 A5d).
      ys.find { |y| ys.count { |v| (v - y).abs < 0.0001 } > 1 } || (ys.size > 1 ? ys[1] : ys.sum / ys.size)
    end
  end

  # An arrow end's decoration: an `x` (two width-2 diagonals in the arrow
  # colour, 10 by 10, across the leg) or an `o` (a circle stroked in the
  # arrow colour, its centre within 1 of the leg: 57.318 on a leg at
  # 58.068). 1.2026.8 draws them among the message's own shapes, between
  # the head and the shaft (`A <-x B`: polygon, the X, then the line) or
  # ahead of the first (`A o<->o B`'s first circle), so a decoration that
  # ended the message split one arrow into two ("groups the SVG's arrow
  # shapes into 2 and the parser has 1": c0221, c0223, c0224, c0319, plan
  # 318 lane-puml-arrowgroup, 2026-10-16). It is passed over, without
  # ending the message, and kept on it (`Drawn#decorations`) when it sits
  # on the open message's leg; otherwise the open message ends and it is
  # held for the next one, as the first circle of `A o<->o B` is (burl-ff,
  # 2026-10-16: skipped and kept nowhere, it was compared by nothing).
  private def decoration?(n : OracleSvg::Node) : Bool
    case n.name
    when "line"
      return false unless stroke(n) != "none" && arrow_colours.includes?(stroke(n)) && n.style("stroke-width") == "2"
      return false if n.f("x1") == n.f("x2") || n.f("y1") == n.f("y2")
      lo, hi = {n.f("y1"), n.f("y2")}.minmax
      ((hi - lo) - 10).abs < 0.01
    when "ellipse"
      arrow_colours.includes?(stroke(n)) && n["rx"]? == n["ry"]? && n.f("rx") <= 5
    else
      false
    end
  end

  # Whether decoration `n` sits on one of `c`'s legs: an `x` spans one, an
  # `o`'s centre is within 1 of one.
  private def on_leg?(n : OracleSvg::Node, c : Drawn) : Bool
    if n.name == "line"
      lo, hi = {n.f("y1"), n.f("y2")}.minmax
      c.ys.any? { |y| lo <= y <= hi }
    else
      c.ys.any? { |y| (n.f("cy") - y).abs <= 1.0 }
    end
  end

  private def vertical_join?(n : OracleSvg::Node, c : Drawn) : Bool
    n.name == "line" && n["x1"] == n["x2"] && c.leg?(n.f("y1"))
  end

  # A slanted arrow's shapes (08 A5d): its shaft runs from the level end to
  # the dropped one, so it joins the message whose heads it reaches by its
  # far end; and a rotated head (no y repeated) joins the head drawn before
  # it while the message has no shaft or label yet, as `<->(10)`'s right
  # head follows its level left one. So does an async head's first stroke,
  # from the dropped tip, after a level filled head (`(5)<->>`, burl-3a's
  # population: x_fwd_02520 and kin); the second stroke and the shaft then
  # meet it on its tip's leg. Before, each landed on a leg of its own and
  # F1 refused the page (the corpus's c0245, c0304, c0344;
  # lane-puml-f1slant, 2026-10-16).
  private def slant_join?(n : OracleSvg::Node, c : Drawn) : Bool
    case n.name
    when "line"
      n["x1"] != n["x2"] && n["y1"] != n["y2"] &&
        (c.leg?(n.f("y2")) || (!c.texts? && c.shapes.none?(&.name.==("line"))))
    when "polygon"
      rotated?(n) && !c.texts? && c.shapes.none?(&.name.==("line"))
    else
      false
    end
  end

  # A polygon with no y repeated: a head a slant has turned (08 A5d).
  private def rotated?(n : OracleSvg::Node) : Bool
    ys = OracleGeometry.points(n).map(&.[1])
    ys.none? { |y| ys.count { |v| (v - y).abs < 0.0001 } > 1 }
  end

  # Message n (README.md counts `Message` elements only) is the drawn
  # arrow at its place among messages and returns.
  def message(n : Int32) : Drawn
    drawn = messages
    msg = @diagram.messages[n - 1]? || raise Failure.new("message #{n}: the parser has #{@diagram.messages.size}")
    drawn[drawn_elements.index!(&.same?(msg))]
  end

  # **A message's arrow** is its leg's y and the x span from the line's
  # start to the arrowhead's tip: the horizontal lines and polygons on
  # that y (T3: lifeline 54.496, tip 52.496, line end 48.496). A `->x`
  # end is two width-2 strokes, not a message shape: the span ends where
  # the shaft does, not at the X (measured: shaft to 55.249, X to 60.249).
  # A slanted arrow (08 A5d) has two legs and no vertical one: its arrow is
  # the box of all its shapes, from the level end's y to the dropped end's.
  def arrow(n : Int32) : Box
    m = message(n)
    if m.ys.size == 2 && m.shapes.none? { |s| s.name == "line" && s["x1"] == s["x2"] }
      return OracleGeometry.bbox(m.shapes)
    end
    raise Failure.new("message #{n} has #{m.ys.size} legs") unless m.ys.size == 1
    y = m.ys[0]
    on = m.shapes.select { |s| (shape_y(s) - y).abs < 0.01 }
    b = OracleGeometry.bbox(on)
    Box.new(b.x, Span.new(y, y))
  end

  # **A self-loop** is the box of its three legs, lines only (T21: legs
  # at 75.774 and 88.774, x 21.473..63.473).
  def self_loop(n : Int32) : Box
    m = message(n)
    raise Failure.new("message #{n} is not a self-message (#{m.ys.size} leg)") unless m.ys.size == 2
    OracleGeometry.bbox(m.shapes.select(&.name.==("line")))
  end

  # **A label's lines** are its texts' distinct baselines. The oracle
  # draws one line as several texts when it has inner spaces (T52's `a
  # much` is `a`, a no-break space and `much`, all at y 69.965).
  def label_lines(n : Int32) : Int32
    message(n).labels.map(&.["y"]).uniq.size
  end

  # **A message's label** is the box of its texts, the autonumber
  # included: from the least x to the greatest x + textLength, and from
  # the first baseline less the font's ascent to the last plus its
  # descent. The SVG carries no ascent; it is the oracle's own Noto Sans
  # (plan 318 decision E: hhea ascent 1069 and descent 293 at FreeType's
  # scale, the tables the shard measures with; T1 p02: `hello`'s baseline
  # 69.965 is its row's top 52.068 + 4 + 13.897).
  def label(n : Int32) : Box
    m = message(n)
    texts = m.labels + m.numbers
    raise Failure.new("message #{n} draws no label") if texts.empty?
    fm = PlantUML::Render::TableMeasure.default
    lefts = texts.map(&.f("x"))
    rights = texts.map { |t| t.f("x") + OracleGeometry.text_length(t, fm) }
    tops = texts.map { |t| t.f("y") - fm.ascent(t.f("font-size")) }
    bottoms = texts.map { |t| t.f("y") + fm.descent(t.f("font-size")) }
    Box.new(Span.new(lefts.min, rights.max), Span.new(tops.min, bottoms.max))
  end

  # ------------------------------------------------------------ bars

  # **An activation bar** is a `<rect>` 10 wide drawn with stroke width
  # 1. It belongs to the participant whose lifeline group it follows in
  # the document (`Prim#follows`), and its centre must sit a multiple of 5
  # right of that lifeline, since nesting moves a bar 5 right (T15:
  # 52.35..62.35 around 57.35; T20: 81.379, 86.379, 91.379 around 86.379).
  # A bar with no lifeline group before it falls back to the centre alone,
  # and is refused as ambiguous when that fits two lifelines: two
  # lifelines a multiple of 5 apart (T69's first source put A and B
  # exactly 50 apart) is where the centre alone cannot decide. **The bar
  # of X at message n** is X's bar whose y span holds message n's arrow --
  # or, on a self-message, its return leg, where a bar it opens starts
  # (A10) -- and of those the innermost, which is the rightmost.
  def bar(id : String, n : Int32) : Box?
    life = lifeline(id).x!.lo
    others = PlantUML::UnlinkedFold.columns(@diagram).map(&.id).reject(&.==(id)).map { |o| lifeline(o).x!.lo }
    # A self-message meets its bars at its return leg (A10, T17, T66).
    y = message(n).ys.last
    bars = @prims.compact_map do |p|
      r = p.node
      next unless r.name == "rect" && r["width"]? == "10" && r.style("stroke-width") == "1"
      c = r.f("x") + 5
      if (fx = p.follows).nil?
        next unless on_lifeline?(c, life)
        if others.any? { |o| on_lifeline?(c, o) }
          raise Failure.new("the bar centred at #{c.round(3)} sits on more than one lifeline")
        end
      else
        next unless (fx - life).abs < 0.0005
        unless on_lifeline?(c, life)
          raise Failure.new("the bar centred at #{c.round(3)} follows #{id.inspect}'s lifeline but is not a multiple of 5 right of it")
        end
      end
      r if r.f("y") <= y + 0.0005 && y <= r.f("y") + r.f("height") + 0.0005
    end
    return nil if bars.empty?
    OracleGeometry.bbox([bars.max_by(&.f("x"))])
  end

  private def on_lifeline?(c : Float64, life : Float64) : Bool
    k = (c - life) / 5
    k > -0.001 && (k - k.round).abs < 0.001 && k.round <= 20
  end

  # ------------------------------------------------------------ notes, frames, crosses

  # The parsed element at n, which must be a `T`, and its rank among
  # elements of that class: the drawn shapes of a kind are matched to it
  # in order.
  private def rank(n : Int32, klass : T.class) : Int32 forall T
    el = @diagram.elements[n - 1]? || raise Failure.new("element #{n}: the diagram has #{@diagram.elements.size}")
    raise Failure.new("element #{n} is a #{el.class.name.sub("PlantUML::", "")}, not a #{T.name.sub("PlantUML::", "")}") unless el.is_a?(T)
    raise Failure.new("element #{n} is not on this page") unless @first < n <= @last
    @diagram.elements[@first...n].count(&.is_a?(T)) - 1
  end

  # **A note's outline** is a path, polygon or rect filled in a note colour
  # (`#FEFFDD` by default; `noteBackgroundColor`, `hnote…`, `rnote…` when
  # set, through `skin`): the
  # `note` path with its fold, an `hnote` hexagon, an `rnote` rect. The
  # fold's own path lies inside the outline drawn just before it and is
  # skipped (T26: 29 by 27 for `n`; T32: hexagon 32 by 25, rect 16 by
  # 25).
  def note(n : Int32) : Box
    k = rank(n, PlantUML::Note)
    outlines = [] of Box
    @prims.each do |p|
      s = p.node
      next unless s.name.in?("path", "polygon", "rect") && note_fills.includes?(fill(s))
      b = OracleGeometry.bbox([s])
      next if (last = outlines.last?) && inside?(b, last)
      outlines << b
    end
    total = page_elements.count(&.is_a?(PlantUML::Note))
    raise Failure.new("the SVG draws #{outlines.size} note outlines and the parser has #{total} notes") unless outlines.size == total
    outlines[k]
  end

  private def inside?(a : Box, b : Box) : Bool
    ax, ay, bx, by = a.x!, a.y!, b.x!, b.y!
    bx.lo <= ax.lo && ax.hi <= bx.hi && by.lo <= ay.lo && ay.hi <= by.hi
  end

  # **A group's frame** is a `<rect fill="none">` with the group's stroke
  # width (1.5, or `sequenceGroupBorderThickness`, through `skin`),
  # matched to the group starts in order (T36: frame x 13, 61.412 tall;
  # T39: outer at 13, inner at 32). A `ref over` draws the same rect, but
  # its tab, a width-2 path, comes right after it, where a group draws
  # its tab before (T59, measured 2026-10-05); such a rect is skipped.
  #
  # 1.2026.8 draws each group's frame rect twice: once ahead of the
  # lifelines and again after its tab, where 1.2026.3 drew its only one
  # (measured 2026-10-15, `group g [lbl]` around one message; the two are
  # not adjacent, so note 453's "consecutive" did not fit). Two groups
  # never share a frame's four numbers (a nested one is inset, a later one
  # lower), so a frame repeated exactly is one frame, and the last copy of
  # each is kept, which puts them in 1.2026.3's order.
  def frame(n : Int32) : Box
    k = rank(n, PlantUML::GroupStart)
    frames = @prims.each_with_index.select do |p, i|
      p.node.name == "rect" && p.node["fill"]? == "none" && p.node.style("stroke-width").try(&.to_f?) == @skin.number("group", PlantUML::Render::Skin::THICKNESS) &&
        !@prims[i + 1]?.try { |q| q.node.name == "path" && q.node.style("stroke-width") == "2" }
    end.map(&.[0]).to_a
    frames = frames.reverse.uniq { |p| %w(x y width height).map { |a| p.node[a]? } }.reverse
    total = page_elements.count(&.is_a?(PlantUML::GroupStart))
    raise Failure.new("the SVG draws #{frames.size} frames and the parser has #{total} groups") unless frames.size == total
    OracleGeometry.bbox([frames[k].node])
  end

  # **A destroy cross** is a pair of width-2 lines in the cross colour
  # (`#A80036`, or `sequenceLifeLineBorderColor`, through `skin`; T49: 18 by
  # 18), centred on its participant's innermost bar: on the lifeline at
  # depth 0 or 1, a multiple of 5 right of it deeper (T72). A stroke belongs
  # to the one lifeline it sits a multiple of 5 right of. Where it fits
  # several (lifelines a multiple of 5 apart), the lifeline group it follows
  # in the document decides, as for a bar (`Prim#follows`); if that does
  # not, it is refused as ambiguous. Document order alone does not decide:
  # 1.2026.8 draws a free destroy's cross with the tiles, after the last
  # lifeline group (burl-ff and burl-3a, 2026-10-05). None there means not
  # drawn (T50).
  #
  # "None there" is an answer a blind rule gives too, so the colour is
  # cross-checked by shape: a width-2 line running 18 across and 18 down is
  # a cross stroke whatever its colour, and one in a colour the skin did not
  # predict is a failure, not an absent cross. (A `->x` end is the other
  # width-2 diagonal teoz draws, 10 by 10 in the arrow colour; measured
  # 2026-10-11.)
  def cross(id : String) : Box?
    x = lifeline(id).x!.lo
    others = PlantUML::UnlinkedFold.columns(@diagram).map(&.id).reject(&.==(id)).map { |o| lifeline(o).x!.lo }
    want = OracleGeometry.hex(@skin.colour!("cross", PlantUML::Render::Skin::LINE))
    diagonals = @prims.select do |p|
      n = p.node
      n.name == "line" && n.style("stroke-width") == "2" &&
        ((n.f("x2") - n.f("x1")).abs - 18).abs < 0.01 && ((n.f("y2") - n.f("y1")).abs - 18).abs < 0.01
    end
    if stray = diagonals.find { |p| stroke(p.node) != want }
      raise Failure.new("a cross stroke is drawn in #{stroke(stray.node).inspect}, where this diagram's skin predicts #{want}")
    end
    strokes = diagonals
    mine = strokes.compact_map do |p|
      c = (p.node.f("x1") + p.node.f("x2")) / 2
      next unless on_lifeline?(c, x)
      rivals = others.select { |o| on_lifeline?(c, o) }
      next p.node if rivals.empty?
      fx = p.follows
      next if fx && rivals.any? { |o| (fx - o).abs < 0.0005 }
      next p.node if fx && (fx - x).abs < 0.0005
      raise Failure.new("the cross stroke centred at #{c.round(3)} sits a multiple of 5 right of more than one lifeline")
    end
    return nil if mine.empty?
    raise Failure.new("#{mine.size} cross strokes on #{id.inspect}'s lifeline, not 2") unless mine.size == 2
    OracleGeometry.bbox(mine)
  end

  # **A delay's row** is the y span of the lifeline segments drawn in the
  # delay's dotted style (`1,4`; drawn between the two halves of each
  # lifeline's group, outside them), the k-th such span for the k-th delay
  # (T44: 83.774..111.774).
  def delay_row(n : Int32) : Box
    k = 0
    @diagram.elements[@first...n].each { |el| k += 1 if el.is_a?(PlantUML::Spacer) && el.kind.delay? }
    spans = @prims.select { |p| p.node.name == "line" && p.node.style("stroke-dasharray") == "1,4" }
      .map { |p| {p.node.f("y1"), p.node.f("y2")} }.uniq.sort
    span = spans[k - 1]? || raise Failure.new("delay #{k}: the SVG draws #{spans.size} delay spans")
    Box.new(nil, Span.new(span[0], span[1]))
  end

  # **The diagram's left and top edges** are the drawn content's border:
  # the least x and y over every visible shape. A text's top is not in
  # the SVG (it has a baseline), so a text above every other shape makes
  # the top edge unreadable (T51: the found message starts at the left
  # edge, x 10).
  def edge(kind : String) : Box
    shapes = @prims.map(&.node).reject(&.name.==("text"))
    b = OracleGeometry.bbox(shapes)
    if kind == "diagram left"
      texts = @prims.map(&.node).select(&.name.==("text"))
      x = ([b.x!.lo] + texts.map(&.f("x"))).min
      Box.new(Span.new(x, x), nil)
    else
      if @prims.any? { |p| p.node.name == "text" && p.node.f("y") <= b.y!.lo }
        raise Failure.new("a text is drawn at the top, and a text's top is not in the SVG")
      end
      Box.new(nil, Span.new(b.y!.lo, b.y!.lo))
    end
  end

  # ------------------------------------------------------------ paint

  # **How a ref is painted** is read off the shapes its recovery rule
  # found above, so a paint step cannot pass on a shape the geometry steps
  # would not call that ref (plan 318 slice 8):
  #
  # - a head or footbox: its rect, and the texts inside it (the name);
  # - a lifeline: its dashed lines; a delay's row: its dotted ones;
  # - an arrow: the shaft's stroke and the head's fill, and its label's
  #   texts; a self-loop: its legs; a label: its texts;
  # - a bar, a cross, a note: the shapes whose box is that ref's box;
  # - a group's frame: the frame rect's stroke, and the fill of the body
  #   rect drawn under it with the same box (`sequenceGroupBodyBackground
  #   Color`, measured 2026-10-11: drawn before the lifelines, `none` when
  #   there is none).
  #
  # Every shape of a ref must agree on each field, or the step fails
  # naming both values.
  def paint(ref : GeometrySteps::Ref) : GeometrySteps::Paint
    raise GeometrySteps::Unrecoverable.new("#{ref.text}: paint is read off a base ref, not an edge") if ref.inner
    case ref.kind
    when "head", "footbox"
      n = head_node(ref.name.not_nil!, ref.kind == "footbox") || raise Failure.new("#{ref.text} is not drawn")
      # A head's italic texts are its stereotype lines, the rest its name
      # (plan 318, lane-puml-stereo).
      stereo, name = texts_in(OracleGeometry.bbox([n])).partition { |t| t["font-style"]? == "italic" }
      fills = stereo.map { |t| fill(t) }.uniq
      raise Failure.new("#{ref.text}'s stereotype lines disagree on fill: #{fills.inspect}") if fills.size > 1
      painted(ref, [n], name).copy_with(stereotype_fill: fills.first?)
    when "lifeline"
      painted(ref, lifeline_lines(ref.name.not_nil!), [] of OracleSvg::Node)
    when "arrow"
      m = message(ref.n.not_nil!)
      raise Failure.new("message #{ref.n} has #{m.ys.size} legs") unless m.ys.size == 1
      lines = m.shapes.select(&.name.==("line"))
      heads = m.shapes.select(&.name.==("polygon"))
      shaft = painted(ref, lines, m.labels)
      fill = heads.empty? ? nil : painted(ref, heads, [] of OracleSvg::Node).fill
      shaft.copy_with(fill: fill)
    when "self-loop"
      m = message(ref.n.not_nil!)
      painted(ref, m.shapes.select(&.name.==("line")), m.labels)
    when "label"
      m = message(ref.n.not_nil!)
      painted(ref, [] of OracleSvg::Node, m.labels + m.numbers)
    when "bar", "cross", "note"
      b = base_box(ref) || raise Failure.new("#{ref.text} is not drawn")
      shapes = shapes_with_box(b)
      shapes = shapes.select { |s| s.name == "line" } if ref.kind == "cross"
      painted(ref, shapes, ref.kind == "note" ? texts_in(b) : [] of OracleSvg::Node)
    when "frame"
      b = frame(ref.n.not_nil!)
      both = shapes_with_box(b)
      frame = both.select { |s| fill(s) == "none" }
      body = both - frame
      raise Failure.new("#{body.size} body rects under #{ref.text}") if body.size > 1
      painted(ref, frame, [] of OracleSvg::Node).copy_with(fill: body.first?.try { |s| fill(s) } || "none")
    when "row"
      b = delay_row(ref.n.not_nil!)
      lines = @prims.map(&.node).select do |n|
        n.name == "line" && n.style("stroke-dasharray") == "1,4" && n.f("y1") == b.y!.lo && n.f("y2") == b.y!.hi
      end
      painted(ref, lines, [] of OracleSvg::Node)
    else
      raise GeometrySteps::Unrecoverable.new("#{ref.text}: no paint rule")
    end
  end

  # The SVG's background, from the root's `background:` style: absent
  # under `BackgroundColor transparent` (measured 2026-10-11).
  def background : String?
    @svg["style"]?.try { |s| s[/background:([^;]+)/, 1]? }
  end

  private def lifeline_lines(id : String) : Array(OracleSvg::Node)
    life = lifeline(id).x!.lo
    @prims.select { |p| !p.group.empty? && p.group != BAR_GROUP && p.node.name == "line" && p.node.f("x1") == life }.map(&.node)
  end

  # The filled or stroked shapes outside the lifeline groups whose box is
  # `b`, to the oracle's printed precision.
  private def shapes_with_box(b : Box) : Array(OracleSvg::Node)
    @prims.compact_map do |p|
      n = p.node
      next unless n.name.in?("rect", "path", "polygon", "ellipse", "line")
      nb = OracleGeometry.bbox([n])
      next unless (nb.x!.lo - b.x!.lo).abs < 0.0005 && (nb.x!.hi - b.x!.hi).abs < 0.0005
      next unless (nb.y!.lo - b.y!.lo).abs < 0.0005 && (nb.y!.hi - b.y!.hi).abs < 0.0005
      n
    end
  end

  # The texts whose start and baseline lie inside `b`.
  private def texts_in(b : Box) : Array(OracleSvg::Node)
    @prims.map(&.node).select do |n|
      n.name == "text" && b.x!.lo <= n.f("x") <= b.x!.hi && b.y!.lo <= n.f("y") <= b.y!.hi
    end
  end

  private def painted(ref : GeometrySteps::Ref, shapes : Array(OracleSvg::Node), texts : Array(OracleSvg::Node)) : GeometrySteps::Paint
    raise Failure.new("#{ref.text}: no shape or text to read paint off") if shapes.empty? && texts.empty?
    one = ->(what : String, values : Array(String?)) do
      vs = values.uniq
      raise Failure.new("#{ref.text}'s shapes disagree on #{what}: #{vs.inspect}") if vs.size > 1
      vs.first?
    end
    GeometrySteps::Paint.new(
      fill: one.call("fill", shapes.map { |s| fill(s) }.reject(&.nil?)),
      stroke: one.call("stroke", shapes.map { |s| stroke(s) }),
      width: one.call("stroke width", shapes.map(&.style("stroke-width"))).try(&.to_f),
      dash: one.call("dash", shapes.map(&.style("stroke-dasharray"))),
      radius: one.call("corner radius", shapes.map(&.["rx"]?)).try(&.to_f),
      text_fill: one.call("text fill", texts.map { |t| fill(t) }),
      underline: texts.empty? ? nil : one.call("underline", texts.map { |t| t["text-decoration"]? }) == "underline")
  end

  def base_box(ref : GeometrySteps::Ref) : Box?
    case ref.kind
    when "head"         then head(ref.name.not_nil!, foot: false)
    when "footbox"      then head(ref.name.not_nil!, foot: true)
    when "lifeline"     then lifeline(ref.name.not_nil!)
    when "arrow"        then arrow(ref.n.not_nil!)
    when "self-loop"    then self_loop(ref.n.not_nil!)
    when "label"        then label(ref.n.not_nil!)
    when "bar"          then bar(ref.name.not_nil!, ref.n.not_nil!)
    when "cross"        then cross(ref.name.not_nil!)
    when "note"         then note(ref.n.not_nil!)
    when "frame"        then frame(ref.n.not_nil!)
    when "row"          then delay_row(ref.n.not_nil!)
    when "diagram left" then edge(ref.kind)
    when "diagram top"  then edge(ref.kind)
    else
      raise GeometrySteps::Unrecoverable.new("#{ref.text}: no recovery rule")
    end
  end
end
