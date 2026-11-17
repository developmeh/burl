require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# C4_Sequence's 137 rectangle, person and package skinparam keys (plan 318
# RND-1, note 512). 136 draw nothing in a sequence diagram
# (`Skin::C4_IGNORED`). The 137th, `packageBackgroundColor`, fills group
# frames, and C4 writes it `transparent`, which draws nothing
# (`Skin::PACKAGE_FILL`). `oracle/c4ign-all` sets every one at C4's own value
# on a diagram with C4's stereotyped participants, two boxes, a note and a
# legend; `oracle/c4ign-base` is the same diagram without them. 1.2026.8 draws
# the two byte for byte alike (recorded 2026-10-16, the jar at `149874a`; each
# key also alone at a contrasting value, plantuml.burl note 37).
# `oracle/c4pkg-transparent` and `oracle/c4pkg-base` are the same pair for
# `packageBackgroundColor transparent` over a group and a loop (recorded
# 2026-11-06).
module SkinC4Spec
  DIR = Path[__DIR__, "fixtures", "render", "oracle"]

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  def self.keys : Array(String)
    File.read(DIR / "c4ign-all.puml").lines.compact_map { |l| l[/\Askinparam (\S+) /, 1]? }
  end
end

describe "C4's skinparam keys that draw nothing in a sequence diagram" do
  it "accepts and ignores all 137, at C4's values as written in its expansion" do
    SkinC4Spec.keys.size.should eq(137)
    SkinC4Spec.keys.reject { |k| PlantUML::Render::Skin.ignored?(k) }.should be_empty
  end

  it "draws the diagram with all 137 set as the oracle does, and as without them" do
    o = File.read(SkinC4Spec::DIR / "c4ign-all.svg")
    s = SkinC4Spec.svg(File.read(SkinC4Spec::DIR / "c4ign-all.puml"))
    (SvgGeometry.difference(o, s) || SvgGeometry.size_difference(o, s)).should be_nil
    base = SkinC4Spec.svg(File.read(SkinC4Spec::DIR / "c4ign-base.puml"))
    SvgGeometry.paint_difference(s, base).should be_nil
  end

  # Not measured, so not ignored: the list names keys, not families.
  it "does not ignore a rectangle, person or package key C4 does not write" do
    %w(rectangleFontSize personFontName packageBorderThickness rectangle<<other>>RoundCorner).each do |k|
      PlantUML::Render::Skin.ignored?(k).should be_false
    end
  end
end

# The four keys C4's `AddElementTag("v1", ...)` writes as `skinparam
# rectangle<<v1>> { ... }` and `skinparam person<<v1>> { ... }` draw nothing,
# for a tag of any name (07 T145). `oracle/tag-ignore-block` sets all four at
# contrasting colours before the heads, and `oracle/tag-ignore-late` after
# them, over a head of each kind tagged `<<v1>>`; 1.2026.8 draws both byte for
# byte as `oracle/tag-ignore-base` (recorded 2026-11-08, the jar at
# `149874a`). The two `ctl` fixtures are the same diagram under a
# participant's and an actor's `<<v1>>` key, which the jar draws.
describe "C4's per-tag rectangle and person keys, which draw nothing in a sequence diagram" do
  %w(tag-ignore-block tag-ignore-late).each do |file|
    it "draws #{file} as the oracle does, and as without the keys" do
      o = File.read(SkinC4Spec::DIR / "#{file}.svg")
      s = SkinC4Spec.svg(File.read(SkinC4Spec::DIR / "#{file}.puml"))
      (SvgGeometry.difference(o, s) || SvgGeometry.size_difference(o, s)).should be_nil
      base = SkinC4Spec.svg(File.read(SkinC4Spec::DIR / "tag-ignore-base.puml"))
      SvgGeometry.paint_difference(s, base).should be_nil
    end
  end

  # The controls: a `<<v1>>` key that 1.2026.8 does draw, drawn the same.
  %w(tag-ignore-ctl-participant tag-ignore-ctl-actor).each do |file|
    it "draws #{file}, whose key moves the page, as the oracle does" do
      o = File.read(SkinC4Spec::DIR / "#{file}.svg")
      s = SkinC4Spec.svg(File.read(SkinC4Spec::DIR / "#{file}.puml"))
      (SvgGeometry.difference(o, s) || SvgGeometry.size_difference(o, s)).should be_nil
      base = SkinC4Spec.svg(File.read(SkinC4Spec::DIR / "tag-ignore-base.puml"))
      SvgGeometry.paint_difference(s, base).should_not be_nil
    end
  end

  it "ignores the four keys under any tag, in any spelling" do
    %w(rectangle<<v1>>StereotypeFontColor Rectangle<<V1>>FontColor rectangle<<async>>BackgroundColor
      person<<v1>>BorderColor person<<tag_2>>Stereotype_Font_Color).each do |k|
      PlantUML::Render::Skin.ignored?(k).should be_true
    end
  end

  it "ignores no other key under a tag, and none of the four untagged or under another kind" do
    %w(rectangle<<v1>>FontSize person<<v1>>RoundCorner rectangle<<v1>>BorderStyle rectangleFontColor
      personBackgroundColor participant<<v1>>FontColor actor<<v1>>BackgroundColor).each do |k|
      PlantUML::Render::Skin.ignored?(k).should be_false
    end
  end
