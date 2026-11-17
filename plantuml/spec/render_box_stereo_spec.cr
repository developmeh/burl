require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"
require "./oracle_expected"

# A box's stereotype and its inline colour, and a stereotype's colours (plan
# 318 note 549, RND-3a). Each fixture is a probe's source
# (`oracle/boxst-*.puml`) and the picture oracle's own SVG of it
# (`oracle/boxst-*.svg`), recorded 2026-10-16 from the jar at `149874a` with
# the oracle's fonts.conf (plantuml.burl note 37,
# `rnd3-boxstereo-2026-10-16.tar.gz`): `s*` a stereotype's colours and their
# precedence, `u*` keys that draw nothing and a spotted stereotype, `w*`
# inline colours, `c4a` C4's own box, `n*` a stereotype with `_` or `.` on a
# participant and a box, `m*` an inline colour under `monochrome`. `lw*`
# are recorded from 1.2026.10 at `a00edda` (plan 1354 M8, 2026-11-17): which
# key wins when several apply, and how a key's `&` splits (`Skin.applying`).
module BoxStereoSpec
  DIR = Path[__DIR__, "fixtures", "render", "oracle"]

  def self.names : Array(String)
    Dir.glob((DIR / "boxst-*.puml").to_s).map { |f| File.basename(f, ".puml").lchop("boxst-") }.sort
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  # Each drawn element's fill and stroke colour, in order, with 1.2026.8's
  # three-digit hex written out (`#F00` is `#FF0000`) and case folded:
  # `difference` compares no paint, and `paint_difference` compares it as
  # written, which 1.2026.8 and the shard spell differently. What this
  # slice draws is colour, so the fixtures are compared on it.
  def self.paints(svg : String) : Array(String)
    SvgGeometry.elements(svg).map do |n|
      stroke = n["style"]?.try { |s| s[/stroke:([^;]+)/, 1]? } || n["stroke"]?
      "#{n.name} fill=#{hex(n["fill"]?)} stroke=#{hex(stroke)}"
    end
  end

  private def self.hex(v : String?) : String
    return "-" unless v
    v = v.strip.upcase
    (m = /\A#([0-9A-F])([0-9A-F])([0-9A-F])\z/.match(v)) ? "##{m[1] * 2}#{m[2] * 2}#{m[3] * 2}" : v
  end

  # Each text's weight, style, size and text, in order (`difference`
  # compares none of the first two).
  def self.styles(svg : String) : Array(String)
    SvgGeometry.elements(svg).select(&.name.==("text")).map do |n|
      "#{n["font-weight"]? || "-"}/#{n["font-style"]? || "-"}/#{n["font-size"]?}/#{n.text}"
    end
  end
end

describe "a box's stereotype and colour" do
  it "has the 50 box fixtures it was measured on" do
    BoxStereoSpec.names.size.should eq(50)
  end

  BoxStereoSpec.names.each do |name|
    it "draws #{name} as the oracle does" do
      OracleExpected.check("render/oracle/boxst-#{name}.svg") do
        o = OracleExpected.read(BoxStereoSpec::DIR / "boxst-#{name}.svg")
        s = BoxStereoSpec.svg(File.read(BoxStereoSpec::DIR / "boxst-#{name}.puml"))
        (SvgGeometry.difference(o, s) || SvgGeometry.size_difference(o, s)).should be_nil
        BoxStereoSpec.styles(s).should eq(BoxStereoSpec.styles(o))
        BoxStereoSpec.paints(s).should eq(BoxStereoSpec.paints(o))
      end
    end
  end

  # Not drawn, each by name at its line.
  {
    # An inline colour 1.2026.8 draws as a gradient, or with an alpha
    # (unmeasured), as a note's are.
    {"box \"Box\" #red-blue\nparticipant A\nend box\nA -> B : m", "a box's gradient #red-blue", 2},
    {"box \"Box\" #FF000080\nparticipant A\nend box\nA -> B : m", "a box's colour with alpha #FF000080", 2},
    # An unquoted title takes `<<st>>` as text, which 1.2026.8 draws as
    # `Title «st»` and applies no stereotype: the `«»` conversion, refused
    # as the title's markup.
    {"box Title <<st>>\nparticipant A\nend box\nA -> B : m", "creole or an escape in a box title", 2},
    {"box <<st>>\nparticipant A\nend box\nA -> B : m", "creole or an escape in a box title", 2},
  }.each do |(body, construct, line)|
    it "refuses #{body.gsub("\n", " / ")} as #{construct}" do
      e = expect_raises(PlantUML::Render::Refused, construct) { BoxStereoSpec.svg("@startuml\n#{body}\n@enduml\n") }
      e.line_number.should eq(line)
    end
  end

  # The keys that draw nothing on a box, qualified or not, are accepted
  # and ignored; a box key that does draw is not in that list.
  it "ignores the box keys 1.2026.8 draws nothing for, and only those" do
    %w(sequencebox<<st>>BorderStyle sequencebox<<st>>StereotypeFontColor sequencebox<<st>>StereotypeFontSize
      sequencebox<<st>>BorderThickness sequencebox<<st>>RoundCorner sequencebox<<st>>FontSize sequencebox<<st>>FontStyle
      sequenceBoxBorderStyle sequenceBoxBorderThickness sequenceBoxRoundCorner sequenceBoxFontSize).each do |k|
      PlantUML::Render::Skin.ignored?(k).should be_true
    end
    %w(sequencebox<<st>>BackgroundColor sequencebox<<st>>BorderColor sequencebox<<st>>FontColor
      sequenceBoxBackgroundColor sequenceBoxStereotypeFontColor sequenceBoxFontStyle).each do |k|
      PlantUML::Render::Skin.ignored?(k).should be_false
    end
    PlantUML::Render::Skin.drawn?("sequencebox<<st>>BackgroundColor").should be_true
    PlantUML::Render::Skin.drawn?("sequencebox<<st>>BorderStyle").should be_false
  end
end
