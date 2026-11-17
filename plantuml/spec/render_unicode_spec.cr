require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# `<U+XXXX>` in a message label, read as its character (formal-spec 11 S19,
# T19; plan 318, RND-3b E2b, lane-puml-c4legend). Each fixture is a probe's
# source (`oracle/uplus-*.puml`) and the picture oracle's own SVG of it
# (`.svg`), recorded 2026-11-08 from the jar at `149874a` with the oracle's
# fonts.conf: four and five digits, either case, beside letters, twice, in
# bold and in italic. C4's legend swatch `<U+25AF>` in a legend table is
# `render_legend_table_spec.cr`'s.
module UnicodeSpec
  DIR = Path[__DIR__, "fixtures", "render", "oracle"]

  def self.names : Array(String)
    Dir.glob((DIR / "uplus-*.puml").to_s).map { |f| File.basename(f, ".puml").lchop("uplus-") }.sort
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  # Each text's weight, style, size and text, sorted.
  def self.faces(svg : String) : Array(String)
    SvgGeometry.elements(svg).compact_map do |n|
      next unless n.name == "text"
      "#{n["font-weight"]? || "-"}/#{n["font-style"]? || "-"}/#{n["font-size"]?}/#{n.text}"
    end.sort
  end
end

describe "<U+XXXX> in a label" do
  it "has the fixtures it was measured on" do
    UnicodeSpec.names.size.should eq(12)
  end

  UnicodeSpec.names.each do |name|
    it "draws #{name} as the oracle does" do
      o = File.read(UnicodeSpec::DIR / "uplus-#{name}.svg")
      s = UnicodeSpec.svg(File.read(UnicodeSpec::DIR / "uplus-#{name}.puml"))
      (SvgGeometry.difference(o, s) || SvgGeometry.size_difference(o, s)).should be_nil
      UnicodeSpec.faces(s).should eq(UnicodeSpec.faces(o))
    end
  end

  # The character joins the run it sits in: `a <U+25AF> b` is one text,
  # as `a ▯ b` written raw is (`v01`).
  it "draws the character inside its run" do
    texts = SvgGeometry.elements(UnicodeSpec.svg(File.read(UnicodeSpec::DIR / "uplus-v01.puml"))).select(&.name.==("text")).map(&.text)
    texts.should contain("a ▯ b")
  end

  # Under a wrap width a line holding one is cut as creole is, never as the
  # written text.
  it "draws it as its character under a wrap width" do
    s = UnicodeSpec.svg("@startuml\nskinparam wrapWidth 200\nA -> B : a <U+25AF> b\n@enduml\n")
    texts = SvgGeometry.elements(s).select(&.name.==("text")).map(&.text)
    texts.should contain("▯")
    texts.none?(&.includes?("<U+")).should be_true
  end

  # Not drawn, each by name: what 1.2026.8 reads as something else
  # (`v03`, `v05`, `v08`, `v09`), and the form in a place the flag does not
  # reach, where it is unmeasured.
  {
    {"A -> B : a <u+25AF> b", "creole or an escape in a label"},
    {"A -> B : a <U+041> b", "creole or an escape in a label"},
    {"A -> B : a <U+00025AF> b", "creole or an escape in a label"},
    {"A -> B : a <U+ 25AF> b", "creole or an escape in a label"},
    {"note over A : a <U+25AF> b", "creole or an escape in a note"},
    # A note reaches `Creole.pieces` through two callers
    # (`tiles/note_creole.cr`): with `unicode` at both, both note rows draw;
    # at the check caller alone, the plain one is still refused
    # (lane-puml-c4legend's mutants, 2026-11-08).
    {"note over A : **a** <U+25AF> b", "creole or an escape in a note"},
    {"participant \"a <U+25AF> b\" as A", "creole or an escape in a participant name"},
    {"A -> B : x\nlegend\na <U+25AF> b\nendlegend", "creole or an escape in a legend"},
  }.each do |(body, construct)|
    it "refuses #{body.gsub("\n", " / ")} as #{construct}" do
      e = expect_raises(PlantUML::Render::Refused) { UnicodeSpec.svg("@startuml\n#{body}\n@enduml\n") }
      e.construct.should eq(construct)
    end
  end
end
