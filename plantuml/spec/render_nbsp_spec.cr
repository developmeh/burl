require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"
require "./oracle_expected"

# A U+00A0 at the end of a line, and what 1.2026.10 does with it (plan 1354,
# M6). 1.2026.10's `StringUtils.trin` takes U+00A0 off a string along with
# every character up to U+0020 (`isTrimmable`, upstream 0c54c010, read at
# a00eddaf), and a single-line command, a block's opener, a long comment's
# closer and a block's closer are all read through it. 1.2026.8 stopped
# at U+0020, so a label ending in U+00A0 kept it, and a line that began
# with one was a syntax error. Each fixture here is a probe's source
# (`oracle/nbsp-*.puml`) and the picture oracle's own SVG of it, recorded
# 2026-11-17 from the jar at `a00edda` with the oracle's fonts.conf.
#
# What is NOT trimmed, and the fixtures that say so: a body line of a note,
# a ref, a title block, a legend or a participant block keeps both its
# U+00A0s (`nbsp-noteml-R`, `-noteml-L`, `-refml-R`, `-titleml-R`,
# `-titleml-L`, `-legend-R`, `-legend-L`), and an inner comment is cut with
# Java's `trim`, which stops at U+0020, so a comment followed by U+00A0
# stays in the label (`nbsp-cmtend`). U+2003 is trimmable in neither
# version (`nbsp-em_msg`, and the two refusals below).
module NbspSpec
  DIR = Path[__DIR__, "fixtures", "render", "oracle"]

  def self.names : Array(String)
    Dir.glob((DIR / "nbsp-*.puml").to_s).map { |f| File.basename(f, ".puml").lchop("nbsp-") }.sort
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

describe "a U+00A0 at the end of a line, as 1.2026.10 trims it" do
  it "has the fixtures it was measured on" do
    NbspSpec.names.size.should eq(46)
  end

  NbspSpec.names.each do |name|
    it "draws #{name} as 1.2026.10 does" do
      o = File.read(NbspSpec::DIR / "nbsp-#{name}.svg")
      s = NbspSpec.svg(File.read(NbspSpec::DIR / "nbsp-#{name}.puml"))
      # A group fixture's body rect is drawn twice by 1.2026.10 and once by
      # the shard (`SvgGeometry.without_body_frames`).
      (SvgGeometry.difference(o, s, drop_body_frames: true) || SvgGeometry.size_difference(o, s, drop_body_frames: true)).should be_nil
      NbspSpec.styles(s).should eq(NbspSpec.styles(o))
    end
  end

  # What a trailing U+2003 does to a closer: nothing, so the block never
  # closes and the divider is no divider. 1.2026.10 draws the Welcome page
  # for both, as 1.2026.8 does.
  {
    "A -> B : m\n== abc ==\u2003"                  => 3,
    "A -> B : m\nnote over A\nabc\nend note\u2003" => 3,
    "A -> B : m\nref over A\nabc\nend ref\u2003"   => 3,
  }.each do |body, line|
    it "still refuses #{body.gsub("\n", " / ")}, which ends in U+2003" do
      d = PlantUML.parse("@startuml\n#{body}\n@enduml\n")
      {d.renderable?, d.unsupported.first?.try(&.line_number)}.should eq({false, line})
    end
  end
end
