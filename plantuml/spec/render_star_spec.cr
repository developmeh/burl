require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# A `*` that no creole command reads, in a message label (formal-spec 11 S17,
# T17; plan 318, RND-3b D2, lane-puml-c4legend). Each fixture is a probe's
# source (`oracle/star-*.puml`) and the picture oracle's own SVG of it
# (`.svg`), recorded 2026-11-08 from the jar at `149874a` with the oracle's
# fonts.conf: a lone `*`, an unclosed or unpaired `**`, a `*` inside each run
# kind, and c4-bank's `**select * from users where username = ?**`, alone and
# under C4's `wrapWidth 200`.
module StarSpec
  DIR = Path[__DIR__, "fixtures", "render", "oracle"]

  def self.names : Array(String)
    Dir.glob((DIR / "star-*.puml").to_s).map { |f| File.basename(f, ".puml").lchop("star-") }.sort
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  # Each text's weight, style, size and text, in order (`difference`
  # compares neither of the first two).
  def self.styles(svg : String) : Array(String)
    SvgGeometry.elements(svg).compact_map do |n|
      next unless n.name == "text"
      "#{n["font-weight"]? || "-"}/#{n["font-style"]? || "-"}/#{n["font-size"]?}/#{n.text}"
    end
  end
end

describe "a * no creole reads, in a label" do
  it "has the fixtures it was measured on" do
    StarSpec.names.size.should eq(28)
  end

  StarSpec.names.each do |name|
    it "draws #{name} as the oracle does" do
      o = File.read(StarSpec::DIR / "star-#{name}.svg")
      s = StarSpec.svg(File.read(StarSpec::DIR / "star-#{name}.puml"))
      (SvgGeometry.difference(o, s) || SvgGeometry.size_difference(o, s)).should be_nil
      StarSpec.styles(s).should eq(StarSpec.styles(o))
    end
  end

  # The `*` takes its run's face: one bold text, as c4-bank's `Rel` writes it.
  it "draws a * inside bold in bold" do
    s = StarSpec.svg(File.read(StarSpec::DIR / "star-in-bold-c4.puml"))
    StarSpec.styles(s).last.should eq("700/-/13/select * from users where username = ?")
  end

  # Still refused: a bullet, whatever stars it holds, and a `*` in a place
  # where it was not measured (a note, a participant's name).
  {
    {"A -> B : **a**b**", "a creole bullet in a label", 2},
    {"A -> B : a\\n* b", "a creole bullet in a label", 2},
    {"note over A : select * from", "creole or an escape in a note", 2},
    {"participant \"a * b\" as A", "creole or an escape in a participant name", 2},
  }.each do |(body, construct, line)|
    it "refuses #{body} as #{construct}" do
      e = expect_raises(PlantUML::Render::Refused) { StarSpec.svg("@startuml\n#{body}\n@enduml\n") }
      e.construct.should eq(construct)
      e.line_number.should eq(line)
    end
  end
end
