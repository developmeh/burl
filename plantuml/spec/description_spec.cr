require "./spec_helper"
require "../src/plantuml/cli"
require "./svg_geometry"
require "./oracle_expected"

# Description diagrams, the subset C4_Context writes (plan 1277 slice 3,
# formal-spec 12). Each fixture in `fixtures/description/` is a source,
# the `.dot` text 1.2026.8 wrote on dot's stdin for it (captured through a
# logging shim on `GRAPHVIZ_DOT`), and the jar's SVG, all recorded
# 2026-11-08 with the jar 5e1ecfa8 and the lock's Graphviz 15.1.0.
module DescriptionSpec
  DIR = Path[__DIR__, "fixtures", "description"]

  # The page sources, and the measure probes (12 S5): sixteen `A`s and
  # four `system`s at 14 pt, which only a per-glyph ceil reproduces, and
  # two bold headings, which only a per-glyph round does.
  PAGES = %w(c4-ctx-min c4-ctx-wrap c4-ctx-ext c4-ctx-narrow c4-ctx-label-wide c4-ctx-label-short c4-ctx-label-wrap
    measure-regular-a16 measure-regular-system4 measure-bold-the6 measure-bold-a12 measure-spaces20 measure-regular12
    c4-ctx-three c4-ctx-star c4-ctx-five rect-default-corner c4-ctx-cjk
    c4-ctx-rel-techn-wrap c4-cont-min c4-cont-bank c4-cont-techn-empty c4-cont-csharp c4-cont-pipe c4-cont-backslash c4-cont-amp
    c4-cont-italic-a40 c4-cont-italic-a48 c4-cont-close-bracket c4-cont-desc-open-link c4-cont-rel-techn-bracket
    c4-bound-min c4-bound-two c4-bound-nested c4-bound-short c4-bound-long c4-bound-siblings c4-bound-deep
    c4-grid-n2 c4-grid-p3 c4-grid-p4 c4-grid-q3 c4-grid-t2 c4-grid-t4 c4-grid-u2 c4-grid-u3 c4-grid-u4 c4-grid-u5 c4-grid-u6 c4-grid-x1 c4-grid-x2 c4-grid-x3
    c4-grid-z1 c4-grid-z2
    c4-rel-down c4-rel-up c4-rel-right c4-rel-left c4-rel-back c4-birel c4-rel-neighbor c4-lay-right c4-layout-lr c4-layout-td
    c4-rel-back-neighbor c4-rel-inverted-in-boundary c4-rel-up-twice c4-layout-lr-boundary c4-birel-up c4-lay-mixed c4-lay-distance2
    c4-rel-right-techn c4-rel-mixed c4-rel-up-shared-start c4-grid-z3-lay
    c4-hide-stereo c4-hide-stereo-boundary c4-hide-stereo-ext c4-title c4-title-stereo c4-title-legend-boundary c4-title-wide c4-title-two-lines c4-legend-layout c4-legend-show c4-legend-show-boundary
    c4-hide-stereo-boundary-top c4-legend-right-narrow c4-legend-top c4-legend-top-title
    c4-db c4-queue c4-db-system c4-queue-system c4-db-queue-ext c4-db-first c4-db-right c4-queue-left c4-db-queue-boundary c4-db-queue-legend c4-db-skin
    c4-comp-min c4-comp-db c4-comp-queue c4-comp-db-queue-ext c4-comp-boundary c4-comp-rel-dirs c4-comp-legend c4-comp-descr c4-comp-base-database c4-comp-bank
    c4-tag-bg c4-tag-all c4-tag-two-ab c4-tag-two-ba c4-tag-two-mix c4-tag-none c4-tag-hide c4-tag-8 c4-tag-round
    c4-tag-db c4-tag-queue c4-tag-db8 c4-tag-person c4-tag-sys c4-tag-bstyle c4-tag-bthick c4-tag-amp c4-tag-amp2 c4-tag-8-legend
    c4-reltag-color c4-reltag-dash c4-reltag-dot c4-reltag-bold c4-reltag-thick c4-reltag-two c4-reltag-back c4-reltag-birel
    c4-reltag-neigh c4-reltag-amp c4-reltag-none c4-reltag-hide
    c4-tag-rc5sys c4-tag-rc7 c4-tag-dc40 c4-tag-dc7 c4-tag-sfont c4-tag-space-lead c4-tag-space-trail c4-tag-boundaryish c4-tag-fontcolor-before c4-tag-component
    c4-tag-corpus-layoutoptions-06 c4-tag-corpus-readme-18 c4-isdark-corpus-readme-07
    c4-dyn-min c4-dyn-landscape c4-dyn-bus c4-dyn-busold
    c4-nolink-ctx-2 c4-nolink-ctx-3 c4-nolink-2 c4-nolink-3 c4-nolink-4 c4-nolink-5 c4-nolink-boundary c4-nolink-legend c4-nolink-shapes c4-nolink-boundary-loose c4-nolink-sprites c4-nolink-sprites-legend
    c4-reo-walk c4-reo-reverse c4-reo-inverted c4-reo-inverted-first c4-reo-back c4-reo-birel c4-reo-neighbor c4-reo-two-pairs
    c4-reo-shared-end c4-reo-boundary c4-reo-three-scatter c4-reo-legend c4-reo-adjacent c4-reo-scatter
    c4-hid-adj-after c4-hid-adj-before c4-hid-two-hidden c4-hid-two-hidden-only c4-hid-birel c4-hid-boundary c4-hid-distance
    c4-hid-reversed c4-hid-up c4-hid-scatter3 c4-hid-neighbor c4-hid-legend c4-hid-scatter-after c4-hid-scatter-before
    c4-ctx-bigbank-landscape c4-ctx-bigbank-landscape-percy
    c4-person-outline c4-person-outline-ext c4-person-outline-sample c4-person-outline-wrap c4-person-outline-below c4-person-outline-legend
    c4-person-outline-hide c4-person-outline-lr c4-person-outline-first c4-person-outline-tiny c4-person-outline-tag
    c4-dep-min c4-dep-leaf c4-dep-nested c4-dep-untyped c4-dep-measure12 c4-dep-tagged c4-dep-tab c4-bound-tab-words
    c4-dep-left c4-dep-right c4-dep-lr c4-dep-leaf-left c4-dep-leaf-right c4-dep-mixed-breaks
    c4-dep-props c4-dep-props-right c4-dep-props-3col c4-dep-props-center c4-dep-corpus-bigbankplc c4-dep-corpus-bigbankplc-details
    c4-dep-thick c4-desc-pipe c4-desc-pipe-eq
    c4-desc-dots3 c4-desc-dots-x c4-desc-dots-more c4-desc-dots-second c4-desc-dots4-x c4-desc-dots5-x c4-desc-dots-x-dot
    c4-esc-rel-n c4-esc-techn-n
    c4-desc-dots c4-desc-dots-wrapped c4-sep-trim c4-sep-bold c4-sep-long c4-sep-mid c4-sep-two c4-sep-rel-label c4-sep-boundary-title
    c4-sep-name c4-sep-not-end c4-sep-five-dots c4-sep-person c4-sep-both c4-sep-wide-after c4-sep-wide-before c4-sep-wrap
    c4-sep-two-lines c4-sep-blank c4-sep-container c4-sep-title-wrapwidth
    c4-esc-desc-n c4-esc-desc-l c4-esc-desc-r c4-esc-label-n c4-esc-node-l c4-esc-boundary-n c4-esc-desc-four
    c4-esc-desc-y c4-esc-desc-pair c4-esc-desc-mixed c4-esc-name-l c4-esc-boundary-l c4-esc-desc-three c4-esc-desc-twice
    c4-esc-desc-space c4-esc-rel-pair c4-esc-techn-pair c4-esc-rel-y c4-esc-rel-four-n
    c4-person-portrait c4-person-portrait-ext c4-person-portrait-sample c4-person-portrait-wrap c4-person-portrait-below c4-person-portrait-legend
    c4-person-portrait-hide c4-person-portrait-lr c4-person-portrait-first c4-person-portrait-tiny c4-person-portrait-narrow
    c4-person-portrait-stereo-right c4-person-portrait-stereo-left c4-person-portrait-label-right)

  def self.source(name : String) : String
    File.read(DIR / "#{name}.puml")
  end

  def self.graph(source : String) : PlantUML::Description::Graph
    PlantUML::Description.parse(source)
  end

  def self.dot_text(source : String) : String
    g = graph(source)
    pl = PlantUML::Description::Draw.plan(g)
    PlantUML::Description::Dot.text(pl.nodes, pl.edges, pl.clusters, g.left_to_right?)
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.serialise(PlantUML::Description::Draw.page(graph(source)))
  end

  # The refusal a source draws, as the CLI names it: its construct.
  def self.refusal(source : String) : String?
    page = IO::Memory.new
    err = IO::Memory.new
    rc = PlantUML::CLI.pipe(source, "svg", page, err)
    rc == 200 ? err.to_s.lines[2]? : nil
  end

  # Each drawn element's paint in document order, as svgcmp keys it
  # (`tools/svg-judge/README.md`): fill and stroke from the style first,
  # lower-cased, `#abc` read as `#aabbcc`, the stroke width, and a text's
  # weight and style. `paint_difference` compares the attributes as written,
  # and 1.2026.8 writes `#FFF` where the shard writes `#FFFFFF`.
  def self.paints(svg : String) : Array(String)
    hex = ->(v : String?) { v ? short_hex(v.downcase.delete(' ')) : "-" }
    SvgGeometry.elements(svg).map do |n|
      style = n["style"]? || ""
      fill = style[/fill:([^;]+)/, 1]? || n["fill"]?
      stroke = style[/stroke:([^;]+)/, 1]? || n["stroke"]?
      width = style[/stroke-width:([^;]+)/, 1]?
      # The dash too: without it, a tag's dashed link and dashed border
      # drew solid and every fixture stayed green (m5, m8; 2026-11-08).
      dash = style[/stroke-dasharray:([^;]+)/, 1]? || n["stroke-dasharray"]?
      "#{n.name} f=#{hex.call(fill)} s=#{hex.call(stroke)} sw=#{width} da=#{dash} w=#{n["font-weight"]?} i=#{n["font-style"]?}"
    end
  end

  def self.short_hex(v : String) : String
    v.matches?(/\A#[0-9a-f]{3}\z/) ? "#" + v[1..].chars.map { |c| "#{c}#{c}" }.join : v
  end

  C4 = "@startuml\n!include <C4/C4_Context>\n"

  def self.c4(body : String) : String
    "#{C4}#{body}\n@enduml\n"
  end
end

# As 1.2026.10 cuts a label (12 S30, T32): `\n`, `\l` and `\r` break, `\\`
# is one `\`, and any other `\` stays with what follows it.
describe "a label's lines (12 S30)" do
  {
    "x\\nmore"       => ["x", "more"],
    "x\\\\nmore"     => ["x\\nmore"],
    "x\\\\\\nmore"   => ["x\\", "more"],
    "x\\\\\\\\nmore" => ["x\\\\nmore"],
    "x\\ymore"       => ["x\\ymore"],
    "x\\\\tmore"     => ["x\\tmore"],
    "x\\"            => ["x\\"],
    "a\\lb\\rc\\n"   => ["a", "b", "c", ""],
  }.each do |label, lines|
    it "cuts #{label.inspect} into #{lines.inspect}" do
      PlantUML::Description::EntityImage.split_lines(label).should eq(lines)
    end
  end

  it "names only the breaks it cut at" do
    PlantUML::Description::EntityImage.breaks("a\\\\lb\\rc\\nd").should eq(['r', 'n'])
  end
end

describe "a description diagram's .dot text (12 T2)" do
  DescriptionSpec::PAGES.each do |name|
    it "is what the picture oracle wrote for #{name}, byte for byte" do
      OracleExpected.check("description/#{name}.dot") do
        DescriptionSpec.dot_text(DescriptionSpec.source(name)).should eq(OracleExpected.read(DescriptionSpec::DIR / "#{name}.dot"))
      end
    end
  end
end

describe "a description diagram's page (12 T3-T8)" do
  DescriptionSpec::PAGES.each do |name|
    it "draws #{name} as the oracle does" do
      OracleExpected.check("description/#{name}.svg") do
        jar = OracleExpected.read(DescriptionSpec::DIR / "#{name}.svg")
        ours = DescriptionSpec.svg(DescriptionSpec.source(name))
        SvgGeometry.difference(jar, ours).should be_nil
        DescriptionSpec.paints(ours).should eq(DescriptionSpec.paints(jar))
      end
    end
  end

  # 1.2026.8 writes `<image width="52" height="52" x="58.165" y="33.344">`.
  it "draws the sprite where the jar draws it" do
    img = OracleSvg.parse(DescriptionSpec.svg(DescriptionSpec.source("c4-ctx-min")))
    found = [] of {Float64, Float64, String, String}
    img.each_descendant { |n| found << {n["x"].to_f, n["y"].to_f, n["width"], n["height"]} if n.name == "image" }
    found.size.should eq(1)
    found[0][0].should be_close(58.165, 0.001)
    found[0][1].should be_close(33.344, 0.001)
    {found[0][2], found[0][3]}.should eq({"52", "52"})
  end

  it "says it is a description diagram" do
    DescriptionSpec.svg(DescriptionSpec.source("c4-ctx-min")).should contain(%(data-diagram-type="DESCRIPTION"))
  end

  # svgcmp is blind to order (lane-c4cont's G2), so the legend's place in
  # the page is asserted here: a `legend top` is written before the first
  # entity, as 1.2026.8 writes it, and a bottom one after the last link
  # (burl-support's c4legend break, 2026-11-08).
  {"c4-legend-top" => true, "c4-legend-top-title" => true, "c4-legend-layout" => false}.each do |name, first|
    it "writes #{name}'s legend #{first ? "before" : "after"} the drawing" do
      svg = DescriptionSpec.svg(DescriptionSpec.source(name))
      legend = svg.index(%(class="legend")).not_nil!
      entity = svg.index(%(fill="#08427B")).not_nil!
      (legend < entity).should eq(first)
      jar = File.read(DescriptionSpec::DIR / "#{name}.svg")
      (jar.index(%(class="legend")).not_nil! < jar.index(%(fill="#08427B")).not_nil!).should eq(first)
    end
  end

  # A person's head is written before its body, and its stereotype before
  # its name, as 1.2026.8 writes them (`USymbolPerson`; 12 S18), which
  # svgcmp, blind to order, cannot see.
  %w(c4-person-outline c4-person-outline-ext).each do |name|
    it "writes #{name}'s head, then its body, then its text" do
      # The person's elements, from its head (the page's only ellipse):
      # the shard writes no group per entity.
      kinds = ->(svg : String) do
        svg[svg.index("<ellipse").not_nil!..].scan(/<(ellipse|rect|text|path)\b/).map(&.[1]).first(4)
      end
      jar = kinds.call(File.read(DescriptionSpec::DIR / "#{name}.svg"))
      jar.first(2).should eq(%w(ellipse rect))
      kinds.call(DescriptionSpec.svg(DescriptionSpec.source(name))).should eq(jar)
    end
  end

  # An actor's head is written before its shoulders, and its label before
  # its stereotype, as 1.2026.8 writes them (`USymbolSimpleAbstract`; 12
  # S19).
  %w(c4-person-portrait c4-person-portrait-ext).each do |name|
    it "writes #{name}'s head, shoulders, label, then stereotype" do
      kinds = ->(svg : String) do
        svg[svg.index("<ellipse").not_nil!..].scan(/<(ellipse|rect|path)\b|<text[^>]*>([^<]*)/).map { |m| m[1]? || (m[2].starts_with?("«") || m[2].starts_with?("&#171;") ? "stereo" : "text") }
      end
      jar = kinds.call(File.read(DescriptionSpec::DIR / "#{name}.svg"))
      jar.first(2).should eq(%w(ellipse path))
      ours = kinds.call(DescriptionSpec.svg(DescriptionSpec.source(name)))
      ours.first(jar.index("stereo").not_nil! + 1).should eq(jar.first(jar.index("stereo").not_nil! + 1))
    end
  end

  # `paints` and svgcmp key no dash (lane-c4cont's G2: a frame drawn solid
  # passed both), so each boundary page's dashes are compared here: every
  # `stroke-dasharray` in document order, as the jar writes it.
  %w(c4-bound-min c4-bound-nested c4-bound-deep).each do |name|
    it "dashes #{name}'s frames as the oracle does" do
      dashes = ->(svg : String) { svg.scan(/stroke-dasharray:([^;"]+)/).map { |m| m[1].split(',').map(&.to_f) } }
      jar = dashes.call(File.read(DescriptionSpec::DIR / "#{name}.svg"))
      jar.empty?.should be_false
      dashes.call(DescriptionSpec.svg(DescriptionSpec.source(name))).should eq(jar)
    end
  end
end

describe "the hand-over from the sequence parser (12 G1)" do
  it "takes a source whose first refusal is the catch-all on a rectangle" do
    PlantUML::Description.handoff?(PlantUML.parse(DescriptionSpec.source("c4-ctx-min"))).should be_true
  end

  it "leaves a catch-all on another line to the sequence parser, as @pause, which 1.2026.8 draws as a sequence diagram" do
    d = PlantUML.parse("@startuml\nAlice -> Bob : hi\n@pause\nrectangle \"x\" <<system>> as y\n@enduml\n")
    d.unsupported.first.construct.should eq("@pause")
    PlantUML::Description.handoff?(d).should be_false
  end

  it "takes a source whose first refusal is a database line in C4's form, which 1.2026.8 draws as a description" do
    PlantUML::Description.handoff?(PlantUML.parse(DescriptionSpec.source("c4-db-first"))).should be_true
  end

  it "leaves a sequence diagram's database and queue participants to the sequence parser" do
    PlantUML::Description.handoff?(PlantUML.parse("@startuml\ndatabase DB\nqueue Q\nDB -> Q : x\n@enduml\n")).should be_false
    PlantUML::Description.handoff?(PlantUML.parse("@startuml\ndatabase \"The DB\" as db\ndb -> db : x\n@enduml\n")).should be_false
  end

  it "takes a source whose first refusal is a person line in C4's form (SHOW_PERSON_OUTLINE), which 1.2026.8 draws as a description" do
    d = PlantUML.parse(DescriptionSpec.source("c4-person-outline-first"))
    d.unsupported.first.construct.should eq("person")
    PlantUML::Description.handoff?(d).should be_true
  end

  # 1.2026.8 draws each of these as a description diagram too (h1-h3,
  # 2026-11-08), but burl hands over C4's form only, so each keeps the
  # sequence refusal it had.
  it "leaves a person line not in C4's form with the sequence parser" do
    ["person Bob\nAlice -> Bob : hi", "person \"P\" as p\nAlice -> p : hi", "Alice -> Bob : hi\nperson \"P\" <<person>>"].each do |body|
      d = PlantUML.parse("@startuml\n#{body}\n@enduml\n")
      PlantUML::Description.handoff?(d).should be_false
    end
  end

  it "refuses a person keyword C4 does not write for its kind" do
    src = DescriptionSpec.c4("person \"P\" <<system>> as p\nSystem(s, \"S\")\nRel(p, s, \"x\")")
    DescriptionSpec.refusal(src).should eq("burl does not draw this yet: person <<system>> in a description diagram")
  end

  it "refuses a person's stereotype size other than the rectangle's, which it measures the line at" do
    src = DescriptionSpec.c4("SHOW_PERSON_OUTLINE()\nskinparam person {\nStereotypeFontSize 14\n}\nPerson(a, \"A\")\nSystem(s, \"S\")\nRel(a, s, \"x\")")
    DescriptionSpec.refusal(src).should eq("not laid out yet: skinparam personStereotypeFontSize 14, not the rectangle's (line 5)")
  end

  # burl-support-3's k27 and m03 on e0631b31: 1.2026.8 draws a qualified
  # size (r 14.474 at 14), which P1 drew at 12. m13 (the same size) and
  # m02 (a rectangle's key, which a person ignores) stay drawn.
  {"person<<person>>StereotypeFontSize 14" => "Person(a, \"A\")", "person<<external_person>>StereotypeFontSize 14" => "Person_Ext(a, \"A\")"}.each do |key, el|
    it "refuses a qualified skinparam #{key} on a person" do
      src = DescriptionSpec.c4("SHOW_PERSON_OUTLINE()\nskinparam #{key}\n#{el}\nSystem(s, \"S\")\nRel(a, s, \"x\")")
      DescriptionSpec.refusal(src).should eq("not laid out yet: skinparam #{key.sub(' ', ' ')} on a drawn person (line 4)")
    end
  end

  {"person<<person>>StereotypeFontSize 12", "rectangle<<person>>StereotypeFontSize 14"}.each do |key|
    it "draws a person under skinparam #{key}, which changes nothing" do
      DescriptionSpec.refusal(DescriptionSpec.c4("SHOW_PERSON_OUTLINE()\nskinparam #{key}\nPerson(a, \"A\")\nSystem(s, \"S\")\nRel(a, s, \"x\")")).should be_nil
    end
  end

  it "refuses a dashed or thicker border on a person, which is unmeasured" do
    src = DescriptionSpec.c4("SHOW_PERSON_OUTLINE()\nAddElementTag(\"d\", $borderStyle=DashedLine())\nPerson(a, \"A\", $tags=\"d\")\nSystem(s, \"S\")\nRel(a, s, \"x\")")
    DescriptionSpec.refusal(src).should eq("not laid out yet: a border style or a border thickness on a drawn person (line 5)")
  end

  it "takes a source whose first refusal is an actor line in C4's form (SHOW_PERSON_PORTRAIT), which 1.2026.8 draws as a description" do
    d = PlantUML.parse(DescriptionSpec.source("c4-person-portrait-first"))
    d.unsupported.first.construct.should eq("actor")
    PlantUML::Description.handoff?(d).should be_true
  end

  # `actor` is a sequence participant: 1.2026.8 draws the first two as
  # SEQUENCE diagrams (a3, a4, 2026-11-08), and burl draws them too. The
  # third has a stereotype ahead of `as`, which is no sequence declaration
  # (1.2026.8 draws it as a description, a1), but its kind is not C4's.
  it "leaves an actor line not in C4's form with the sequence parser" do
    ["actor Bob <<person>>\nBob -> Bob : x", "actor \"B\" as b <<person>>\nb -> b : x"].each do |body|
      d = PlantUML.parse("@startuml\n#{body}\n@enduml\n")
      d.unsupported.should be_empty
      PlantUML::Description.handoff?(d).should be_false
    end
    PlantUML::Description.handoff?(PlantUML.parse("@startuml\nactor \"B\" <<s>> as b\nb -> b : x\n@enduml\n")).should be_false
  end

  # Read after a rectangle, so the hand-over is not what refuses it.
  it "refuses an actor keyword C4 does not write for its kind" do
    src = DescriptionSpec.c4("SHOW_PERSON_PORTRAIT()\nSystem(s, \"S\")\nactor \"== A\" <<system>> as a\nRel(a, s, \"x\")")
    DescriptionSpec.refusal(src).should eq("burl does not draw this yet: actor <<system>> in a description diagram")
  end

  it "refuses an actor in any style but awesome" do
    src = DescriptionSpec.c4("SHOW_PERSON_PORTRAIT()\nskinparam actorStyle hollow\nPerson(a, \"A\")\nSystem(s, \"S\")\nRel(a, s, \"x\")")
    DescriptionSpec.refusal(src).should eq("not laid out yet: an actor in the hollow style (line 5)")
  end

  # C4's own Person with a sprite writes a rectangle, not an actor
  # (c4-person-portrait-sample), so this is written by hand.
  it "refuses a C4 sprite in an actor's label, which is drawn on no fill" do
    src = DescriptionSpec.c4("SHOW_PERSON_PORTRAIT()\nactor \"<$person>\\n== A\" <<person>> as a\nSystem(s, \"S\")\nRel(a, s, \"x\")")
    DescriptionSpec.refusal(src).should eq("not laid out yet: a C4 sprite in an actor's label (line 4)")
  end

  it "leaves a sequence diagram alone" do
    PlantUML::Description.handoff?(PlantUML.parse("Alice -> Bob : hi")).should be_false
  end

  it "takes a source whose first catch-all is a layout direction ahead of a rectangle (LAYOUT_LEFT_RIGHT)" do
    src = DescriptionSpec.c4("LAYOUT_LEFT_RIGHT()\nSystem(a, \"A\")\nSystem(b, \"B\")\nRel(a, b, \"x\")")
    DescriptionSpec.refusal(src).should be_nil
    DescriptionSpec.dot_text(src).should contain("rankdir=LR;\n")
  end

  it "leaves a layout direction with no rectangle to the sequence parser" do
    DescriptionSpec.refusal("@startuml\nleft to right direction\nA -> B : x\n@enduml\n").should eq("not sequence-diagram syntax: left (not a line of the sequence grammar)")
  end

  it "keeps the sequence refusal for a source it does not take" do
    DescriptionSpec.refusal("@startuml\narchimate x\n@enduml\n").should eq("not sequence-diagram syntax: archimate (not a line of the sequence grammar)")
  end

  # A `component` line is taken since plan 2290 P1a (12 G6), and one
  # component alone is then refused as the layout it needs.
  it "takes a lone component, and refuses it as a diagram of one element" do
    DescriptionSpec.refusal("@startuml\ncomponent x\n@enduml\n").should eq("not laid out yet: a description diagram of one element, which 1.2026.8 lays out without dot")
  end
end

# The rows of CONFORMANCE.md's description section (12 S30, S31). Each
# fixture is also a page above; these say which rule it carries.
describe "a description label's escapes and separators, as 1.2026.10 draws them (12 S30, S31)" do
  texts = ->(name : String) { SvgGeometry.elements(DescriptionSpec.svg(DescriptionSpec.source(name))).select { |n| n.name == "text" }.map(&.text) }
  rules = ->(name : String) { SvgGeometry.elements(DescriptionSpec.svg(DescriptionSpec.source(name))).count { |n| n.name == "line" && (n["style"]? || "").includes?("stroke-dasharray:1,2") } }

  it "draws a doubled backslash before n, l or r as text on one line (c4-esc-desc-n, c4-esc-desc-l, c4-esc-desc-r)" do
    {"c4-esc-desc-n" => "x\\nmore", "c4-esc-desc-l" => "x\\lmore", "c4-esc-desc-r" => "x\\rmore"}.each do |name, line|
      {name, texts.call(name).includes?(line)}.should eq({name, true})
    end
  end

  it "joins a name's lines into one bold line when the break is escaped (c4-esc-label-n, c4-esc-node-l)" do
    texts.call("c4-esc-label-n").should contain("x\\n==")
    texts.call("c4-esc-node-l").should contain("x\\l==")
  end

  it "draws each doubled backslash as one (c4-esc-desc-pair, c4-esc-desc-four, c4-esc-rel-pair)" do
    texts.call("c4-esc-desc-pair").should contain("x\\\\")
    texts.call("c4-esc-desc-four").should contain("x\\\\\\\\nmore")
    texts.call("c4-esc-rel-pair").should contain("x\\\\")
  end

  it "refuses a tab or a backslash before a tilde that the cut leaves (c4-esc-desc-tab, c4-esc-desc-tilde)" do
    %w(c4-esc-desc-tab c4-esc-desc-tilde).each do |name|
      {name, DescriptionSpec.refusal(DescriptionSpec.source(name))}.should eq({name, "not laid out yet: creole or an escape in a description element (line 3)"})
    end
  end

  it "draws a dots-titled separator as a dotted rule broken around its title (c4-desc-dots, c4-desc-dots-wrapped)" do
    rules.call("c4-desc-dots").should eq(2)
    texts.call("c4-desc-dots").should contain("." * 27)
    texts.call("c4-desc-dots-wrapped").should contain(".x.")
  end

  it "stacks the lines below a separator as a section of its own (c4-sep-mid, c4-sep-wide-after, c4-sep-two)" do
    %w(c4-sep-mid c4-sep-wide-after c4-sep-two).each do |name|
      jar = OracleExpected.read(DescriptionSpec::DIR / "#{name}.svg")
      {name, SvgGeometry.difference(jar, DescriptionSpec.svg(DescriptionSpec.source(name)))}.should eq({name, nil})
    end
    rules.call("c4-sep-two").should eq(4)
  end

  it "draws a separator in a person in the person's border colour (c4-sep-person)" do
    lines = SvgGeometry.elements(DescriptionSpec.svg(DescriptionSpec.source("c4-sep-person"))).select { |n| n.name == "line" }
    lines.map { |n| (n["style"]? || "")[/stroke:([^;]+)/, 1]?.try(&.upcase) }.uniq.should eq(["#073B6F"])
  end

  it "refuses an untitled separator, and one in a database or a queue (c4-sep-untitled, c4-sep-db, c4-sep-queue)" do
    DescriptionSpec.refusal(DescriptionSpec.source("c4-sep-untitled")).should eq("not laid out yet: an untitled .. separator in a description element (line 3)")
    DescriptionSpec.refusal(DescriptionSpec.source("c4-sep-db")).should eq("not laid out yet: a .. separator in a database (line 3)")
    DescriptionSpec.refusal(DescriptionSpec.source("c4-sep-queue")).should eq("not laid out yet: a .. separator in a queue (line 3)")
  end
end

describe "what a description diagram refuses by name (12 S11)" do
  {
    "rectangle \"a\" <<component>> as a\nrectangle \"b\" <<system>> as b\na -->> b : x" => "not laid out yet: a description diagram with no skinparam rectanglebackgroundcolor<<component>>",
    "System(a, \"A\")\nSystem(b, \"B\")\nRel(a, c, \"x\")"                              => "burl does not draw this yet: a link to an undeclared c in a description diagram",
    "System(a, \"A\")\nSystem(b, \"B\")\nRel(a, a, \"x\")"                              => "burl does not draw this yet: a link from a to itself in a description diagram",
    "System(a, \"A\")\nSystem(b, \"B\")\nRel(a, b, \"x\")\ncomponent c"                 => "not laid out yet: a plain component beside C4 elements, unmeasured,",
    "System(a, \"A\")\nSystem(b, \"B\")\nRel_R(a, b, \"#{"W" * 40}\")"                  => "not laid out yet: a link's label large enough to widen dot's separation (line 5)",
    "System(a, \"A\")\nSystem(b, \"B\")\na -[hidden]- b : x\nRel(a, b, \"x\")"          => "burl does not draw this yet: a link written -[hidden]- in a description diagram",
  }.each do |body, why|
    it "refuses #{body.lines.last.inspect}" do
      DescriptionSpec.refusal(DescriptionSpec.c4(body)).should eq(why)
    end
  end

  # A layout pragma: both jars lay the page out with the engine it names
  # (desc-regression 95ed4b58e290, 524x763 under smetana, against
  # 538x800 laid out by dot), so it is refused as a state page refuses it
  # (plan 1354 P1). The CLI's line is counted from 0, so 1 is the
  # pragma's own line.
  {"smetana", "elk", "SMETANA"}.each do |engine|
    it "refuses !pragma layout #{engine} by name, on its line" do
      src = "@startuml\n!pragma layout #{engine}\n!include <C4/C4_Context>\nSystem(a, \"A\")\nSystem(b, \"B\")\nRel(a, b, \"x\")\n@enduml\n"
      page = IO::Memory.new
      err = IO::Memory.new
      PlantUML::CLI.pipe(src, "svg", page, err).should eq(200)
      err.to_s.lines[1..2].should eq(["1", "burl does not draw this yet: !pragma layout #{engine}, a layout engine other than dot, in a description diagram"])
    end
  end

  # Any other pragma the jar's layout reads, by name: `ratio 2` and
  # `kermor true` move a dot page on 1.2026.10 (burl-support's break pass
  # of P1, measured on a C4 page and a state page).
  {"ratio 2", "kermor true", "Ratio 2"}.each do |pragma|
    it "refuses !pragma #{pragma} by name" do
      src = "@startuml\n!pragma #{pragma}\n!include <C4/C4_Context>\nSystem(a, \"A\")\nSystem(b, \"B\")\nRel(a, b, \"x\")\n@enduml\n"
      DescriptionSpec.refusal(src).should eq("burl does not draw this yet: !pragma #{pragma}, which the reference implementation's layout reads, in a description diagram")
    end
  end

  # The techn line is `//<size:12>[...]</size>//`, so a techn of
  # `[x] in [y]` reads `[[x] in [y]]`, a link; and a decimal entity is
  # creole by the box title's rule (12 S12), where a named one (`&amp;`)
  # is drawn as written. 1.2026.8 drew both (2026-11-08, lane-c4cont's e7
  # and f3), so these refusals are burl's gap.
  {
    "Container(a, \"A\", \"[x] in [y]\")\nContainer(b, \"B\")\nRel(a, b, \"x\")" => "not laid out yet: creole or an escape in a description element (line 3)",
    "Container(a, \"A\")\nContainer(b, \"B\")\nRel(a, b, \"x &#65; y\")"         => "not laid out yet: creole or an escape in a link's label (line 5)",
  }.each do |body, why|
    it "refuses #{body.lines.last.inspect}, a Container's creole it does not read" do
      DescriptionSpec.refusal("@startuml\n!include <C4/C4_Container>\n#{body}\n@enduml\n").should eq(why)
    end
  end

  # User text that escapes C4's own separators, and the two-mark rules
  # (12 S12; burl-support's break of 88db8c4e: t03, x49T, x40L, x41D,
  # x62D, each DIFF there and drawn differently by 1.2026.8).
  {
    "Person(u, \"User\")\nContainer(c, \"Api\", \"[beta] Java\", \"Desc\")\nRel(u, c, \"Uses\")"  => "not laid out yet: an unclosed [[ ahead of a line break in a description element (line 4)",
    "Person(u, \"User\")\nContainer(c, \"Name\", \"[x](y)\", \"Desc\")\nRel(u, c, \"Uses\")"      => "not laid out yet: an unclosed [[ ahead of a line break in a description element (line 4)",
    "Person(u, \"User\")\nContainer(c, \"Name\", \"Web\", \"Desc\")\nRel(u, c, \"~\", \"HTTPS\")" => "not laid out yet: a ~ escaping a line break or C4's ** in a link's label (line 5)",
    "Person(u, \"User\")\nContainer(c, \"Name\", \"Web\", \"__\")\nRel(u, c, \"Uses\")"           => "not laid out yet: creole strike-through, a heading or a separator in a description element (line 4)",
    "Person(u, \"User\")\nContainer(c, \"Name\", \"Web\", \"--\")\nRel(u, c, \"Uses\")"           => "not laid out yet: creole strike-through, a heading or a separator in a description element (line 4)",
  }.each do |body, why|
    it "refuses #{body.lines[1].inspect}, whose text escapes C4's separators or is a rule" do
      DescriptionSpec.refusal("@startuml\n!include <C4/C4_Container>\n#{body}\n@enduml\n").should eq(why)
    end
  end

  # A boundary this subset does not draw (12 G5, S11): 1.2026.8 draws an
  # empty one as a leaf and a link to one through an added point, both
  # unmeasured here.
  {
    "System_Boundary(s, \"S\") {\n}\nSystem(a, \"A\")\nSystem(b, \"B\")\nRel(a, b, \"x\")"                            => "burl does not draw this yet: an empty boundary s in a description diagram",
    "System_Boundary(s, \"S\") {\nSystem(a, \"A\")\n}\nSystem(b, \"B\")\nRel(b, s, \"x\")"                            => "burl does not draw this yet: a link to the boundary s in a description diagram",
    "System(a, \"A\")\nSystem(b, \"B\")\n}\nRel(a, b, \"x\")"                                                         => "burl does not draw this yet: a } with no boundary open in a description diagram",
    "rectangle \"== S\" <<system_boundary>><<boundary>> as s {\nSystem(a, \"A\")\nSystem(b, \"B\")\nRel(a, b, \"x\")" => "burl does not draw this yet: a boundary s that is never closed in a description diagram",
    "rectangle \"== F\" <<foo>><<boundary>> as f {\nSystem(a, \"A\")\n}\nSystem(b, \"B\")\nRel(a, b, \"x\")"          => "burl does not draw this yet: rectangle <<foo>><<boundary>> with a body in a description diagram",
  }.each do |body, why|
    it "refuses #{why.sub("burl does not draw this yet: ", "").inspect}" do
      DescriptionSpec.refusal(DescriptionSpec.c4(body)).should eq(why)
    end
  end

  it "refuses an empty boundary title by its own name (b10)" do
    src = "@startuml\n!include <C4/C4_Container>\nPerson(u, \"User\")\nSystem_Boundary(b, \"\") {\nContainer(c, \"Api\", \"Java\")\n}\nRel(u, c, \"Uses\")\n@enduml\n"
    DescriptionSpec.refusal(src).should eq("not laid out yet: an empty boundary title (line 4)")
  end

  it "refuses a diagram of one element, which 1.2026.8 lays out without dot" do
    DescriptionSpec.refusal(DescriptionSpec.c4("System(a, \"A\")")).should eq("not laid out yet: a description diagram of one element, which 1.2026.8 lays out without dot")
  end

  # A separator the jar draws otherwise, or that is unmeasured (12 S31):
  # `....` puts its rule at the top of a section 8 high, and a database
  # draws the title on a box of its own (c4-sep-untitled, c4-sep-db).
  {"c4-sep-untitled"      => "an untitled .. separator in a description element",
   "c4-sep-untitled-line" => "an untitled .. separator in a description element",
   "c4-sep-db"            => "a .. separator in a database",
   "c4-sep-queue"         => "a .. separator in a queue"}.each do |name, construct|
    it "refuses #{name} by name" do
      DescriptionSpec.refusal(DescriptionSpec.source(name)).should eq("not laid out yet: #{construct} (line 3)")
    end
  end

  it "refuses a separator in an element with a diagonal corner" do
    src = DescriptionSpec.c4("AddElementTag(\"t\", $shape=EightSidedShape())\nSystem(a, \"A\", \"..x..\", $tags=\"t\")\nSystem(b, \"B\")\nRel(a, b, \"r\")")
    DescriptionSpec.refusal(src).should eq("not laid out yet: a .. separator in an element with a diagonal corner (line 4)")
  end

  # Creole reads a `\t` left by the cut as a tab, after any number of `\`,
  # and a `\~` loses a `\` by a rule not read (12 S30; 1.2026.10 draws
  # `x`, a gap, `more`; `x\\\`, a gap, `more`; `x\\\~more` for `\\\\~`).
  %w(c4-esc-desc-tab c4-esc-desc-pair-t c4-esc-desc-tilde c4-esc-desc-pair-tilde).each do |name|
    it "refuses #{name}'s escape by name" do
      DescriptionSpec.refusal(DescriptionSpec.source(name)).should eq("not laid out yet: creole or an escape in a description element (line 3)")
    end
  end

  it "refuses a sprite below a separator" do
    src = DescriptionSpec.c4("Person(a, \"A\", \"..x..\\n<$person>\")\nSystem(b, \"B\")\nRel(a, b, \"r\")")
    DescriptionSpec.refusal(src).should eq("not laid out yet: a C4 sprite below a .. separator (line 3)")
  end

  it "refuses a skinparam it does not know" do
    DescriptionSpec.refusal(DescriptionSpec.c4("skinparam rectangleShadowing true\nSystem(a, \"A\")\nSystem(b, \"B\")\nRel(a, b, \"x\")")).should eq("not laid out yet: skinparam rectangleShadowing in a description diagram (line 3)")
  end

  # What `$tags`, `AddElementTag` and `AddRelTag` write that this does not
  # draw (12 S19): unmeasured, or measured and drawn otherwise by 1.2026.8
  # (a tag's shadow, a boundary's tag, `$link`).
  {
    "AddElementTag(\"t\", $shadowing=\"true\")\nContainer(a, \"A\", $tags=\"t\")\nContainer(b, \"B\")\nRel(a, b, \"x\")"                                              => "not laid out yet: skinparam rectangle<<t>>Shadowing<<t>> in a description diagram (line 3)",
    "AddBoundaryTag(\"t\", $bgColor=\"#ffeeee\")\nSystem_Boundary(c, \"C\", $tags=\"t\") {\nContainer(a, \"A\")\n}\nContainer(b, \"B\")\nRel(a, b, \"x\")"            => "burl does not draw this yet: rectangle <<t_boundary>><<system_boundary>><<boundary>> with a body in a description diagram",
    "Container(a, \"A\", $link=\"https://example.com\")\nContainer(b, \"B\")\nRel(a, b, \"x\")"                                                                       => "burl does not draw this yet: a [[link]] on an element, as C4's $link writes it, in a description diagram",
    "AddElementTag(\"t\", $shape=EightSidedShape())\nskinparam rectangle<<t>>RoundCorner 10\nContainer(a, \"A\", $tags=\"t\")\nContainer(b, \"B\")\nRel(a, b, \"x\")" => "not laid out yet: a round and a diagonal corner on one rectangle",
    "AddRelTag(\"t\", $lineStyle=BoldLine(), $lineThickness=\"3\")\nContainer(a, \"A\")\nContainer(b, \"B\")\nRel(a, b, \"x\", $tags=\"t\")"                          => "not laid out yet: a link's tag with both line.bold and a thickness (line 6)",
    "AddElementTag(\"t\", $borderStyle=DottedLine())\nContainer(a, \"A\", $tags=\"t\")\nContainer(b, \"B\")\nRel(a, b, \"x\")"                                        => "not laid out yet: skinparam rectangle<<t>>BorderStyle dotted on a drawn rectangle (line 3)",
    "Container(a, \"A\")\nContainer(b, \"B\")\na -->> b <<>> : x"                                                                                                     => "burl does not draw this yet: a link's empty stereotype <<>> in a description diagram",
    "Container(a, \"A\", $tags=\"container\")\nContainer(b, \"B\")\nRel(a, b, \"x\")"                                                                                 => "burl does not draw this yet: rectangle <<container>><<container>> in a description diagram",
    # `<<&>>` alone is a wildcard to 1.2026.8 (burl-support's n01, a6, a8).
    "AddElementTag(\"&\", $bgColor=\"#ff0000\")\nContainer(a, \"A\")\nContainer(b, \"B\")\nRel(a, b, \"x\")" => "not laid out yet: skinparam rectangle<<&>>BackgroundColor, whose <<&>> 1.2026.8 reads as every stereotype (line 3)",
    "Container(a, \"A\", $tags=\"&\")\nContainer(b, \"B\")\nRel(a, b, \"x\")"                                => "burl does not draw this yet: a stereotype <<&>>, which 1.2026.8 reads as every stereotype, in a description diagram",
    "Container(a, \"A\")\nContainer(b, \"B\")\nRel(a, b, \"x\", $tags=\"&\")"                                => "burl does not draw this yet: a stereotype <<&>>, which 1.2026.8 reads as every stereotype, in a description diagram",
    # A stereotype's own StereotypeFontSize: 1.2026.8 draws the lines at it
    # and grows the box (burl-support's s1, s2), unmeasured here.
    "skinparam rectangle<<x>> {\nStereotypeFontSize 20\n}\nContainer(a, \"A\", $tags=\"x\")\nContainer(b, \"B\")\nRel(a, b, \"x\")" => "not laid out yet: skinparam rectangle<<x>>StereotypeFontSize 20 on a drawn rectangle (line 4)",
    "skinparam rectangle<<container>> {\nStereotypeFontSize 20\n}\nContainer(a, \"A\")\nContainer(b, \"B\")\nRel(a, b, \"x\")"      => "not laid out yet: skinparam rectangle<<container>>StereotypeFontSize 20 on a drawn rectangle (line 4)",
    # A qualified FontColor written after the StereotypeFontColor that
    # would draw the stereotype line, in another colour: 1.2026.8 draws
    # the line in the FontColor (burl-support-3's q01, q02; q06).
    "skinparam rectangle<<person>>FontColor #FF0000\nPerson(a, \"A\")\nSystem(b, \"B\")\nRel(a, b, \"x\")"                                                     => "not laid out yet: skinparam rectangle<<person>>FontColor #FF0000 after the stereotype's StereotypeFontColor, which 1.2026.8 then draws the stereotype in (line 3)",
    "skinparam rectangle<<system>>FontColor #FF0000\nPerson(a, \"A\")\nSystem(b, \"B\")\nRel(a, b, \"x\")"                                                     => "not laid out yet: skinparam rectangle<<system>>FontColor #FF0000 after the stereotype's StereotypeFontColor, which 1.2026.8 then draws the stereotype in (line 3)",
    "AddElementTag(\"t\", $bgColor=\"#ff0000\")\nskinparam rectangle<<t>>FontColor #00FF00\nSystem(a, \"A\", $tags=\"t\")\nSystem(b, \"B\")\nRel(a, b, \"x\")" => "not laid out yet: skinparam rectangle<<t>>FontColor #00FF00 after the stereotype's StereotypeFontColor, which 1.2026.8 then draws the stereotype in (line 4)",
  }.each do |body, why|
    it "refuses #{why.sub(/\A(?:burl does not draw this yet|not laid out yet): /, "").inspect}" do
      DescriptionSpec.refusal("@startuml\n!include <C4/C4_Container>\n#{body}\n@enduml\n").should eq(why)
    end
  end

  {
    "a description"  => "Person(u, \"User\", \"a --strike-- word\")\nSystem(s, \"S\")\nRel(u, s, \"x\")",
    "a name"         => "Person(u, \"a --strike-- b\")\nSystem(s, \"S\")\nRel(u, s, \"x\")",
    "a link's label" => "Person(u, \"U\")\nSystem(s, \"S\")\nRel(u, s, \"a --strike-- b\")",
  }.each do |place, body|
    it "refuses creole strike-through in #{place}, which 1.2026.8 draws struck and wider" do
      DescriptionSpec.refusal(DescriptionSpec.c4(body)).to_s.should start_with("not laid out yet: creole strike-through, a heading or a separator in ")
    end
  end

  it "refuses a tab by name rather than crashing (exit 200, not 1)" do
    src = DescriptionSpec.c4("Person(u, \"User\", \"tab\tx\")\nSystem(s, \"S\")\nRel(u, s, \"x\")")
    page, err = IO::Memory.new, IO::Memory.new
    PlantUML::CLI.pipe(src, "svg", page, err).should eq(200)
    err.to_s.lines[2].should contain("U+0009")
  end

  # The wrap breaks a node's tabbed title at its tab when the title is
  # wider than wrapWidth (a tab is whitespace to `Fission`; burl-support
  # measured it on 1.2026.10, 2026-11-17), which the shard does not draw.
  # A run of two spaces is refused as it is in any title line. `abc` and
  # `ab cd` are the controls: the refusals are about the width and the
  # run, not the tab or a single space.
  {"abcdefghijklmnopqrstuvwxyz" => "not laid out yet: a tabbed heading wider than wrapWidth, in a boundary's title (line 3)",
   "ab  cd"                     => "not laid out yet: a run of spaces in a boundary's title's line (line 3)",
   "abc"                        => nil,
   "ab cd"                      => nil}.each do |name, refusal|
    it "#{refusal ? "refuses" : "draws"} a node titled #{name}\\tx8, against wrapWidth 200" do
      src = "@startuml\n!include <C4/C4_Deployment>\nDeployment_Node(n, \"#{name}\\tx8\", \"t\"){\n  Container(c, \"C\", \"J\")\n}\nContainer(w, \"W\", \"J\")\nRel(w, c, \"r\")\n@enduml\n"
      DescriptionSpec.refusal(src).should eq(refusal)
    end
  end

  it "refuses CJK on a line that would wrap, where 1.2026.8 may break between any two glyphs" do
    long = "\u4F7F\u7528" * 12
    DescriptionSpec.refusal(DescriptionSpec.c4("Person(u, \"U\", \"#{long}\")\nSystem(s, \"S\")\nRel(u, s, \"x\")")).should eq("not laid out yet: CJK on a line that wraps, in a description element (line 3)")
  end

  it "draws text art as a refusal" do
    page, err = IO::Memory.new, IO::Memory.new
    PlantUML::CLI.pipe(DescriptionSpec.source("c4-ctx-min"), "utxt", page, err).should eq(200)
    err.to_s.lines[2].should eq("burl does not draw this yet: a description diagram as text art")
  end
end

describe "the dot bridge (12 S2, T9)" do
  it "refuses a layout dot gives up on, naming its exit" do
    text = File.read(DescriptionSpec::DIR / "dot-abort-TestRelations.dot")
    ex = expect_raises(PlantUML::Render::Refused) { PlantUML::Description::Dot.run(text) }
    ex.construct.should start_with("a layout Graphviz dot gave up on (killed by signal 6, SIGABRT: ")
    ex.construct.should contain("mincross.c")
  end

  it "refuses in a build with no pinned dot" do
    ex = expect_raises(PlantUML::Render::Refused) { PlantUML::Description::Dot.run("digraph g {}", "") }
    ex.construct.should eq("a description diagram, in a build with no pinned Graphviz dot")
  end

  # A shipped burl whose dot was removed, or a pin naming a store path
  # the host lacks: refused, never raised (plan 1591 slice 4).
  it "refuses a dot path that is not there, rather than raising" do
    missing = "/nonexistent/burl-spec/dot"
    ex = expect_raises(PlantUML::Render::Refused) { PlantUML::Description::Dot.run("digraph g {}", missing) }
    ex.construct.should eq("a description diagram, with no Graphviz dot that runs at #{missing}")
  end

  it "refuses a dot path that is not executable" do
    path = File.tempname("burl-spec-dot")
    File.write(path, "not a program")
    begin
      ex = expect_raises(PlantUML::Render::Refused) { PlantUML::Description::Dot.run("digraph g {}", path) }
      ex.construct.should eq("a description diagram, with no Graphviz dot that runs at #{path}")
    ensure
      File.delete(path)
    end
  end

  it "runs the dot the build pinned, not one on PATH" do
    PlantUML::Description::Dot::PINNED.should match(%r{\A/nix/store/[a-z0-9]{32}-graphviz-15\.1\.0/bin/dot\z})
  end

  it "reads a node, an edge and a label back by colour" do
    svg = PlantUML::Description::Dot.run(File.read(DescriptionSpec::DIR / "c4-ctx-min.dot"))
    nodes = [PlantUML::Description::Dot::Node.new(6, 154.0, 148.0), PlantUML::Description::Dot::Node.new(7, 94.6, 96.3)]
    edges = [PlantUML::Description::Dot::Edge.new(6, 7, 8, 30.5, 18.3)]
    pl = PlantUML::Description::Dot.read(svg, nodes, edges)
    pl.height.should eq(330)
    pl.nodes[6].should eq({0.0, -322.24})
    pl.nodes[7].should eq({29.73, -96.27})
    pl.labels[8].should eq({77.01, -144.27})
    pl.paths[8].first.should eq({77.01, -174.05})
    pl.paths[8].size.should eq(4)
  end

  # dot writes an id's hex digits in lower case (`#00000c`), and Svek's
  # text writes them in upper (`#00000C`), so the read-back ignores case.
  it "reads back ids of 10 and up, which dot writes in lower case" do
    svg = PlantUML::Description::Dot.run(File.read(DescriptionSpec::DIR / "c4-ctx-three.dot"))
    svg.should contain(%(stroke="#00000d"))
    nodes = (6..8).map { |i| PlantUML::Description::Dot::Node.new(i, 70.0, 58.0) }
    edges = [PlantUML::Description::Dot::Edge.new(6, 7, 9, 30.0, 18.0), PlantUML::Description::Dot::Edge.new(7, 8, 13, 37.0, 18.0)]
    pl = PlantUML::Description::Dot.read(svg, nodes, edges)
    pl.labels.keys.should eq([9, 13])
    pl.paths[13].size.should eq(4)
  end
end

# C4_Component (plan 1277 slice 4, formal-spec 12 S18): `Component` and
# `Component_Ext` are `Container`'s siblings under the `component` and
# `external_component` stereotypes. A source 1.2026.8 draws and burl does
# not is refused by name, and one the jar errors on is never drawn.
describe "what C4_Component's kinds refuse by name (12 S18)" do
  comp = ->(body : String) { "@startuml\n!include <C4/C4_Component>\n#{body}\n@enduml\n" }
  {
    # `$link` writes `[[…]]` after the alias, refused by that name since
    # lane-c4dtags (it read as `rectangle <<component>>` before).
    "Component(a, \"A\", \"\", \"\", \"\", \"\", \"http://x.org\")\nComponent(b, \"B\")\nRel(a, b, \"u\")" => "burl does not draw this yet: a [[link]] on an element, as C4's $link writes it, in a description diagram",
    # 1.2026.8 exits 200 on this source (a link to an undeclared alias):
    # TestRelations from the C4-PlantUML percy tests. burl exits 200 too.
    "Component(a, \"A\")\nComponent(b, \"B\")\nRel_(a, To_Rel_UP, \"A label\", \"-UP->>\")" => "burl does not draw this yet: a link to an undeclared To_Rel_UP in a description diagram",
    # A component alone is a page 1.2026.8 lays out without dot, which the
    # shard does not do yet; two or more with no link draw (c4-nolink-*).
    "Component(a, \"A\")" => "not laid out yet: a description diagram of one element, which 1.2026.8 lays out without dot",
  }.each do |body, why|
    it "refuses #{body.lines.last.inspect}" do
      DescriptionSpec.refusal(comp.call(body)).should eq(why)
    end
  end
end

# Svek's link order (12 S23; `CucaDiagramFileMakerSvek.addLinkNew` at
# 149874a): each link joins the end of the run that starts at the first
# link already placed on its pair, in either direction. The page fixtures
# c4-reo-* and c4-dyn-bus are the jar's own captures of it.
describe "Svek's link order (12 S23)" do
  link = ->(from : String, to : String, label : String) { PlantUML::Description::Link.new(from, to, label, 0) }

  it "puts L1(a,b) L2(c,d) L3(a,b) L4(e,f) L5(b,a) in the order L1 L3 L5 L2 L4" do
    links = [link.call("a", "b", "L1"), link.call("c", "d", "L2"), link.call("a", "b", "L3"),
             link.call("e", "f", "L4"), link.call("b", "a", "L5")]
    PlantUML::Description::Draw.svek_order(links).map(&.label).should eq(%w(L1 L3 L5 L2 L4))
  end

  it "changes nothing it has already ordered" do
    links = [link.call("a", "b", "1"), link.call("c", "d", "2"), link.call("b", "c", "3"),
             link.call("b", "a", "4"), link.call("d", "a", "5"), link.call("a", "b", "6")]
    once = PlantUML::Description::Draw.svek_order(links)
    once.map(&.label).should eq(%w(1 4 6 2 3 5))
    PlantUML::Description::Draw.svek_order(once).should eq(once)
  end

  it "leaves links on distinct pairs in source order, a shared end being no pair" do
    links = [link.call("a", "b", "ab"), link.call("a", "c", "ac"), link.call("c", "b", "cb")]
    PlantUML::Description::Draw.svek_order(links).map(&.label).should eq(%w(ab ac cb))
  end
end

# The pragmas 1.2026.10 draws a dot page the same with as without
# (`Pragma::GRAPH_DRAWN`; measured 2026-11-18 on a C4 page and a state
# page, each byte-equal to the page with no pragma once plantuml-src is
# cut). Each is drawn as the page without it; state_spec holds the
# state half.
describe "the pragmas a page laid out by dot draws (plan 1354 P1)" do
  {"layout dot", "LAYOUT DOT", "teoz true", "svek_trace on", "useVerticalIf on",
   "horizontalLineBetweenDifferentPackageAllowed", "horizontalLineBetweenDifferentPackageAllowed true"}.each do |pragma|
    it "draws a C4 page under !pragma #{pragma} as without it" do
      body = "!include <C4/C4_Context>\nSystem(a, \"A\")\nSystem(b, \"B\")\nRel(a, b, \"x\")\n@enduml\n"
      plain = "@startuml\n#{body}"
      g = PlantUML::Description.parse("@startuml\n!pragma #{pragma}\n#{body}")
      PlantUML::CLI.parse_refusal(g.diagram).should be_nil
      DescriptionSpec.svg("@startuml\n!pragma #{pragma}\n#{body}").should eq(DescriptionSpec.svg(plain))
    end
  end
end

# PAGECHROME (12 S42): a header, a footer, a caption and a legend that is no table round a
# Svek page, as the sequence page's chrome and legend set them.
describe "a description page's chrome (PAGECHROME)" do
  %w(pc-c4-header pc-legend pc-footer pc-caption pc-c4-footer-version).each do |name|
    it "draws #{name} as the oracle does" do
      jar = File.read(DescriptionSpec::DIR / "#{name}.svg")
      ours = DescriptionSpec.svg(DescriptionSpec.source(name))
      SvgGeometry.difference(jar, ours).should be_nil
      DescriptionSpec.paints(ours).should eq(DescriptionSpec.paints(jar))
    end
  end
end
