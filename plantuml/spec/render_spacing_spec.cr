require "./spec_helper"
require "../src/plantuml/render"

# Plan 318 slice 4: dividers and gaps, against the oracle's own SVG
# (PlantUML 1.2026.3 / 208af3a, recorded 2026-10-05, its
# `<?plantuml ...?>` instructions cut). Delays are refused until slice
# 2's lifeline breaks land (the oracle splits every lifeline around one).
module RenderSpacingSpec
  SOURCE = "@startuml\n!pragma teoz true\nA -> B : x\n== divider text ==\n|||\n||45||\nA -> B : y\n@enduml\n"
end

describe "slice 4's dividers and gaps, against the oracle's SVG" do
  layout = PlantUML::Render::Layout.compute(PlantUML.parse(RenderSpacingSpec::SOURCE))

  it "draws a divider and two gaps byte for byte as 1.2026.3 did (spacing-divider-gaps.svg)" do
    PlantUML::Render::Svg.render(layout).should eq(File.read(Path[__DIR__, "fixtures", "render", "spacing-divider-gaps.svg"]))
  end

  it "makes a gap 25 tall bare and N tall as written" do
    (3..4).map { |i| layout.tile?(i).not_nil!.height(layout.context).round(3) }.should eq([25.0, 45.0])
  end

  {
    "A -> B : x\n== a **b** ==" => "creole or an escape in a divider",
    "A -> B : x\n==a\\nb=="     => "a multi-line divider",
    "A -> B : x\n..."           => "a delay, until slice 2's lifeline breaks",
    "A -> B : x\n...later..."   => "a delay, until slice 2's lifeline breaks",
  }.each do |body, construct|
    it "refuses what slice 4 does not draw yet: #{construct}" do
      d = PlantUML.parse("@startuml\n#{body}\n@enduml")
      expect_raises(PlantUML::Render::Refused, construct) { PlantUML::Render::Layout.compute(d) }
    end
  end
end
