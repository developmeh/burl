require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"
require "./oracle_expected"

# A table written in a message's label (formal-spec 11 S23, T23; plan 318,
# c4-h-props P). Each fixture is a probe's source (`oracle/ltable-*.puml`) and
# the picture oracle's own SVG of it (`.svg`), recorded 2026-11-08 from the
# jar at `149874a` with the oracle's fonts.conf: header and body cells, ragged
# rows, blank cells, creole and links in a cell, text above, below and wrapped
# around the table, each alignment, each message kind, teoz, and C4's
# `SetPropertyHeader`, `WithoutPropertyHeader` and `AddProperty` under a
# `Rel`, c4-h-props among them.
module LabelTableSpec
  DIR = Path[__DIR__, "fixtures", "render", "oracle"]

  def self.names : Array(String)
    Dir.glob((DIR / "ltable-*.puml").to_s).map { |f| File.basename(f, ".puml").lchop("ltable-") }.sort
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  # Each text's weight, style and text, in order (`difference` compares
  # neither of the first two).
  def self.styles(svg : String) : Array(String)
    SvgGeometry.elements(svg).compact_map do |n|
      next unless n.name == "text"
      "#{n["font-weight"]? || "-"}/#{n["font-style"]? || "-"}/#{n["font-size"]?}/#{n.text}"
    end
  end

  # Each line's stroke colour, in order, which `difference` does not
  # compare: the table's rules are in the label's colour (`p12`, C4's #666).
  def self.strokes(svg : String) : Array(String)
    SvgGeometry.elements(svg).compact_map do |n|
      next unless n.name == "line"
      n["style"]?.try { |st| st[/stroke:([^;]+)/, 1]? }.try { |c| PlantUML::Render::Colour.parse?(c) }
    end
  end
end

describe "a table in a message label" do
  it "has the fixtures it was measured on" do
    LabelTableSpec.names.size.should eq(53)
  end

  LabelTableSpec.names.each do |name|
    it "draws #{name} as 1.2026.8 does" do
      OracleExpected.check("render/oracle/ltable-#{name}.svg") do
        o = OracleExpected.read(LabelTableSpec::DIR / "ltable-#{name}.svg")
        s = LabelTableSpec.svg(File.read(LabelTableSpec::DIR / "ltable-#{name}.puml"))
        (SvgGeometry.difference(o, s) || SvgGeometry.size_difference(o, s)).should be_nil
        LabelTableSpec.styles(s).should eq(LabelTableSpec.styles(o))
        LabelTableSpec.strokes(s).should eq(LabelTableSpec.strokes(o))
      end
    end
  end

  # c4-h-props: the grid 2 below `Uses`' line (126.828), two rows of
  # 16.345, then the column edges, and the arrow on 165.517, 2 below it.
  it "draws c4-h-props' grid where 1.2026.8 draws it" do
    lines = SvgGeometry.elements(LabelTableSpec.svg(File.read(LabelTableSpec::DIR / "ltable-c4-h-props.puml"))).compact_map do |n|
      next unless n.name == "line"
      at = {"x1", "y1", "x2", "y2"}.map { |k| n[k].to_f.round(3) }.to_a
      at if at[1] >= 120 && at[3] <= 166
    end
    lines.should eq([
      [42.846, 165.517, 127.855, 165.517],
      [54.846, 128.828, 121.855, 128.828],
      [54.846, 145.173, 121.855, 145.173],
      [54.846, 161.517, 121.855, 161.517],
      [54.846, 128.828, 54.846, 161.517],
      [82.527, 128.828, 82.527, 161.517],
      [121.855, 128.828, 121.855, 161.517],
    ])
  end

  # Still refused, each by its own name at its line.
  {
    {"A -> B : x\\n| <size:18>a</size> | b |", "creole <size> in a table in a label", 2},
    {"A -> B : x\\n| a | b |\\n\\n| c | d |", "two tables in a label", 2},
    {"autonumber\nA -> B : x\\n| a | b |", "a table in a numbered label", 3},
    {"skinparam sequenceMessagePadding 4\nA -> B : x\\n| a | b |", "a table in a padded label", 3},
    {"A -> B : x\\n| a | b", "a table row not closed by | in a label", 2},
    {"A -> B : x\\n| a || b |", "an empty cell in a table in a label", 2},
    {"A -> B : x\\n|= **//a//** |", "creole bold italic in a table in a label", 2},
    {"A -> B : x\\n| <&star> |", "an OpenIconic icon in a table in a label", 2},
    # A link in a cell is a label's link (11 T22): what 1.2026.8 rewrites in
    # it is refused there too (burl-support-2's r05 and r08), and a row is
    # one line to its `<<…>>` pairing, across its cells (burl-support-3's
    # t04, t05; `t11`, a pair across two rows, draws).
    {"a -> b : x\\n| [[http://e.com/<U+2500>]] | b |", "a <U+…> in a link's title or drawn target in a table in a label", 2},
    {"a -> b : x\\n| [[http://e.com/<<x>>]] | b |", "a paired <<…>> on a line with a link in a table in a label", 2},
    {"a -> b : x\\n| [[http://e.com{a<<b}]] | [[http://f.com c>>]] |", "a paired <<…>> on a line with a link in a table in a label", 2},
    {"a -> b : x\\n| [[http://e.com{a<<b} c>>]] | d |", "a paired <<…>> on a line with a link in a table in a label", 2},
    {"a -> b : x\\n| [[u{a<<b} c]] | d>> |", "a paired <<…>> on a line with a link in a table in a label", 2},
    {"a -> b : x\\n| [[http://e.com/&#65;]] | b |", "a decimal &#…; in a link's drawn target in a table in a label", 2},
    {"note over A : x\\n| a | b |", "creole or an escape in a note", 2},
    {"participant \"x\\n| a | b |\" as P", "creole or an escape in a participant name", 2},
  }.each do |(body, construct, line)|
    it "refuses #{body} as #{construct}" do
      e = expect_raises(PlantUML::Render::Refused) { LabelTableSpec.svg("@startuml\n#{body}\n@enduml\n") }
      e.construct.should eq(construct)
      e.line_number.should eq(line)
    end
  end
end
