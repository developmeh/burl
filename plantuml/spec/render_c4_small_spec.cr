require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"
require "./oracle_expected"

# Three things every C4_Sequence expansion writes, which 1.2026.8 draws as
# below (plan 318, RND-3b B1, C and A, note 1191). Each fixture is the picture
# oracle's own SVG (`oracle/`, recorded 2026-11-07, the jar at `149874a` under
# the oracle's fonts).
#
# - Its four `sprite $x #c4#c4_context:…` declarations draw nothing
#   (07 T142).
# - Its two `<style>` blocks each colour one text, a ref's header or a
#   delay's text, and move nothing (07 T143). Where that text is missing
#   they draw nothing; where it exists they are refused.
# - `<kind>StereotypeFontSize` and `sequenceStereotypeFontSize` size a
#   head's stereotype line: the last of those and the two font-size keys
#   written before the head is declared wins (07 T144). A key written
#   later reaches only the heads declared after it (burl-support's o09
#   and o10, the `key-after-heads` and `key-between-heads` fixtures).
module C4SmallSpec
  DIR = Path[__DIR__, "fixtures", "render", "oracle"]

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  def self.source(file : String) : String
    File.read(DIR / "#{file}.puml")
  end

  # The shard's page for `file` against the jar's, by geometry. 1.2026.8
  # draws a group's frame twice and the shard once, so with a group in
  # the page the extra frames are dropped and the one-for-one size
  # comparison is skipped.
  def self.difference(file : String) : String?
    o = OracleExpected.read(DIR / "#{file}.svg")
    s = svg(source(file))
    if source(file).includes?("\nalt ")
      SvgGeometry.difference(o, s, drop_body_frames: true)
    else
      SvgGeometry.difference(o, s) || SvgGeometry.size_difference(o, s)
    end
  end

  # The jar's page less what records the source: its embedded text and
  # each element's line number.
  def self.jar(file : String) : String
    OracleExpected.read(DIR / "#{file}.svg").sub(/<\?plantuml-src [^?]*\?>/, "").gsub(/ data-source-line="\d+"/, "")
  end
end

describe "C4's sprite declarations and its two <style> blocks" do
  {
    "sprite-decl-c4"                   => "c4-decl-base",
    "sprite-decl-between-messages"     => "sprite-decl-between-messages-base",
    "style-c4"                         => "c4-decl-base",
    "style-c4-delay-block-with-ref"    => "style-c4-ref-base",
    "style-c4-header-block-with-delay" => "style-c4-delay-base",
  }.each do |file, base|
    it "draws #{file} as the oracle does, and as #{base}" do
      OracleExpected.check("render/oracle/#{file}.svg", "render/oracle/#{base}.svg") do
        C4SmallSpec.difference(file).should be_nil
        SvgGeometry.paint_difference(C4SmallSpec.svg(C4SmallSpec.source(file)), C4SmallSpec.svg(C4SmallSpec.source(base))).should be_nil
        C4SmallSpec.jar(file).should eq(C4SmallSpec.jar(base))
      end
    end
  end

  # 1.2026.8 turns the ref's header white and the delay's text #444444,
  # which burl does not draw yet.
  {
    "<style>\nreferenceHeader {\n  fontcolor white\n}\n</style>\nA -> B : x\nref over A, B : r"                                     => "a <style> referenceHeader block with a ref",
    "<style>\nsequenceDiagram {\n  delay {\n    FontColor #444444\n  }\n}\n</style>\nA -> B : x\n...5 minutes later...\nB -> A : y" => "a <style> delay block with a delay's text",
  }.each do |body, refusal|
    it "refuses #{refusal}" do
      expect_raises(PlantUML::Render::Refused, refusal) { C4SmallSpec.svg("@startuml\n#{body}\n@enduml\n") }
    end
  end

  # Any other block, and C4's spelt otherwise, is read into the diagram's
  # style sheet (plan 1354 S12c), and a reference header's FontColor is
  # refused when the page is drawn, since nothing draws it.
  it "still refuses any other <style> block, and C4's spelt otherwise" do
    ["<style>\nreferenceHeader {\n  fontcolor red\n}\n</style>",
     "<style>\nreferenceheader {\n  fontcolor white\n}\n</style>",
     "<style>\nreferenceHeader {\n  fontcolor white\n}\n<style>"].each do |block|
      src = "@startuml\n#{block}\nA -> B : x\n@enduml\n"
      PlantUML.parse(src).unsupported.should be_empty
      expect_raises(PlantUML::Render::Refused, "a <style> FontColor on a reference header in a sequence diagram") { C4SmallSpec.svg(src) }
    end
  end

  # A use in a participant's name draws (11 S15, render_c4_sprite_spec);
  # one in a label is still refused.
  it "still refuses a sprite C4 does not declare, and a sprite's use in a label" do
    PlantUML.parse("@startuml\nsprite $p #c4#c4_context:nosuch\nA -> B : x\n@enduml\n").unsupported.map(&.construct).should eq(["sprite"])
    expect_raises(PlantUML::Render::Refused, "a C4 sprite in a label") do
      C4SmallSpec.svg("@startuml\nsprite $person #c4#c4_context:person\nparticipant P\nP -> B : <$person>\n@enduml\n")
    end
  end
end

describe "a head's stereotype font size" do
  %w(
    stereo-size-participant
    stereo-size-sequence
    stereo-size-sequence-then-kind
    stereo-size-kind-then-sequence
    stereo-size-block-then-sequence
    stereo-size-then-font-size
    stereo-size-after-default-font-size
    stereo-size-c4-kinds
    stereo-size-hidden
    stereo-size-sequence-boundary
    stereo-size-key-after-heads
    stereo-size-key-between-heads
    stereo-size-create-then-key
    stereo-size-sequence-then-kind-between-heads
  ).each do |file|
    it "draws #{file} as the oracle does" do
      C4SmallSpec.difference(file).should be_nil
    end
  end

  # 1.2026.8 reads `12.5` as 125, `-3` as 3, `0` as 0 and `x` as nothing,
  # and a `<<stereotype>>`-qualified key is unmeasured here.
  %w(12.5 -3 0 x).each do |v|
    it "refuses participantStereotypeFontSize #{v} by name" do
      expect_raises(PlantUML::Render::Refused, "skinparam participantStereotypeFontSize #{v}") do
        C4SmallSpec.svg("@startuml\nskinparam participantStereotypeFontSize #{v}\nparticipant P <<s>>\nP -> B : x\n@enduml\n")
      end
    end
  end

  it "refuses a stereotype-qualified participantStereotypeFontSize" do
    expect_raises(PlantUML::Render::Refused, "participantStereotypeFontSize<<container>>") do
      C4SmallSpec.svg("@startuml\nskinparam participantStereotypeFontSize<<container>> 9\nparticipant P <<container>>\nP -> B : x\n@enduml\n")
    end
  end
end
