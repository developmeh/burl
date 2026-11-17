require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"
require "./oracle_expected"

# `skinparam padding N` (07 T42, T139; plan 318, lane-puml-padding; Paul,
# 2026-10-15: "Draw the banner, matching 1.2026.8", which covers `padding`
# too). Every fixture is the picture oracle's own SVG (`oracle/padding-*`),
# recorded 2026-10-15 from the jar at `149874a` with the oracle's fonts.conf,
# from the block form `skinparam {` / `Padding N` / `}`, which pads and draws
# no banner.
module PaddingSpec
  def self.source(body : String, n : String) : String
    "@startuml\nskinparam {\n  Padding #{n}\n}\n#{body}\n@enduml\n"
  end

  def self.svg(body : String, n : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source(body, n))))
  end

  def self.fixture(name : String) : String
    OracleExpected.read(Path[__DIR__, "fixtures", "render", "oracle", "#{name}.svg"])
  end

  # nil when the shard's page draws as the fixture does, to three
  # decimals: every element's geometry and text, then the canvas.
  def self.difference(name : String, svg : String) : String?
    o = fixture(name)
    SvgGeometry.difference(o, svg) || SvgGeometry.size_difference(o, svg)
  end

  # The same, as a set: 1.2026.8 draws a group's frame twice (once as a
  # body, before the lifelines) and an `else` line in another order, at
  # N = 0 as at any other, which is not padding's to settle. So a group
  # fixture is compared as its drawn elements, duplicates dropped, in
  # sorted order, each to three decimals; and the canvas.
  def self.set_difference(name : String, svg : String) : String?
    o = fixture(name)
    a, b = drawn_set(o), drawn_set(svg)
    return "#{a.size} distinct drawn elements against #{b.size}" unless a.size == b.size
    a.zip(b).each do |(p, q)|
      return "#{p[0]} against #{q[0]}" unless p[0] == q[0] && p[1].size == q[1].size
      return "#{p[0]}: #{p[1]} against #{q[1]}" unless p[1].zip(q[1]).all? { |(x, y)| (x - y).abs <= SvgGeometry::TOLERANCE }
    end
    canvas = ->(s : String) { s[/viewBox="[^"]*"/]? }
    canvas.call(o) == canvas.call(svg) ? nil : "the canvas: #{canvas.call(o)} against #{canvas.call(svg)}"
  end

  private def self.drawn_set(svg : String) : Array({String, Array(Float64)})
    SvgGeometry.elements(svg).map do |n|
      nums = SvgGeometry::GEOMETRIC.flat_map { |k| n[k]?.try { |v| v.scan(/-?\d+(?:\.\d+)?/).map(&.[0].to_f) } || [] of Float64 }
      {"#{n.name} #{n.text.tr(" ", " ")}", nums}
    end.uniq { |(k, v)| {k, v.map(&.round(3))} }.sort_by { |(k, v)| {k, v.map(&.round(2))} }
  end

  BODIES = {
    "heads"     => "participant P\nactor Ac\nboundary Bd\ncontrol Ct\nentity En\ndatabase Db\ncollections Co\nqueue Qu\nP -> Ac : hi",
    "stereo"    => "participant \"Long name\" as L <<S>>\nparticipant B\nL -> B : x",
    "msg"       => "A -> B : hello\nB --> A : ok\nA -> B : two\\nlines",
    "self"      => "A -> A : self\nA -> B : x",
    "autonum"   => "autonumber\nA -> B : x\nB -> A : y",
    "return"    => "A -> B ++ : x\nreturn r",
    "exo"       => "[-> A : in\nA ->] : out",
    "act"       => "A -> B ++ : x\nB -> B ++ : s\nB --> A -- : y",
    "create"    => "A -> B ** : c\nA -> B : x\ndestroy B",
    "newpage"   => "A -> B : x\nnewpage\nA -> B : y",
    "nolabel"   => "A -> B\nB -> A",
    "notes"     => "A -> B : x\nnote left of A : nl\nnote right of B : nr\nnote over A, B : ov\nhnote over A : h\nrnote over B : r",
    "notemsg"   => "A -> B : x\nnote left : n1\nB -> A : y\nnote right : n2",
    "emptynote" => "A -> B : x\nnote over A : \nB -> A : y",
    "blocknote" => "A -> B : x\nnote left of A\n\nend note\nB -> A : y",
    "ref"       => "ref over A, B : r1\nA -> B : x",
    "divider"   => "A -> B : x\n== div ==\nB -> A : y",
    "delay"     => "A -> B : x\n... d ...\nB -> A : y",
    "bare"      => "A -> B : x\n...\nB -> A : y",
    "gap"       => "A -> B : x\n|||\n||45||\nB -> A : y",
    "box"       => "box \"Bx\"\nparticipant A\nparticipant B\nend box\nA -> B : x",
    "x1"        => "box \"Outer\"\nbox \"Inner\"\nparticipant A\nend box\nparticipant B\nend box\nA -> B : x",
    "x2"        => "box\nparticipant A\nend box\nA -> B : x",
    "x3"        => "box \"A rather wide box title over one head\"\nparticipant A\nend box\nA -> B : x",
    "legend"    => "A -> B : x\nlegend\nL1\nendlegend",
    "x4"        => "A -> B : x\nlegend top right\nline one\nline two longer\nendlegend",
    "x5"        => "A -> B : x\nlegend left\nL\nendlegend",
    "g1"        => "A -> B : x\ngroup g [lbl]\nA -> B : y\nelse e\nB -> A : z\nend",
    "g2"        => "A -> B : x\nalt yes\nA -> B : y\nelse\nB -> A : z\nend",
    "g3"        => "A -> B : x\ngroup outer\ngroup inner [deep]\nA -> B : y\nend\nend",
    "g4"        => "A -> B : x\nalt a very long condition label here\nA -> B : y\nelse another rather long else label\nB -> A : z\nend",
    "g5"        => "A -> B : x\ngroup g\nA -> B : y\nnote right of B : n\nend",
  }

  # The recorded cases: probe and N. Every construct the shard draws, at
  # 5 or 40 or both, and two at 2.5 (a note's outline is truncated to
  # whole units, so a fractional N is its own case).
  CASES = %w(heads-40 stereo-5 msg-5 msg-40 self-40 autonum-5 autonum-40 autonum-2.5 return-5 exo-5 act-40
    create-5 newpage-40 nolabel-5 notes-5 notes-40 notes-2.5 notemsg-40 emptynote-5 blocknote-40 ref-5 ref-40
    divider-40 delay-5 bare-40 gap-40 box-5 x1-40 x2-5 x3-40 legend-5 x4-40 x5-5 g1-5 g2-40 g3-5 g4-40 g5-40)
end

describe "skinparam padding, drawn as the oracle draws it" do
  PaddingSpec::CASES.each do |c|
    probe, n = c.split('-', 2)
    body = PaddingSpec::BODIES[probe]
    it "draws #{body.inspect} at padding #{n} as the oracle does (#{c})" do
      svg = PaddingSpec.svg(body, n)
      if probe.starts_with?('g')
        PaddingSpec.set_difference("padding-#{c}", svg).should be_nil
      else
        PaddingSpec.difference("padding-#{c}", svg).should be_nil
      end
    end
  end

  # The one-line form draws the same geometry and the banner, on both
  # pages of the glyphs base (`oracle/skinparam-noop-glyphs`'s diagram: every
  # glyph kind, a note of each shape, a self-message, a `newpage`).
  it "draws the one-line form with its banner, both pages, as the oracle does" do
    OracleExpected.check("render/oracle/padding-glyphs-line40.svg", "render/oracle/padding-glyphs-line40-p2.svg") do
      body = "actor Ac\nboundary Bd\ncontrol Ct\ndatabase Db\nentity En\nqueue Qu\nparticipant P\nAc -> Bd : hi\nCt -> Db : x\n" \
             "En -> Qu : y\nnote left of Ac : a note\nhnote over Bd : an hnote\nrnote right of Qu : an rnote\nP -> P : self\n" \
             "newpage\nAc -> Bd : p2"
      pages = PlantUML::Render::Svg.render_pages(PlantUML.parse("@startuml\nskinparam padding 40\n#{body}\n@enduml\n"))
      pages.size.should eq(2)
      {"", "-p2"}.each_with_index { |p, i| PaddingSpec.difference("padding-glyphs-line40#{p}", pages[i]).should be_nil }
    end
  end

  it "is the plain picture at 0, and N at any value, a fraction included" do
    PaddingSpec.svg(PaddingSpec::BODIES["msg"], "0").should eq(PaddingSpec.svg(PaddingSpec::BODIES["msg"], "00"))
    PaddingSpec.svg(PaddingSpec::BODIES["msg"], "0").should_not eq(PaddingSpec.svg(PaddingSpec::BODIES["msg"], "0.5"))
  end

  # Unmeasured, and refused by name and line: padding beside a key that
  # also pads or widens a text, and a value that is not a number (which
  # 1.2026.8 reads as 0).
  it "refuses what it has not measured, naming the line" do
    {"skinparam padding 5\nskinparam MinClassWidth 80\nA -> B : x"         => "skinparam MinClassWidth with skinparam padding (line 3)",
     "skinparam SequenceMessagePadding 4\nskinparam padding 5\nA -> B : x" => "skinparam SequenceMessagePadding with skinparam padding (line 2)",
     "skinparam padding 5\nskinparam SequenceMessageMargin 4\nA -> B : x"  => "skinparam SequenceMessageMargin with skinparam padding (line 3)",
     "skinparam padding five\nA -> B : x"                                  => "skinparam padding five (line 2)",
     "skinparam padding -3\nA -> B : x"                                    => "skinparam padding -3 (line 2)"}.each do |body, refusal|
      expect_raises(PlantUML::Render::Refused, refusal) do
        PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n#{body}\n@enduml\n"))
      end
    end
    PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nskinparam MinClassWidth 80\nA -> B : x\n@enduml\n"))
  end
end