end

describe "packageBackgroundColor, which the oracle draws as a group's fill" do
  it "draws groups with it transparent, in each spelling, as the oracle does and as without it" do
    o = File.read(SkinC4Spec::DIR / "c4pkg-transparent.svg")
    s = SkinC4Spec.svg(File.read(SkinC4Spec::DIR / "c4pkg-transparent.puml"))
    # 1.2026.8 draws each group frame twice and the shard once, so
    # `size_difference`, which pairs elements one for one, cannot run here.
    SvgGeometry.difference(o, s, drop_body_frames: true).should be_nil
    base = SkinC4Spec.svg(File.read(SkinC4Spec::DIR / "c4pkg-base.puml"))
    SvgGeometry.paint_difference(s, base).should be_nil
    # The jar's own two pictures are the same, less the embedded source.
    strip = ->(svg : String) { svg.sub(/<\?plantuml-src [^?]*\?>/, "") }
    strip.call(o).should eq(strip.call(File.read(SkinC4Spec::DIR / "c4pkg-base.svg")))
  end

  it "reads the word as Java does: one # dropped, case ignored, and nothing else" do
    %w(transparent Transparent TRANSPARENT #transparent #Transparent).each do |v|
      PlantUML::Render::Skin.package_fill_transparent?(v).should be_true
    end
    %w(##transparent "transparent" background none #FF0000 red notacolour transparent;line.dashed).each do |v|
      PlantUML::Render::Skin.package_fill_transparent?(v).should be_false
    end
  end

  # 1.2026.8 fills every group frame with any other value set before the
  # body; set after it, the jar draws nothing for it, but the refusal does
  # not depend on where the line is.
  {
    "skinparam packageBackgroundColor #FF0000\nA -> B : m\ngroup g\nB -> A : r\nend"                     => 2,
    "skinparam package_background_color red\nA -> B : m\nloop x\nB -> A : r\nend"                        => 2,
    "skinparam package {\n  BackgroundColor background\n}\nA -> B : m\nalt y\nB -> A : r\nend"           => 3,
    "skinparam packageBackgroundColor \"transparent\"\nA -> B : m"                                       => 2,
    "skinparam packageBackgroundColor notacolour\nA -> B : m"                                            => 2,
    "skinparam packageBackgroundColor #FF0000\nskinparam packageBackgroundColor transparent\nA -> B : m" => 2,
    "A -> B : m\ngroup g\nB -> A : r\nend\nskinparam packageBackgroundColor #FF0000"                     => 6,
  }.each do |body, line|
    it "refuses #{body.lines.find! { |l| l =~ /ackage|BackgroundColor/ }.strip.inspect}, naming its line" do
      e = expect_raises(PlantUML::Render::Refused, "packageBackgroundColor other than transparent (1.2026.8 fills group frames with it)") do
        SkinC4Spec.svg("@startuml\n#{body}\n@enduml\n")
      end
      e.line_number.should eq(line)
    end
  end
end
