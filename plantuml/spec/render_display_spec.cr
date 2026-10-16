require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# A participant's name of several lines, or with creole (formal-spec 11;
# plan 318, RND-2 CR-3): a `participant c1 [` ... `]` display, C4's form
# for every participant, and a quoted name with `\n` in every kind. Each
# fixture is a probe's source (`o8/display-*.puml`) and 1.2026.8's own SVG
# of it (`o8/display-*.svg`), recorded 2026-10-16 from the jar at
# `149874a` with the oracle's fonts.conf.
module DisplaySpec
  DIR = Path[__DIR__, "fixtures", "render", "o8"]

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
    DisplaySpec.names.size.should eq(36)
  end

  DisplaySpec.names.each do |name|
    it "draws #{name} as 1.2026.8 does" do
      o = File.read(DisplaySpec::DIR / "display-#{name}.svg")
      s = DisplaySpec.svg(File.read(DisplaySpec::DIR / "display-#{name}.puml"))
      (SvgGeometry.difference(o, s) || SvgGeometry.size_difference(o, s)).should be_nil
      DisplaySpec.styles(s).should eq(DisplaySpec.styles(o))
    end
  end

  # Not drawn, each by name at the participant's line.
  {
    # A rule with a title (11 G2): 1.2026.8 draws its title and a line.
    "participant c1 [\n== H ==\nbody\n]\nc1 -> B : m" => "creole strike-through, a heading or a separator in a participant name",
    # A link (`[[x]]`), where a lone bracket is text.
    "participant \"[[x]] y\" as c1\nc1 -> B : m" => "creole or an escape in a participant name",
    # A heading with italic inside: bold italic's face is unmeasured.
    "participant c1 [\n== //i//\n]\nc1 -> B : m"          => "creole bold italic in a participant name",
    "participant c1 [\n**open\n]\nc1 -> B : m"            => "a creole bullet in a participant name",
    "participant \"x %autonumber% z\" as c1\nc1 -> B : m" => "%autonumber% in a participant name",
  }.each do |body, construct|
    it "refuses #{body.gsub("\n", " / ")} as #{construct}" do
      e = expect_raises(PlantUML::Render::Refused, construct) { DisplaySpec.svg("@startuml\n#{body}\n@enduml\n") }
      e.line_number.should eq(2)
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
