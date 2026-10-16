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
    o = geometry(oracle.stdout, source)
    s = geometry(shard_svg(source), source)
    d = PlantUML.parse(source)
    refs = PlantUML::UnlinkedFold.columns(d).flat_map { |p| ["the lifeline", "the head", "the footbox"].map { |k| "#{k} of #{p.id.inspect}" } }
    d.messages.each_with_index(1) do |m, n|
      refs << (m.from == m.to ? "the self-loop of message #{n}" : "message #{n}'s arrow")
      # A label's box: where its texts are, which no other ref sees
      # (burl-ff's S2-1 and S2-2 were label positions alone).
      refs << "message #{n}'s label" if m.label.presence || OracleRender.numbered?(d, m)
    end
    refs += ["the left edge of the diagram", "the top edge of the diagram"]
    refs.each do |text|
      ref = GeometrySteps.parse_ref(text)
      # Absent on both sides is agreement (a footbox under `hide footbox`).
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
end
