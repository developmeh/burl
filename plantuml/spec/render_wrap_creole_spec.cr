require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# Creole in a message label under a wrap width (formal-spec 11 S16, T16; plan
# 318, RND-3b D1, lane-puml-c4wrap). Each fixture is a probe's source
# (`oracle/wrapcreole-*.puml`) and the picture oracle's own SVG of it
# (`.svg`), recorded 2026-11-08 from the jar at `149874a` with the oracle's
# fonts.conf: a plain diagram under `maxMessageSize`, `wrapWidth` or
# `wrapMessageWidth` with each creole form, and `c4src-*`, six C4 sources
# whose first `Rel` writes `**label**` under C4's `wrapWidth 200`, drawn end
# to end.
module WrapCreoleSpec
  DIR = Path[__DIR__, "fixtures", "render", "oracle"]

  def self.names : Array(String)
    Dir.glob((DIR / "wrapcreole-*.puml").to_s).map { |f| File.basename(f, ".puml").lchop("wrapcreole-") }.sort
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  # Each text's weight, style, decoration, size and text, in order
  # (`difference` compares none of the first three).
  def self.styles(svg : String) : Array(String)
    SvgGeometry.elements(svg).compact_map do |n|
      next unless n.name == "text"
      "#{n["font-weight"]? || "-"}/#{n["font-style"]? || "-"}/#{n["text-decoration"]? || "-"}/#{n["font-size"]?}/#{n.text}"
    end
  end
end

describe "creole in a wrapped label" do
  it "has the fixtures it was measured on" do
    WrapCreoleSpec.names.size.should eq(45)
  end

  WrapCreoleSpec.names.each do |name|
    it "draws #{name} as the oracle does" do
      o = File.read(WrapCreoleSpec::DIR / "wrapcreole-#{name}.svg")
      s = WrapCreoleSpec.svg(File.read(WrapCreoleSpec::DIR / "wrapcreole-#{name}.puml"))
      (SvgGeometry.difference(o, s) || SvgGeometry.size_difference(o, s)).should be_nil
      WrapCreoleSpec.styles(s).should eq(WrapCreoleSpec.styles(o))
    end
  end

  # A space is a text of its own in the face of the run it sits in, not
  # the label's: in `<b>x y</b> z w v` at 40 the first is bold, the second
  # regular, and the third, on the next line, regular. Every face's space
  # is 3.38 wide at 13 points, so no geometry can tell them apart.
  it "draws each space in its own run's face" do
    s = WrapCreoleSpec.svg(File.read(WrapCreoleSpec::DIR / "wrapcreole-space-faces.puml"))
    spaces = WrapCreoleSpec.styles(s).select(&.ends_with?("/\u00A0"))
    spaces.should eq(["700/-/-/13/\u00A0", "-/-/-/13/\u00A0", "-/-/-/13/\u00A0"])
  end

  # Not drawn, each by name at its line: blanks that are not one space
  # between two words, CJK (1.2026.8 may break between two ideographs), a
  # `<size>` or an icon alone on a line in a numbered label, and a bullet.
  {
    {"skinparam maxMessageSize 60\nA -> B : **a ** b", "a wrapped label with a run of spaces", 3},
    {"skinparam maxMessageSize 60\nA -> B : **a**  b", "a wrapped label with a run of spaces", 3},
    {"skinparam maxMessageSize 60\nA -> B : **a** b ** c**", "a wrapped label with a run of spaces", 3},
    {"skinparam maxMessageSize 60\nA -> B : **a**\tb", "a wrapped label with a blank other than a space", 3},
    {"skinparam maxMessageSize 60\nA -> B : **a**\u2003b", "a wrapped label with a blank other than a space", 3},
    {"skinparam maxMessageSize 60\nA -> B : **a** \u6F22\u5B57", "CJK in a wrapped label with creole", 3},
    {"skinparam maxMessageSize 60\nautonumber\nA -> B : <size:20>a b</size> c", "creole <size> in a numbered label", 4},
    {"skinparam maxMessageSize 20\nautonumber\nA -> B : **aaaa** bbbb <&star>", "an OpenIconic icon alone on a line of a numbered label", 4},
    {"skinparam maxMessageSize 30\nA -> B : ** b c**", "a creole bullet in a label", 3},
  }.each do |(body, construct, line)|
    it "refuses #{body.gsub("\n", " / ")} as #{construct}" do
      e = expect_raises(PlantUML::Render::Refused) { WrapCreoleSpec.svg("@startuml\n#{body}\n@enduml\n") }
      e.construct.should eq(construct)
      e.line_number.should eq(line)
    end
  end
end
