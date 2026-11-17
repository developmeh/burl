require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"
require "./oracle_expected"

# A participant's name of several lines, or with creole (formal-spec 11; plan
# 318, RND-2 CR-3): a `participant c1 [` ... `]` display, C4's form for every
# participant, and a quoted name with `\n` in every kind. Each fixture is a
# probe's source (`oracle/display-*.puml`) and the picture oracle's own SVG of
# it (`oracle/display-*.svg`), recorded 2026-10-16 from the jar at `149874a`
# with the oracle's fonts.conf. `display-ws-*` and `display-eq-*`
# (lane-puml-displaystrip) are display lines with blanks around them and a
# line of `=`s: 1.2026.8 removes the indentation every line shares
# (`BlocLines.removeEmptyColumns`) and keeps every other blank. The parser
# trimmed each line until 2026-10-16, and drew ` ab` under `wide line` 3.64
# left of where 1.2026.8 does (plantuml.burl note 37,
# `displaystrip-probes-2026-10-16.tar.gz`). `display-hn-k3` is a heading
# ending in an NBSP (CR-4, `creole-cr4-2026-10-16.tar.gz`). 1.2026.8 kept
# it and 1.2026.10 trims it (plan 1354, M6).
module DisplaySpec
  DIR = Path[__DIR__, "fixtures", "render", "oracle"]

  def self.names : Array(String)
    Dir.glob((DIR / "display-*.puml").to_s).map { |f| File.basename(f, ".puml").lchop("display-") }.sort
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  # Each text's weight, style, size and text, in order (`difference`
  # compares none of the first two).
  def self.styles(svg : String) : Array(String)
    SvgGeometry.elements(svg).select(&.name.==("text")).map do |n|
      "#{n["font-weight"]? || "-"}/#{n["font-style"]? || "-"}/#{n["font-size"]?}/#{n.text}"
    end
  end
end

describe "a participant's display and multi-line name" do
  it "has the fixtures it was measured on" do
    DisplaySpec.names.size.should eq(56)
  end

  DisplaySpec.names.each do |name|
    it "draws #{name} as the oracle does" do
      OracleExpected.check("render/oracle/display-#{name}.svg") do
        o = OracleExpected.read(DisplaySpec::DIR / "display-#{name}.svg")
        s = DisplaySpec.svg(File.read(DisplaySpec::DIR / "display-#{name}.puml"))
        (SvgGeometry.difference(o, s) || SvgGeometry.size_difference(o, s)).should be_nil
        DisplaySpec.styles(s).should eq(DisplaySpec.styles(o))
      end
    end
  end

  # Not drawn, each by name at the participant's line.
  {
    # A rule with a title (11 G2): 1.2026.8 draws its title and a line.
    "participant c1 [\n== H ==\nbody\n]\nc1 -> B : m" => "creole strike-through, a heading or a separator in a participant name",
    # A link (`[[x]]`), where a lone bracket is text.
    "participant \"[[x]] y\" as c1\nc1 -> B : m" => "creole or an escape in a participant name",
    # Bold italic: its face is unmeasured. A heading with italic inside is
    # refused before that, as a heading with markup in it.
    "participant c1 [\n**//i//**\n]\nc1 -> B : m" => "creole bold italic in a participant name",
    "participant c1 [\n== //i//\n]\nc1 -> B : m"  => "creole inside a heading in a participant name",
    "participant c1 [\n**open\n]\nc1 -> B : m"    => "a creole bullet in a participant name",
    # `b` is 22 in 1.2026.8, the heading's 4 again on its 18 (2026-10-16).
    "participant c1 [\nwide line\n= h**b**\n]\nc1 -> B : m" => "creole inside a heading in a participant name",
    "participant \"x %autonumber% z\" as c1\nc1 -> B : m"   => "%autonumber% in a participant name",
    # A heading after a blank: 1.2026.8 draws `  = h` and ` ==` as text, and
    # the check reads them as a heading, as it does in every element's text.
    "participant c1 [\nwide line\n  = h\n]\nc1 -> B : m" => "creole strike-through, a heading or a separator in a participant name",
    "participant c1 [\nx\n ==\ny\n]\nc1 -> B : m"        => "creole strike-through, a heading or a separator in a participant name",
  }.each do |body, construct|
    it "refuses #{body.gsub("\n", " / ")} as #{construct}" do
      e = expect_raises(PlantUML::Render::Refused, construct) { DisplaySpec.svg("@startuml\n#{body}\n@enduml\n") }
      e.line_number.should eq(2)
    end
  end

  # A line indented with a tab: 1.2026.8 draws `ab` 14.56 right of where
  # `ab` alone is, a tab's advance the measure has no glyph for.
  it "refuses a display line indented with a tab as text the measure cannot size" do
    expect_raises(PlantUML::Render::Refused, "text the measure cannot size") do
      DisplaySpec.svg("@startuml\nparticipant c1 [\nwide line\n\tab\n]\nc1 -> B : m\n@enduml\n")
    end
  end

  # A block with no line, which 1.2026.8 fails on, and one whose lines
  # come to one empty line, which it draws with no name in a narrower head.
  {
    "participant c1 [\n]"       => "a `participant ... [` block with no lines; the reference implementation rejects it",
    "participant c1 [\n    \n]" => "a `participant ... [` block of one blank line",
  }.each do |body, detail|
    it "keeps #{body.gsub("\n", " / ")} from the drawing: #{detail}" do
      d = PlantUML.parse("@startuml\n#{body}\nc1 -> B : m\n@enduml\n")
      u = d.unsupported.first
      {u.construct, u.detail, u.line_number}.should eq({"participant", detail, 2})
    end
  end

  # 1.2026.8 reads `actor c1 [` as a class diagram's element, not a
  # display (its `data-diagram-type` is CLASS; `CommandParticipantMultilines`
  # takes `participant` alone, `:76`), so the parser keeps refusing it.
  it "keeps refusing a display opened by any kind but participant" do
    d = PlantUML.parse("@startuml\nactor c1 [\nfirst\n]\nc1 -> B : m\n@enduml\n")
    d.unsupported.first.construct.should eq("actor")
  end
end
