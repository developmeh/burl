require "../../src/plantuml/render"
require "./oracle_steps"

# The shard's renderer against the oracle (plan 318, decision F). Only
# `checks.plantuml-oracle` loads this file, through
# `../oracle_features.cr`: it needs the oracle's SVG.
module OracleRender
  # Equal to three decimals (decision G), as closely as the picture oracle
  # can say. 1.2026.8 prints a value rounded to 3 decimals where the shard
  # prints it rounded to 4 (1.2026.3's convention, which a strict
  # `< 0.0005` was enough for), so the two prints of one number can sit
  # 0.0005 + 0.00005 apart: a lifeline at 85.2165 in the shard is 85.217
  # in 1.2026.8 (measured 2026-10-15). That is CLOSE, and every number is
  # compared as the SVG prints it.
  #
  # So an edge the SVG does not print is not compared. A head's and a
  # footbox's far edges are `x + width` and `y + height`, and a label's
  # `x + textLength`; their printed parts are compared instead, each at
  # CLOSE (`PRINTED_EXTENT`, and the label texts below). A sum carries
  # both roundings: c0118 (02:668), the head of "Third", is x 164.1096,
  # width 48.4398 in the shard and x 164.11, width 48.44 in 1.2026.8, so
  # its right edge is 0.0006 apart while each part is within CLOSE (0.0004,
  # 0.0002). The history: VS first compared the sum at CLOSE and claimed,
  # without measuring it, that the corpus then failed nowhere (c0118,
  # c0132 and c0712 did). 32bef6b6 then compared the sum at twice CLOSE,
  # which burl-ff showed lets a width 0.0016 out through when x leans the
  # other way (x 99.9995, width 50.0016 against 100, 50). This replaces it.
  # The 1e-9 is for the float subtraction, as in `GeometrySteps`.
  CLOSE = 0.00055 + 1e-9

  # How each ref kind's box is printed, {x, y} (`same?`). A head or a
  # footbox is one rect (`OracleGeometry#head_node`), so its far edges are
  # not compared and its printed width and height are: the box's hi - lo,
  # which for one rect is exactly that. A label's far x edge is not
  # compared either; each of its texts' x and textLength is (`compare`).
  # Its y edges are a printed baseline and a font constant both sides
  # share. Every other kind `compare` reads is bounded by printed points.
  PRINTED = {
    "head"    => {:extent, :extent},
    "footbox" => {:extent, :extent},
    "label"   => {:near, :edges},
  }

  # Sources slice 1 draws, each wrapped in `@startuml` / `!pragma teoz
  # true` / `@enduml`. Every direction, line style and column order the
  # slice claims to draw is here once.
  CORPUS = [
    "Alice -> Bob : hello",
    "A -> B",
    "B -> A : back",
    "A <- B : left",
    "A <-- B",
    "A --> B : dotted",
    "participant A\nparticipant B\nparticipant C\nA -> C : skips B",
    "A -> B : one\nB -> C : two\nC -> A : three",
    "participant Zed\nparticipant Amy\nAmy -> Zed : leftward by declaration",
    "Alice -> Bob : a much much longer label here so that the column moves",
    "\"Long Participant Name\" -> X : hi",
    "participant \"Display\" as P\nP -> Q : alias",
    "A -> B : ünïcödé lâbel",
    "participant A\nparticipant B\nparticipant C\nparticipant D\nA -> D : far\nD -> B : mid\nB <- C : x\nC --> A",
    # Slice 2. Each message is compared by its arrow (a self-message by its
    # loop), its label's box and each of its label's texts.
    "A -> B : first\\nsecond\nB -> A : \\nempty first line",
    "autonumber\nA -> B : x\nB -> A\nA -> B : two\\nlines",
    "autonumber 9\nA -> B : nine\nA -> B : ten",
    "skinparam maxMessageSize 60\nA -> B : wrap these words please\nB -> A : averyveryverylongsingleword",
    "skinparam sequenceMessageAlign right\nA -> B : two\\nlines here\nB -> A : y",
    "skinparam sequenceMessageAlign reversedirection\nA -> B : rightward\nB -> A : leftward",
    "skinparam responseMessageBelowArrow true\nA -> B : x\nB --> A : under\nA <- B : also",
    "participant \"Ünïcødé\" as U\nU -> B : a–b",
    # Long enough that the label, not the heads, sets the gap, so an en
    # dash measured as itself (500 units, not 322) moves B: the nix
    # absence control for W1 passed on the entry above alone.
    "A -> B : one–two–three–four–five",
    # Slice 2 after burl-ff's label probe: what the label box now sees.
    "participant A\nparticipant B\n[-> B : f",
    "participant A\nparticipant B\nparticipant C\n[<- C : fo\nautonumber\n[-> B : fou",
    "skinparam sequenceMessageAlign center\nparticipant A\nparticipant B\nparticipant C\nA ->] : x\n[-> B : f",
    "skinparam sequenceMessageAlign right\nparticipant A\nparticipant B\nparticipant C\nA ->] : x\nB <- B : two\\nlines",
    "skinparam sequenceMessageAlign direction\nparticipant A\nparticipant B\nparticipant C\nC -> A : two\\nlonger line\nA -> C : two\\nlonger line",
    "skinparam sequenceMessageAlign reversedirection\nautonumber\nparticipant A\nparticipant B\nparticipant C\nA -> C : two\\nlonger line",
    "skinparam sequenceMessageAlign center\nA -> A : two\\nlines\nA -> B : x",
    "A -> B : one\n& C -> D : a two\\nline\nA -> D : after",
    "A -> B\n& C -> D\nB -> C : x",
    # Slice 5: hide unlinked, footbox and stereotype.
    "hide unlinked\nparticipant A\nparticipant C\nparticipant B\nA -> B : hi",
    "hide footbox\nhide stereotype\nparticipant A <<S>>\nA -> B : hi",
    # Boxes, none last (a last box's canvas is 1.2026.8's, ruling I).
    "box \"one\"\nparticipant A\nparticipant B\nend box\nparticipant C\nA -> C : x",
    "box \"outer\"\nbox \"inner\"\nparticipant A\nend box\nparticipant B\nend box\nparticipant C\nA -> C : x",
    # A self-loop or a left note on a box's first column was here until
    # 2026-10-12: the box now clears it as 1.2026.8 does (#2791, Paul
    # 2026-10-11: pictures target 1.2026.8), so this live 1.2026.3 corpus
    # cannot hold it. render_spec checks those shapes against recorded
    # 1.2026.8 SVGs (`box-self-2791`, `box-note-left-first-column`).
    "box \"f\"\nparticipant A\nend box\nparticipant B\n[-> A : found\nA ->] : lost",
    "skinparam BoxPadding 30\nbox \"one\"\nparticipant A\nend box\nparticipant B\nA -> B : x",
    "box \"a much longer outer title\"\nbox \"in\"\nparticipant A\nend box\nparticipant B\nend box\nparticipant C\nA -> C : x",
    # Legends (slice 5): each placement, a wide one, two lines, one-line.
    "A -> B : hi\nlegend\nhello\nendlegend",
    "A -> B : hi\nlegend top right\nhello\nendlegend",
    "A -> B : hi\nlegend bottom left\nfirst line\nsecond longer line\nendlegend",
    "A -> B : hi\nlegend hello one line",
    "A -> B : hi\n== d ==\nA -> B\n[-> A : f\nlegend\na legend line much wider than the whole diagram is\nendlegend",
    "box \"bx\"\nparticipant A\nend box\nparticipant B\nparticipant C\nA -> C : hi\nlegend top\nhello\nendlegend",
    # Head edges that are sums of two printed numbers, off by more than one
    # print's rounding (c0118, 02:668; c0132, 02:1024): compared by parts.
    "participant Third order 30\nparticipant First order 10\nZed -> Amy\nFirst -> Third",
    "participant \"Long Name\" as L\n\"Long Name\" -> Bob",
    # Glyph heads (lane-puml-glyphheads, 2026-10-15): read by the head and
    # footbox bands, which `head_node` cannot read. Control, database and
    # queue are not here: F1's other readers refuse their pages (plan 318
    # backlog, note 453).
    "actor X\nparticipant B\nX -> B : hi",
    "boundary X <<S>>\nparticipant B\nX -> B : hi",
    "entity \"A long glyph name\" as X\nparticipant B\nX -> B : hi",
    "collections X\ncollections Y\nX -> Y : hi",
    "box \"bx\"\nactor X\nend box\nparticipant B\nX -> B : hi",
    # A group frame before a box column (lane-puml-boxclear, 2026-10-15):
    # the push carries the box title's margin, short and long.
    "group g\nA -> B : m\nend\nbox X\nparticipant C\nend box\nC -> A : c",
    "group g\nA -> B : m\nend\nbox \"a long box title text\"\nparticipant C\nend box\nC -> A : c",
    "participant A\nparticipant B\nparticipant C\nC <- C : a reverse loop label\ngroup g\nA -> B : m\nend",
  ]

  def self.source(body : String) : String
    "@startuml\n!pragma teoz true\n#{body}\n@enduml"
  end

  def self.lays_out?(source : String) : Bool
    PlantUML::Render::Layout.compute(PlantUML.parse(source))
    true
  rescue PlantUML::Render::Refused
    false
  end

  def self.shard_svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  def self.geometry(svg : String, source : String) : OracleGeometry
    OracleGeometry.new(OracleSvg.parse(svg), PlantUML.parse(source))
  end

  # The scenario's geometry Thens, run on `OracleGeometry` over the
  # shard's SVG.
  def self.run_on_shard(sc : Gherkin::Scenario, source : String) : Nil
    g = geometry(shard_svg(source), source)
    ran = 0
    sc.steps.each do |s|
      next unless s.keyword == "Then"
      found = GeometrySteps.matching(s.text)
      next unless found.size == 1
      d, m = found.first
      begin
        d.body.call(g, m)
      rescue e : GeometrySteps::Failure | GeometrySteps::Unrecoverable
        raise OracleSteps::Failure.new("#{s}: #{e.message}")
      end
      ran += 1
    end
    raise OracleSteps::Failure.new("no geometry step ran") if ran == 0
  end

  # Every ref slice 1 draws, off both SVGs, equal to three decimals.
  # Whether `m` is drawn with an autonumber, so has a label even when
  # it has no text.
  def self.numbered?(d : PlantUML::Diagram, m : PlantUML::Message) : Bool
    i = d.elements.index! { |el| el.same?(m) }
    !PlantUML::AutonumberFold.fold(d)[i]?.nil?
  end

  # A legend's rect and lines as drawn: one entry per element in its
  # `<g class="legend">`, its name (or its text) and its numbers.
  def self.legend(svg : String) : Array({String, Array(Float64)})
    group = nil
    OracleSvg.parse(svg).each_descendant { |n| group ||= n if n.name == "g" && n.classes.includes?("legend") }
    return [] of {String, Array(Float64)} unless g = group
    g.children.compact_map do |n|
      case n.name
      when "rect" then {"rect", %w(x y width height).map { |k| n.f(k) }}
      when "text" then {n.text, %w(x y).map { |k| n.f(k) }}
      end
    end
  end

  def self.compare(source : String) : Nil
    oracle = OracleSteps.run("svg", source)
    raise OracleSteps::Failure.new("the oracle exits #{oracle.exit}") unless oracle.exit == 0
    # The legend (slice 5): its rect and each line, where either side
    # draws one. The steps have no legend ref, so it is read here.
    a, b = legend(oracle.stdout), legend(shard_svg(source))
    unless a.size == b.size && a.zip(b).all? { |p, q| p[0] == q[0] && p[1].zip(q[1]).all? { |u, v| (u - v).abs < CLOSE } }
      raise OracleSteps::Failure.new("the legend: the oracle draws #{a}, the shard #{b}")
    end
    # The heads and footboxes first, primitive by primitive (`bands`): they
    # need no reader of the diagram's other shapes, which a glyph can confuse
    # (a database's curves, a collections' two rects).
    {"the head row", "the footbox row"}.each_with_index do |what, i|
      if why = band_difference(bands(oracle.stdout)[i], bands(shard_svg(source))[i])
        raise OracleSteps::Failure.new("#{what}: #{why}")
      end
    end
    o = geometry(oracle.stdout, source)
    s = geometry(shard_svg(source), source)
    d = PlantUML.parse(source)
    # A head ref only for a `participant`, whose head is one rect. Any other
    # kind's head is a glyph (a collections' or a queue's is two rects, and
    # `head_node` refuses those as ambiguous before anything is compared),
    # so it is read in its band instead, below.
    refs = PlantUML::UnlinkedFold.columns(d).flat_map do |p|
      kinds = p.kind.participant? ? ["the lifeline", "the head", "the footbox"] : ["the lifeline"]
      kinds.map { |k| "#{k} of #{p.id.inspect}" }
    end
    d.messages.each_with_index(1) do |m, n|
      refs << (m.from == m.to ? "the self-loop of message #{n}" : "message #{n}'s arrow")
      # A label's box: where its texts are, which no other ref sees
      # (burl-ff's S2-1 and S2-2 were label positions alone).
      refs << "message #{n}'s label" if m.label.presence || OracleRender.numbered?(d, m)
    end
    refs += ["the left edge of the diagram", "the top edge of the diagram"]
    refs.each do |text|
      ref = GeometrySteps.parse_ref(text)
      # Absent on both sides: a footbox under `hide footbox`, or a head that
      # is not a rect (an actor's figure, a database's drum, ...), which
      # `head_node` does not read. Neither is agreement by itself: every
      # head and footbox is compared primitive by primitive in its band
      # (`bands`, below), whatever its shape.
      a, b = o.box(ref), s.box(ref)
      next if a.nil? && b.nil?
      raise OracleSteps::Failure.new("#{text}: the oracle draws #{a ? show(a) : "nothing"}, the shard #{b ? show(b) : "nothing"}") unless a && b
      next if same?(a, b, PRINTED[GeometrySteps.chain(ref).last.kind]? || {:edges, :edges})
      raise OracleSteps::Failure.new("#{text}: the oracle draws #{show(a)}, the shard #{show(b)}")
    end
    OracleSteps.eq("the canvas", s.size, o.size)
    (1..d.messages.size).each { |n| OracleSteps.eq("message #{n}'s label lines", s.label_lines(n), o.label_lines(n)) }
    # And each text where it is drawn: a box cannot see how the lines sit
    # inside it (burl-ff's S2-2, lines aligned within the block). Its width
    # too, as printed (`text_length`: a width table for the one-character
    # text 1.2026.8 prints none for), which is the label's far edge.
    fm = PlantUML::Render::TableMeasure.default
    (1..d.messages.size).each do |n|
      at = ->(g : OracleGeometry) { (g.message(n).numbers + g.message(n).labels).map { |t| {t.text, t.f("x"), t.f("y"), OracleGeometry.text_length(t, fm)} } }
      a, b = at.call(o), at.call(s)
      ok = a.size == b.size && a.zip(b).all? { |p, q| p[0] == q[0] && (p[1] - q[1]).abs < CLOSE && (p[2] - q[2]).abs < CLOSE && (p[3] - q[3]).abs < CLOSE }
      raise OracleSteps::Failure.new("message #{n}'s label texts: the oracle draws #{a}, the shard #{b}") unless ok
    end
  end

  # Each axis of two boxes, compared as `PRINTED` says the SVG prints it:
  # `:edges`, both edges at CLOSE (printed points); `:extent`, the near
  # edge and the width or height at CLOSE (one rect); `:near`, the near
  # edge alone, its far edge checked through its parts elsewhere.
  def self.same?(a : GeometrySteps::Box, b : GeometrySteps::Box, modes : {Symbol, Symbol} = {:edges, :edges}) : Bool
    [a.x, a.y].zip([b.x, b.y], modes.to_a).all? do |p, q, mode|
      next p.nil? && q.nil? if p.nil? || q.nil?
      far = case mode
            when :extent then ((p.hi - p.lo) - (q.hi - q.lo)).abs
            when :near   then 0.0
            else              (p.hi - q.hi).abs
            end
      (p.lo - q.lo).abs < CLOSE && far < CLOSE
    end
  end

  private def self.show(b : GeometrySteps::Box) : String
    [b.x, b.y].map { |s| s ? "#{s.lo.round(4)}..#{s.hi.round(4)}" : "-" }.join(" by ")
  end

  # One drawn primitive of a band: its tag, its text, the names of its
  # geometric attributes and a path's command letters (`key`), and every
  # number those attributes print, with a text's width (`nums`).
  record BandPrim, key : String, nums : Array(Float64) do
    def to_s(io)
      io << key << ' ' << nums.map(&.round(4)).join(',')
    end
  end

  BAND_TAGS = {"rect", "line", "polygon", "polyline", "path", "ellipse", "circle", "text"}
  BAND_GEOM = %w(x y width height x1 y1 x2 y2 cx cy r rx ry points d)

  # The head row and the footbox row of an SVG: every drawn primitive wholly
  # above the topmost lifeline, and every one wholly below the bottommost
  # (dashed `<line>`s). `head_node` reads a head only when it is one rect,
  # so a glyph head (an actor's ellipse and path, a database's drum, a
  # queue, ...) was never compared, and absent on both sides passed for
  # agreement (burl-ff's finding on plan 318's backlog, 2026-10-15). A band
  # reads every head, whatever its shape, with its name, its stereotype and
  # any box title above the lifelines. Both empty when no lifeline is drawn.
  def self.bands(svg : String) : {Array(BandPrim), Array(BandPrim)}
    nodes = [] of OracleSvg::Node
    OracleSvg.parse(svg).each_descendant do |n|
      next unless BAND_TAGS.includes?(n.name)
      next if n["fill-opacity"]?.try(&.to_f?) == 0.0
      nodes << n
    end
    lifelines = nodes.select { |n| n.name == "line" && n.style("stroke-dasharray") }
    return {[] of BandPrim, [] of BandPrim} if lifelines.empty?
    top = lifelines.min_of { |l| {l.f("y1"), l.f("y2")}.min }
    bottom = lifelines.max_of { |l| {l.f("y1"), l.f("y2")}.max }
    fm = PlantUML::Render::TableMeasure.default
    heads, feet = [] of BandPrim, [] of BandPrim
    nodes.each do |n|
      next if lifelines.includes?(n)
      ys = band_ys(n)
      next if ys.empty?
      prim = band_prim(n, fm)
      if ys.max <= top + CLOSE
        heads << prim
      elsif ys.min >= bottom - CLOSE
        feet << prim
      end
    end
    {heads, feet}
  end

  private def self.numbers(s : String) : Array(Float64)
    s.scan(/-?\d+(?:\.\d+)?(?:e-?\d+)?/).map(&.[0].to_f)
  end

  # A primitive's y values: a text's baseline, a circle's or an ellipse's
  # top and bottom, and every second number of a point list or a path (all
  # of whose commands here take x,y pairs).
  private def self.band_ys(n : OracleSvg::Node) : Array(Float64)
    case n.name
    when "text"    then [n.f("y")]
    when "rect"    then [n.f("y"), n.f("y") + n.f("height")]
    when "line"    then [n.f("y1"), n.f("y2")]
    when "ellipse" then [n.f("cy") - n.f("ry"), n.f("cy") + n.f("ry")]
    when "circle"  then [n.f("cy") - n.f("r"), n.f("cy") + n.f("r")]
    else
      nums = numbers(n[n.name == "path" ? "d" : "points"]? || "")
      nums.each_slice(2).compact_map(&.[1]?).to_a
    end
  end

  private def self.band_prim(n : OracleSvg::Node, fm : PlantUML::Render::TextMeasure) : BandPrim
    names = BAND_GEOM.select { |a| n[a]? }
    nums = names.flat_map { |a| numbers(n[a]) }
    letters = n["d"]?.try(&.gsub(/[^A-Za-z]/, "")) || ""
    if n.name == "text"
      nums << OracleGeometry.text_length(n, fm)
    end
    BandPrim.new("#{n.name} #{n.name == "text" ? n.text.inspect : ""} #{names.join(',')} #{letters}".strip, nums)
  end

  # nil when two bands pair one to one, every number at CLOSE (each is a
  # printed number), else the first primitive each side has unmatched.
  def self.band_difference(oracle : Array(BandPrim), shard : Array(BandPrim)) : String?
    left = oracle.dup
    extra = nil
    shard.each do |p|
      if i = left.index { |q| q.key == p.key && q.nums.size == p.nums.size && q.nums.zip(p.nums).all? { |u, v| (u - v).abs < CLOSE } }
        left.delete_at(i)
      else
        extra ||= p
      end
    end
    return nil if extra.nil? && left.empty?
    "the oracle draws #{left.first? || "nothing more"}, the shard #{extra || "nothing more"}"
  end
end
