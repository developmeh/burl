require "./spec_helper"
require "./render_provenance_spec"
require "../src/plantuml/render"

# Plan 318 slice 4: dividers, gaps and delays, against the oracle's own
# SVG (PlantUML 1.2026.3 / 208af3a, recorded 2026-10-05, its
# `<?plantuml ...?>` instructions cut). A delay breaks every lifeline
# over its height (slice 2's `Context#break_lifelines`).
module RenderSpacingSpec
  SOURCE = "@startuml\n!pragma teoz true\nA -> B : x\n== divider text ==\n|||\n||45||\nA -> B : y\n@enduml\n"

  def self.layout(body : String) : PlantUML::Render::Layout
    PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml\n"))
  end

  def self.fixture(name : String) : String
    File.read(Path[__DIR__, "fixtures", "render", name])
  end

  def self.frame(l : PlantUML::Render::Layout) : {Float64, Float64, Float64, Float64}
    f = l.groups[0][1].frame
    {f.x, f.y, f.w, f.h}.map(&.round(3))
  end
end

describe "slice 4's dividers, gaps and delays, against the oracle's SVG" do
  layout = PlantUML::Render::Layout.compute(PlantUML.parse(RenderSpacingSpec::SOURCE))

  it "draws a divider and two gaps byte for byte as 1.2026.3 did (spacing-divider-gaps.svg)" do
    RenderProvenanceSpec.beside("spacing-divider-gaps.svg", PlantUML::Render::Svg.render(layout)).should eq(RenderSpacingSpec.fixture("spacing-divider-gaps.svg"))
  end

  it "makes a gap 25 tall bare and N tall as written" do
    (3..4).map { |i| layout.tile?(i).not_nil!.height(layout.context).round(3) }.should eq([25.0, 45.0])
  end

  # Every lifeline broken over the delay: a dotted piece between two
  # titled ones.
  it "draws a delay byte for byte as 1.2026.3 did (spacing-delays.svg)" do
    l = RenderSpacingSpec.layout("participant A\nparticipant B\nparticipant C\nparticipant D\nA -> B : x\n...\nA -> B : y")
    RenderProvenanceSpec.beside("spacing-delays.svg", PlantUML::Render::Svg.render(l)).should eq(RenderSpacingSpec.fixture("spacing-delays.svg"))
  end

  # D1 (burl-ff, 2026-10-05): a delay's label is sized as written and
  # drawn without the spaces at either end, from where it would have
  # started; U+00A0 is kept, and `......` is a bare delay.
  it "trims a delay label as 1.2026.3 did (spacing-delay-trim.svg)" do
    l = RenderSpacingSpec.layout("A -> B : x\n... 5 minutes later ...\n...\u00A0nb\u00A0...\n......\nA -> B : y")
    RenderProvenanceSpec.beside("spacing-delay-trim.svg", PlantUML::Render::Svg.render(l)).should eq(RenderSpacingSpec.fixture("spacing-delay-trim.svg"))
  end

  # A label of spaces alone is drawn as U+00A0, untrimmed: 1.2026.3 has
  # three 8.58 wide at x 33.6945, one 2.86 wide at 36.5545. burl's three
  # are 8.5799, so the width is to 3 decimals and this is not a fixture.
  it "draws a delay label of spaces alone as no-break spaces" do
    svg = PlantUML::Render::Svg.render(RenderSpacingSpec.layout("A -> B : x\n...   ...\n... ...\nA -> B : y"))
    runs = svg.scan(/textLength="([\d.]+)" x="([\d.]+)" y="[\d.]+">((?:&#160;)+)</).map { |m| {m[1].to_f.round(3), m[2], m[3]} }
    runs.should eq([{8.58, "33.6945", "&#160;&#160;&#160;"}, {2.86, "36.5545", "&#160;"}])
  end

  it "makes a delay 28 tall bare and lh(11) + 28 with a label" do
    l = RenderSpacingSpec.layout("A -> B : x\n...\n...later...\nA -> B : y")
    (2..3).map { |i| l.tile?(i).not_nil!.height(l.context).round(3) }.should eq([28.0, 42.982])
  end

  # The delay's extent is its label's width centred between the first
  # and last lifelines (`DelayTile.getMinX`/`getMaxX`), none bare: the
  # canvas grows for a long label, and a group's frame takes it in.
  # Measured 2026-10-05, alike under 1.2026.3 and 1.2026.8.
  it "grows the canvas for a long delay label" do
    l = RenderSpacingSpec.layout("participant A\nparticipant B\nA -> B : x\n...a much much longer delay text here...\nA -> B : y")
    l.width_px.should eq(207)
    PlantUML::Render::Svg.render(l).should contain(%(x="10" y="109.5328"))
  end

  it "frames a delay in a group by its extent, and a bare one by the middle" do
    l = RenderSpacingSpec.layout("participant A\nparticipant B\nA -> B : x\nloop\n...a much much longer delay text here...\nend")
    RenderSpacingSpec.frame(l).should eq({13.0, 87.774, 218.757, 72.688})
    l = RenderSpacingSpec.layout("participant A\nparticipant B\nparticipant C\nparticipant D\nA -> B : x\nloop\n...\nend")
    RenderSpacingSpec.frame(l).should eq({55.238, 87.774, 89.704, 57.706})
  end

  {
    "A -> B : x\n== a **b** ==" => "creole or an escape in a divider",
    "A -> B : x\n==a\\nb=="     => "a multi-line divider",
    "A -> B : x\n...a **b**..." => "creole or an escape in a delay",
    "A -> B : x\n...\tt\t..."   => "a tab in a delay",
  }.each do |body, construct|
    it "refuses what slice 4 does not draw yet: #{construct}" do
      d = PlantUML.parse("@startuml\n#{body}\n@enduml")
      expect_raises(PlantUML::Render::Refused, construct) { PlantUML::Render::Layout.compute(d) }
    end
  end
end
