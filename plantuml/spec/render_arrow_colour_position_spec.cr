require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# A skinparam `ArrowColor` written between messages colours only the arrows
# after it, as 1.2026.8 draws it (plan 318, lane-puml-c4rel; 08 T200). Each
# message keeps the style as of its own line (`CommandArrow.java:401`,
# `CommandReturn.java:129`, read at 149874a), so the arrows before the key
# keep the colour written before them. Each fixture is the picture oracle's
# own SVG (`oracle/`, recorded 2026-11-07, the jar at `149874a` under the
# oracle's fonts).
module ArrowColourPositionSpec
  DIR = Path[__DIR__, "fixtures", "render", "oracle"]

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  # The shard's page for `file` against the jar's, by geometry. 1.2026.8
  # draws a group's frame twice and the shard once, so with a group in the
  # page the jar's extra frame is dropped.
  def self.difference(file : String) : String?
    o = File.read(DIR / "#{file}.svg")
    s = svg(File.read(DIR / "#{file}.puml"))
    return SvgGeometry.difference(o, s, drop_body_frames: true) if group?(file)
    # A head stroked `none` is written `stroke:none;stroke-width:1;` by the
    # shard, as `-[#transparent]->` always was, and with no width by the
    # jar; svgcmp reads the page EQ, and `size_difference` reads a width.
    return SvgGeometry.difference(o, s) if file.ends_with?("transparent")
    SvgGeometry.difference(o, s) || SvgGeometry.size_difference(o, s)
  end

  # Each drawn element's fill and stroke colour, in order, for the jar's
  # page and the shard's, with 1.2026.8's three-digit hex written out
  # (`#F00` is `#FF0000`) and case folded, as `render_box_stereo_spec`
  # reads them: `paint_difference` compares colours as written, which the
  # two spell differently. What this unit draws is colour.
  def self.paints(file : String) : {Array(String), Array(String)}
    o = File.read(DIR / "#{file}.svg")
    s = svg(File.read(DIR / "#{file}.puml"))
    jar = group?(file) ? SvgGeometry.without_body_frames(o) : SvgGeometry.elements(o)
    {jar.map { |n| paint(n) }, SvgGeometry.elements(s).map { |n| paint(n) }}
  end

  private def self.group?(file : String) : Bool
    File.read(DIR / "#{file}.puml").includes?("\nalt ")
  end

  private def self.paint(n : OracleSvg::Node) : String
    stroke = n["style"]?.try { |s| s[/stroke:([^;]+)/, 1]? } || n["stroke"]?
    "#{n.name} fill=#{hex(n["fill"]?)} stroke=#{hex(stroke)}"
  end

  private def self.hex(v : String?) : String
    return "-" unless v
    v = v.strip.upcase
    (m = /\A#([0-9A-F])([0-9A-F])([0-9A-F])\z/.match(v)) ? "##{m[1] * 2}#{m[2] * 2}#{m[3] * 2}" : v
  end
end

describe "an ArrowColor written between messages" do
  %w(
    arrowcolour-late
    arrowcolour-late-block
    arrowcolour-rewritten
    arrowcolour-late-return-and-ends
    arrowcolour-late-then-inline
    arrowcolour-late-back-to-default
    arrowcolour-late-monochrome-reverse
    arrowcolour-late-with-style-and-thickness
    arrowcolour-late-self
    arrowcolour-late-transparent
    arrowcolour-late-found-and-lost
    arrowcolour-late-parallel
    arrowcolour-late-in-group
    arrowcolour-ends-before-a-rewrite
  ).each do |file|
    it "draws #{file} as the oracle does" do
      ArrowColourPositionSpec.difference(file).should be_nil
      jar, shard = ArrowColourPositionSpec.paints(file)
      shard.should eq(jar)
    end
  end

  it "still refuses a late ArrowThickness or ArrowStyle, which it does not draw by position" do
    {"arrowThickness 2", "arrowStyle dashed"}.each do |kv|
      expect_raises(PlantUML::Render::Refused, "skinparam #{kv.split(' ').first} written after the message") do
        ArrowColourPositionSpec.svg("@startuml\nA -> B : one\nskinparam #{kv}\nA -> B : two\n@enduml\n")
      end
    end
  end

  # A qualified `arrow<<x>>Color` is a message tag now, drawn on the
  # messages written `<<x>>` after it (07 T146, `render_arrow_tag_spec`);
  # the other qualified arrow keys are not.
  it "still refuses a stereotype-qualified arrow font colour by its own name" do
    expect_raises(PlantUML::Render::Refused, "skinparam arrow<<x>>FontColor") do
      ArrowColourPositionSpec.svg("@startuml\nA -> B : one\nskinparam arrow<<x>> {\nFontColor red\n}\nA -> B : two\n@enduml\n")
    end
  end
end

describe "a skinparam block's lines" do
  # Each line of a `skinparam x { }` block counts as the source line that
  # made it. Before lane-puml-c4rel, a block from an `!include` was numbered
  # by its place in the expansion (C4's `skinparam arrow {` read as line 63
  # of a 6-line source), so notefill's rule read C4's ArrowColor as written
  # after the first `Rel`.
  it "counts a block from an !include as the !include's line" do
    d = PlantUML.parse("@startuml\n!include <C4/C4_Sequence>\nPerson(u, \"User\")\nSystem(s, \"System\")\nRel(u, s, \"Uses\")\n@enduml\n")
    arrow = d.elements.select(PlantUML::Skinparam).select { |el| el.normalized_key == "arrowcolor" }
    arrow.map(&.line_number).should eq([2])
    d.elements.select(PlantUML::Message).map(&.line_number).should eq([5])
  end

  it "counts a block written in the source by its own line, as before" do
    d = PlantUML.parse("@startuml\nA -> B : one\nskinparam sequence {\n  ArrowColor red\n}\nA -> B : two\n@enduml\n")
    d.elements.select(PlantUML::Skinparam).map(&.line_number).should eq([4])
  end
end
