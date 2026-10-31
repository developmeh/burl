require "../../src/plantuml/render"
require "./oracle_steps"

# The shard's renderer against the oracle (plan 318, decision F). Only
# `plantumlChecks.plantuml-oracle` loads this file, through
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
    # Decorated arrows (lane-puml-arrowgroup, 2026-10-16): an `x` or an `o`
    # drawn among a message's shapes, which F1's grouping split into two.
    "A <-x B",
    "A o<->o B",
    "A <->x B",
    "A <-x] : x",
    # Under `ArrowThickness 2` an `x`'s strokes are the arrow thickness too.
    "skinparam ArrowColor #FF0000\nskinparam ArrowThickness 2\nA ->x B : m",
    # `newpage` diagrams, judged page by page (lane-puml-f1pages, 2026-10-16):
    # burl-3a's q173 and q177, one message per page.
    "A <-> B : m\nnewpage\nB <-> A : n",
    "A o<->o B : m\nnewpage\nB o<->o A : n",
    # Glyph heads (lane-puml-glyphheads, 2026-10-15): read by the head and
    # footbox bands, which `head_node` cannot read.
    "actor X\nparticipant B\nX -> B : hi",
    "boundary X <<S>>\nparticipant B\nX -> B : hi",
    "entity \"A long glyph name\" as X\nparticipant B\nX -> B : hi",
    "collections X\ncollections Y\nX -> Y : hi",
    "box \"bx\"\nactor X\nend box\nparticipant B\nX -> B : hi",
    # Pages F1's other readers refused until lane-puml-glyphreaders: a
    # control's polygon (read as an arrowhead), a database's and a queue's
    # curves (refused by `points`), and padding's banner (a second head).
    "control X\nparticipant B\nX -> B : hi",
    "database X\nparticipant B\nX -> B : hi",
    "queue X\nparticipant B\nX -> B : hi",
    "skinparam padding 5\nactor X\nparticipant B\nX -> B : hi",
    # A created glyph participant, read in its own band.
    "participant A\nA -> B : before\ncreate actor X\nA -> X : make\nX -> A : back",
    # A group frame before a box column (lane-puml-boxclear, 2026-10-15):
    # the push carries the box title's margin, short and long.
    "group g\nA -> B : m\nend\nbox X\nparticipant C\nend box\nC -> A : c",
    "group g\nA -> B : m\nend\nbox \"a long box title text\"\nparticipant C\nend box\nC -> A : c",
    "participant A\nparticipant B\nparticipant C\nC <- C : a reverse loop label\ngroup g\nA -> B : m\nend",
    # Pages F1's reader refused until lane-puml-f1paint (2026-10-16): an
    # arrow in its own colour grouped into nothing, and a hidden message was
    # counted as drawn (corpus c0229, c0243, c0306, c0235, c0367, c0412).
    "A -[#red]> B",
    "A <-[#red]- B",
    "A -[#red]x B : x",
    "A -[hidden]> B\nA -> B : visible",
    "A -> B ++ : call\nreturn #red failed",
    "participant A\nA -> A : m\nreturn #red r",
    # A transparent arrow, drawn alike on both sides: its shaft is `stroke:none`
    # with no width in 1.2026.8 and with one in the shard (burl-ff's c04, a
    # false red until the reader read neither as an arrow stroke).
    "participant A\nparticipant B\nA -[#transparent]> B : t\nA -> B : plain",
    # Slanted arrows (08 A5d, T176), which F1's reader refused until
    # lane-puml-f1slant: a slanted shaft has two ys and a rotated head none
    # repeated, so one arrow's shapes landed on two legs (the corpus's c0245,
    # c0304 and c0344 read "groups the SVG's arrow shapes into 2").
    "participant A\nparticipant B\nA ->(10) B : m\nA -> B : n",
    "participant A\nparticipant B\nA (10)<- B : m\nA -> B : n",
    "participant A\nparticipant B\nA ->>(10) B : m",
    "participant A\nparticipant B\nA (5)<->(5) B : x",
    "participant A\nparticipant B\nA ->(10) B ++ : m\nreturn r",
    "participant A\nparticipant B\nA (5)<->> B : m",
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

  # F1, shape for shape. A diagram of one page is read off the picture
  # oracle's pipe output. A `newpage` diagram is judged page by page:
  # pipe mode draws page 1 only, so the oracle runs in file mode
  # (`svg-pages`, one SVG per page), the shard draws each page
  # (`Svg.render_pages`), and each pair is compared with that page's own
  # messages (`OracleGeometry`'s `page`), a failure naming its page. It
  # used to read page 1 against every page's messages and fail on the
  # count (burl-3a's q166-q180; plan 318 lane-puml-f1pages, 2026-10-16).
  def self.compare(source : String) : Nil
    d = PlantUML.parse(source)
    compare_pages(source, d, PlantUML::Render::Svg.render_pages(d))
  end

  # The shard's pages given, so a spec can drop one. Paged or not is the
  # parse's call (any `newpage`), never the shard's page count: a shard that
  # drew one page of two took the one-page path and was never asked the
  # count, and with the dropped page empty (`A -> B : one` then `newpage`,
  # two pages in 1.2026.8) it passed (burl-ff, 2026-10-16).
  def self.compare_pages(source : String, d : PlantUML::Diagram, shard : Array(String)) : Nil
    unless d.elements.any?(PlantUML::Newpage)
      oracle = OracleSteps.run("svg", source)
      raise OracleSteps::Failure.new("the oracle exits #{oracle.exit}") unless oracle.exit == 0
      raise OracleSteps::Failure.new("the pages: the oracle draws 1, the shard #{shard.size}") unless shard.size == 1
      compare_page(oracle.stdout, shard[0], d, nil)
      return
    end
    oracle = OracleSteps.run("svg-pages", source)
    raise OracleSteps::Failure.new("the oracle exits #{oracle.exit}") unless oracle.exit == 0
    unless oracle.pages.size == shard.size
      raise OracleSteps::Failure.new("the pages: the oracle draws #{oracle.pages.size}, the shard #{shard.size}")
    end
    oracle.pages.zip(shard).each_with_index do |(o, s), i|
      begin
        compare_page(o, s, d, i)
      rescue e : OracleSteps::Failure | GeometrySteps::Failure
        raise OracleSteps::Failure.new("page #{i + 1} of #{shard.size}: #{e.message}")
      end
    end
  end

  # One page: the oracle's SVG for it, the shard's, and its page number
  # (nil for a one-page diagram).
  def self.compare_page(oracle_svg : String, shard : String, d : PlantUML::Diagram, page : Int32?) : Nil
    # The legend (slice 5): its rect and each line, where either side
    # draws one. The steps have no legend ref, so it is read here.
    a, b = legend(oracle_svg), legend(shard)
    unless a.size == b.size && a.zip(b).all? { |p, q| p[0] == q[0] && p[1].zip(q[1]).all? { |u, v| (u - v).abs < CLOSE } }
      raise OracleSteps::Failure.new("the legend: the oracle draws #{a}, the shard #{b}")
    end
    # The heads and footboxes first, primitive by primitive (`bands`): they
    # need no reader of the diagram's other shapes, which a glyph can confuse
    # (a database's curves, a collections' two rects).
    {"the head row", "the footbox row", "the primitives crossing a band edge"}.each_with_index do |what, i|
      if why = band_difference(bands(oracle_svg)[i], bands(shard)[i])
        raise OracleSteps::Failure.new("#{what}: #{why}")
      end
    end
    # And a created column's head, which is on its own lifeline, in no row.
    oc, sc = created_bands(oracle_svg), created_bands(shard)
    unless oc.keys.sort == sc.keys.sort
      raise OracleSteps::Failure.new("the created columns: the oracle creates #{oc.keys.sort}, the shard #{sc.keys.sort}")
    end
    oc.each do |title, prims|
      if why = band_difference(prims, sc[title])
        raise OracleSteps::Failure.new("the created head of #{title.inspect}: #{why}")
      end
    end
    o = OracleGeometry.new(OracleSvg.parse(oracle_svg), d, page: page)
    s = OracleGeometry.new(OracleSvg.parse(shard), d, page: page)
    # A hidden message draws nothing, so it has no arrow, label or shapes to
    # compare; that the shard draws nothing for it either is the reader's
    # count (`OracleGeometry#drawn_elements`), which fails on one more.
    numbers = o.message_numbers.reject { |n| o.hidden?(n) }
    # A head ref only for a `participant`, whose head is one rect. Any other
    # kind's head is a glyph (a collections' or a queue's is two rects, and
    # `head_node` refuses those as ambiguous before anything is compared),
    # so it is read in its band instead, below.
    refs = PlantUML::UnlinkedFold.columns(d).flat_map do |p|
      kinds = p.kind.participant? ? ["the lifeline", "the head", "the footbox"] : ["the lifeline"]
      kinds.map { |k| "#{k} of #{p.id.inspect}" }
    end
    numbers.each do |n|
      m = d.messages[n - 1]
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
    numbers.each { |n| OracleSteps.eq("message #{n}'s label lines", s.label_lines(n), o.label_lines(n)) }
    # And each text where it is drawn: a box cannot see how the lines sit
    # inside it (burl-ff's S2-2, lines aligned within the block). Its width
    # too, as printed (`text_length`: a width table for the one-character
    # text 1.2026.8 prints none for), which is the label's far edge.
    fm = PlantUML::Render::TableMeasure.default
    numbers.each do |n|
      at = ->(g : OracleGeometry) { (g.message(n).numbers + g.message(n).labels).map { |t| {t.text, t.f("x"), t.f("y"), OracleGeometry.text_length(t, fm)} } }
      a, b = at.call(o), at.call(s)
      ok = a.size == b.size && a.zip(b).all? { |p, q| p[0] == q[0] && (p[1] - q[1]).abs < CLOSE && (p[2] - q[2]).abs < CLOSE && (p[3] - q[3]).abs < CLOSE }
      raise OracleSteps::Failure.new("message #{n}'s label texts: the oracle draws #{a}, the shard #{b}") unless ok
    end
    # Every destroy cross, stroke by stroke at CLOSE: a width-2 diagonal 18 by
    # 18. It was never a ref (burl-ff, 2026-10-16: moved 5, every page still
    # passed), and a lifeline can carry several (two `destroy B` draw two, 08
    # T77), so they are one set, not one ref per lifeline.
    if why = band_difference(crosses(oracle_svg, fm), crosses(shard, fm))
      raise OracleSteps::Failure.new("the destroy crosses: #{why}")
    end
    # And every page break's line, as one set at CLOSE: read by no ref, it
    # could move 5 or be drawn anywhere and the page passed (burl-ff,
    # 2026-10-16, from f1return's pass; plan 318 lane-puml-f1sep).
    if why = band_difference(separators(oracle_svg, fm), separators(shard, fm))
      raise OracleSteps::Failure.new("the page-break lines: #{why}")
    end
    # And every activation bar, primitive by primitive at CLOSE: its rect, and
    # a cut piece's edge lines (`activation_bars`). No ref read a bar, so a bar
    # of any wrong height passed (burl-66, 2026-10-16: burl-3a's k01m, 14 tall
    # where 1.2026.8 has 19, and r2, an extra bar, both read EQ; plan 318
    # lane-puml-f1bars).
    if why = band_difference(activation_bars(oracle_svg, fm), activation_bars(shard, fm))
      raise OracleSteps::Failure.new("the activation bars: #{why}")
    end
    # And each message's end decorations, an `x`'s strokes and an `o`'s circle,
    # shape by shape at CLOSE: the arrow reader passes over them
    # (`OracleGeometry#decoration?`) and keeps them on the message.
    numbers.each do |n|
      if why = band_difference(o.message(n).decorations.map { |x| band_prim(x, fm) }, s.message(n).decorations.map { |x| band_prim(x, fm) })
        raise OracleSteps::Failure.new("message #{n}'s decorations: #{why}")
      end
    end
    # And each message's own shapes, its head polygons and shaft lines, shape
    # by shape at CLOSE. The arrow ref is their box, which cannot see a shape
    # inside it: a leftward shaft's start is under its head (x1 26.473 under a
    # tip at 22.473), and moved 0.6 every page passed (lane-puml-f1arrow,
    # 2026-10-16). Paint is not in the key, as in a band.
    numbers.each do |n|
      if why = band_difference(o.message(n).shapes.map { |x| band_prim(x, fm) }, s.message(n).shapes.map { |x| band_prim(x, fm) })
        raise OracleSteps::Failure.new("message #{n}'s shapes: #{why}")
      end
    end
    # And each return, which no ref above names (a return is no message):
    # its shapes and decorations at CLOSE, which pin its box, and its label's
    # lines and texts as a message's are. Before, a return's head, shaft and
    # box all passed moved 5 (burl-ff, 2026-10-16; lane-puml-f1return).
    o.return_numbers.each do |k|
      a, b = o.return_drawn(k), s.return_drawn(k)
      {"shapes" => {a.shapes, b.shapes}, "decorations" => {a.decorations, b.decorations}}.each do |what, (p, q)|
        if why = band_difference(p.map { |x| band_prim(x, fm) }, q.map { |x| band_prim(x, fm) })
          raise OracleSteps::Failure.new("return #{k}'s #{what}: #{why}")
        end
      end
      OracleSteps.eq("return #{k}'s label lines", b.labels.map(&.["y"]).uniq.size, a.labels.map(&.["y"]).uniq.size)
      at = ->(m : OracleGeometry::Drawn) { (m.numbers + m.labels).map { |t| {t.text, t.f("x"), t.f("y"), OracleGeometry.text_length(t, fm)} } }
      p, q = at.call(a), at.call(b)
      ok = p.size == q.size && p.zip(q).all? { |u, v| u[0] == v[0] && (1..3).all? { |i| (u[i].as(Float64) - v[i].as(Float64)).abs < CLOSE } }
      raise OracleSteps::Failure.new("return #{k}'s label texts: the oracle draws #{p}, the shard #{q}") unless ok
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
  #
  # A primitive that crosses the top or the bottom lifeline edge is in
  # neither row and was dropped (burl-ff, 2026-10-15). It is its own set, the
  # third, compared like the rows: a box frame always crosses both, and
  # anything else that does is named when it differs. A primitive wholly
  # between the edges is the body, which the refs read.
  def self.bands(svg : String) : {Array(BandPrim), Array(BandPrim), Array(BandPrim)}
    nodes = [] of OracleSvg::Node
    OracleSvg.parse(svg).each_descendant do |n|
      next unless BAND_TAGS.includes?(n.name)
      next if n["fill-opacity"]?.try(&.to_f?) == 0.0
      nodes << n
    end
    lifelines = nodes.select { |n| n.name == "line" && n.style("stroke-dasharray") }
    return {[] of BandPrim, [] of BandPrim, [] of BandPrim} if lifelines.empty?
    top = lifelines.min_of { |l| {l.f("y1"), l.f("y2")}.min }
    bottom = lifelines.max_of { |l| {l.f("y1"), l.f("y2")}.max }
    fm = PlantUML::Render::TableMeasure.default
    heads, feet, straddles = [] of BandPrim, [] of BandPrim, [] of BandPrim
    nodes.each do |n|
      next if lifelines.includes?(n)
      ys = band_ys(n)
      next if ys.empty?
      prim = band_prim(n, fm)
      if ys.max <= top + CLOSE
        heads << prim
      elsif ys.min >= bottom - CLOSE
        feet << prim
      elsif (ys.min < top - CLOSE && ys.max > top + CLOSE) || (ys.min < bottom - CLOSE && ys.max > bottom + CLOSE)
        straddles << prim
      end
    end
    {heads, feet, straddles}
  end

  # The band of each created column, by its lifeline's title: a column
  # whose lifeline starts below the others' is created mid-diagram, and its
  # head is drawn on its own lifeline from that top down (1.2026.8 and the
  # shard alike: `create actor X` puts X's figure at 129.27..187.27 and its
  # name at 203.74, on a lifeline from 128.774), so it is in neither
  # `bands` row and, as a glyph, has no `head_node` either (burl-ff, plan
  # 318 lane-puml-glyphreaders, 2026-10-15: a created actor's ellipse moved
  # 7 left both rows equal). The band is every top-level primitive whose x
  # span holds that lifeline's x, from 1.5 above its top (a created
  # control's polygon tip is 1 above it, 99.774 on a lifeline from 100.774)
  # down to the first message row below that no such primitive crosses,
  # less the 13 pt texts that are message labels. The creating message's
  # arrow meets the head at mid-height (152.48, inside the figure's
  # 145.27..187.27), so it is passed over and the next row ends the band;
  # with none, the lifeline's bottom does. A message row is a horizontal,
  # undashed top-level line that does not reach that x (an entity's own
  # underline does). This replaces a cut at the top head row's height,
  # which under plain `participant` heads (33 tall) kept only an actor's
  # figure top and missed its body and name moving 3 px (burl-ff, 2026-10-16).
  def self.created_bands(svg : String) : Hash(String, Array(BandPrim))
    root = OracleSvg.parse(svg)
    lifelines = [] of {String, OracleSvg::Node}
    top_level = [] of OracleSvg::Node
    root.each_descendant do |n|
      next unless BAND_TAGS.includes?(n.name)
      next if n["fill-opacity"]?.try(&.to_f?) == 0.0
      g = n.parent
      if n.name == "line" && n.style("stroke-dasharray") && g && (t = g.children.find(&.name.==("title")))
        lifelines << {t.text, n}
      elsif g && !g.children.any?(&.name.==("title"))
        top_level << n
      end
    end
    found = {} of String => Array(BandPrim)
    return found if lifelines.empty?
    tops = lifelines.map { |_, l| {l.f("y1"), l.f("y2")}.min }
    top = tops.min
    fm = PlantUML::Render::TableMeasure.default
    lifelines.each_with_index do |(title, line), i|
      next unless tops[i] > top + 0.5
      x, from, to = line.f("x1"), tops[i], {line.f("y1"), line.f("y2")}.max
      on = top_level.select do |n|
        next false if n.name == "text" && n["font-size"]? == "13"
        ys, xs = band_ys(n), band_xs(n, fm)
        !ys.empty? && !xs.empty? && ys.min >= from - 1.5 && ys.max <= to && xs.min - CLOSE <= x <= xs.max + CLOSE
      end
      rows = top_level.select do |n|
        n.name == "line" && !n.style("stroke-dasharray") && n.f("y1") == n.f("y2") && n.f("y1") > from &&
          !({n.f("x1"), n.f("x2")}.min - CLOSE <= x <= {n.f("x1"), n.f("x2")}.max + CLOSE)
      end.map(&.f("y1")).uniq.sort
      bottom = rows.find { |r| on.none? { |n| ys = band_ys(n); ys.min < r < ys.max } } || to
      found[title] = on.select { |n| band_ys(n).max <= bottom }.map { |n| band_prim(n, fm) }
    end
    found
  end

  # A primitive's x values, as `band_ys` reads its y values; a text's run
  # from x to x + its width.
  private def self.band_xs(n : OracleSvg::Node, fm : PlantUML::Render::TextMeasure) : Array(Float64)
    case n.name
    when "text"    then [n.f("x"), n.f("x") + OracleGeometry.text_length(n, fm)]
    when "rect"    then [n.f("x"), n.f("x") + n.f("width")]
    when "line"    then [n.f("x1"), n.f("x2")]
    when "ellipse" then [n.f("cx") - n.f("rx"), n.f("cx") + n.f("rx")]
    when "circle"  then [n.f("cx") - n.f("r"), n.f("cx") + n.f("r")]
    else
      nums = numbers(n[n.name == "path" ? "d" : "points"]? || "")
      nums.each_slice(2).map(&.[0]).to_a
    end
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

  # A destroy cross's strokes: width-2 lines running 18 across and 18 down.
  def self.crosses(svg : String, fm : PlantUML::Render::TextMeasure) : Array(BandPrim)
    found = [] of BandPrim
    OracleSvg.parse(svg).each_descendant do |n|
      next unless n.name == "line" && n.style("stroke-width") == "2"
      next unless ((n.f("x2") - n.f("x1")).abs - 18).abs < 0.01 && ((n.f("y2") - n.f("y1")).abs - 18).abs < 0.01
      found << band_prim(n, fm)
    end
    found
  end

  # Every activation bar's primitives: both versions draw each bar, or each
  # piece a delay cuts, in its own `<g>` with an empty `<title>` (a whole bar
  # is one stroked rect; a piece is a white-stroked rect with its edge lines,
  # A10). Over the corpus's 914 1.2026.8 SVGs, every empty-titled group (147)
  # opens with a 10-wide rect, a bar's; nothing else uses one.
  def self.activation_bars(svg : String, fm : PlantUML::Render::TextMeasure) : Array(BandPrim)
    found = [] of BandPrim
    OracleSvg.parse(svg).each_descendant do |g|
      next unless g.name == "g" && (t = g.children.first?) && t.name == "title" && t.text.strip.empty?
      g.children.each { |n| found << band_prim(n, fm) unless n.name == "title" }
    end
    found
  end

  # A page break's line: 0.5 wide, dashed 2,2, across the diagram (1.2026.8
  # draws one at the foot of the page before a `newpage` and one at the head
  # of the page after, measured in file mode). A dotted return under
  # `ArrowThickness 0.5` would be drawn the same way (a reply is 2,2 at the
  # arrow thickness; not measured) and would be in this set too, on
  # both sides alike, as well as compared as a return.
  def self.separators(svg : String, fm : PlantUML::Render::TextMeasure) : Array(BandPrim)
    found = [] of BandPrim
    OracleSvg.parse(svg).each_descendant do |n|
      next unless n.name == "line" && n.style("stroke-width") == "0.5" && n.style("stroke-dasharray") == "2,2"
      found << band_prim(n, fm)
    end
    found
  end

  def self.band_prim(n : OracleSvg::Node, fm : PlantUML::Render::TextMeasure) : BandPrim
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
