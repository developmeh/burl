require "./spec_helper"
require "../src/plantuml/render"
require "./gherkin/reader"
require "./gherkin/layout_geometry"
require "./gherkin/oracle_geometry"

# Slice 1 of plan 318: two participants and one message, laid out by
# 08's model and drawn as the oracle draws it. The acceptance test is
# 08's own @oracle scenario for T1 p02, read out of the feature file by
# its title (line numbers move when other lanes edit 08). Its steps must
# hold of the shard through both seams Paul ruled for (decision F,
# "Both"): the layout itself, and the shard's SVG read back the way the
# oracle's SVG is.
module RenderSpec
  T1_TITLE = "The oracle's canvas is the body plus two head rows plus 10 on each side"

  def self.scenario(title : String) : Gherkin::Scenario
    path = Path[__DIR__, "..", "features", "08-layout.feature"].to_s
    Gherkin.read_file(path).scenarios.find(&.title.==(title)) || raise "08-layout.feature has no scenario #{title.inspect}"
  end

  def self.source(sc : Gherkin::Scenario) : String
    sc.steps.find(&.keyword.==("Given")).not_nil!.docstring.not_nil!
  end

  # Runs every geometry Then of the scenario against `g`; returns the
  # number run, so a test can see that the steps were not all skipped.
  def self.run(sc : Gherkin::Scenario, g : GeometrySteps::Geometry) : Int32
    ran = 0
    sc.steps.each do |s|
      next unless s.keyword == "Then"
      found = GeometrySteps.matching(s.text)
      raise "no geometry step for #{s}" unless found.size == 1
      d, m = found.first
      d.body.call(g, m)
      ran += 1
    end
    ran
  end

  # Why a scenario's Thens cannot be read off any SVG, or nil.
  def self.svg_unreadable(sc : Gherkin::Scenario, d : PlantUML::Diagram) : String?
    sc.steps.each do |s|
      next unless s.keyword == "Then"
      GeometrySteps.refs_of(s.text).try &.each do |ref|
        if why = OracleGeometry.static_reason(ref, d)
          return why
        end
      end
    end
    nil
  end

  # Every @oracle scenario of 08 whose When ran the oracle as svg, whose
  # Thens are all geometry steps, and whose source slice 1 lays out.
  # Their numbers are the oracle's, recorded in the feature file, so
  # they hold of the shard without running the oracle.
  def self.slice1_oracle_scenarios : Array(Gherkin::Scenario)
    path = Path[__DIR__, "..", "features", "08-layout.feature"].to_s
    Gherkin.read_file(path).scenarios.select do |sc|
      next false unless sc.tag?("oracle") && sc.steps.any? { |s| s.text == "it is run through the oracle as svg" }
      next false unless sc.steps.select(&.keyword.==("Then")).all? { |s| GeometrySteps.matching(s.text).size == 1 }
      begin
        PlantUML::Render::Layout.compute(PlantUML.parse(source(sc)))
        true
      rescue PlantUML::Render::Refused
        false
      end
    end
  end
end

describe "08's @oracle geometry scenarios that slice 1 lays out" do
  scenarios = RenderSpec.slice1_oracle_scenarios

  # The list is computed, so a refactor that stops it matching anything
  # would pass vacuously. At 25ebcbb4 it is 7: 08's heads 10 apart,
  # three row heights, the label-width spacing, the tip, and T1 p02.
  it "finds at least the seven slice 1 covers" do
    scenarios.size.should be >= 7
  end

  scenarios.each do |sc|
    d = PlantUML.parse(RenderSpec.source(sc))
    layout = PlantUML::Render::Layout.compute(d)
    it "#{sc.title} -- holds of the layout (F2)" do
      RenderSpec.run(sc, LayoutGeometry.new(layout, d)).should be > 0
    end
    # A ref no SVG draws (a non-delay row, T43) is read off the layout
    # only: the oracle check pends it for the same reason
    # (`oracle_features.cr`, `OracleGeometry.static_reason`).
    if why = RenderSpec.svg_unreadable(sc, d)
      pending "#{sc.title} -- holds of the shard's SVG (F1): #{why}" do
      end
    else
      it "#{sc.title} -- holds of the shard's SVG (F1)" do
        svg = OracleSvg.parse(PlantUML::Render::Svg.render(layout))
        RenderSpec.run(sc, OracleGeometry.new(svg, d)).should be > 0
      end
    end
  end
end

describe PlantUML::Render::Layout do
  sc = RenderSpec.scenario(RenderSpec::T1_TITLE)
  source = RenderSpec.source(sc)
  diagram = PlantUML.parse(source)
  layout = PlantUML::Render::Layout.compute(diagram)
  svg = PlantUML::Render::Svg.render(layout)

  it "is the scenario T1 p02 is: Alice -> Bob : hello, under teoz" do
    source.should eq("@startuml\n!pragma teoz true\nAlice -> Bob : hello\n@enduml")
  end

  it "lays T1 p02 out at 117 by 138" do
    {layout.width_px, layout.height_px}.should eq({117, 138})
  end

  it "holds 08's T1 p02 steps of the layout (F2)" do
    RenderSpec.run(sc, LayoutGeometry.new(layout, diagram)).should eq(2)
  end

  it "holds 08's T1 p02 steps of the shard's SVG, read as the oracle's is (F1)" do
    RenderSpec.run(sc, OracleGeometry.new(OracleSvg.parse(svg), diagram)).should eq(2)
  end

  # The numbers T1 p02 records (08-layout.md, T1), to three decimals:
  # lifelines at 32.393 and 86.332 from 44.068 to 93.774, heads 44.786
  # and 40.18 wide, the arrow at 75.774 from 32.393 to its tip 84.332,
  # the label at 39.393.
  it "places T1 p02's lifelines, heads, arrow and label where the oracle does" do
    a, b = layout.columns
    {a.x, b.x, a.top, a.bottom}.map(&.round(3)).should eq({32.393, 86.332, 44.068, 93.774})
    {a.head.w, b.head.w, b.head.x}.map(&.round(3)).should eq({44.786, 40.18, 66.242})
    m = layout.messages.first
    {m.y, m.shaft[0], m.tip_x}.map(&.round(3)).should eq({75.774, 32.393, 84.332})
    m.label.not_nil!.x.round(3).should eq(39.393)
    m.label.not_nil!.y.round(3).should eq(69.965)
  end

  # Two of the oracle's own SVGs, recorded 2026-10-04 off PlantUML
  # 1.2026.3 / 208af3a with its two `<?plantuml ...?>` instructions cut,
  # which are the oracle naming itself. Slice 1 draws them byte for byte:
  # stronger than decision G asks (three decimals), and true of these
  # two. The second holds what T1 does not: an arrow pointing left (tip,
  # shaft and label offsets) and a dotted line.
  {
    "t1-p02.svg"          => "Alice -> Bob : hello",
    "dotted-leftward.svg" => "A <-- B : dotted back",
  }.each do |file, body|
    it "draws #{body.inspect} byte for byte as the oracle did (#{file})" do
      recorded = File.read(Path[__DIR__, "fixtures", "render", file])
      d = PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml\n")
      PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(d)).should eq(recorded)
    end
  end

  {
    "@startuml\nA -> A : self\n@enduml"              => "a self-message",
    "@startuml\nA -> B : x\nnote left : n\n@enduml"  => "a note against a message",
    "@startuml\nactor A\nA -> B\n@enduml"            => "an actor head",
    "@startuml\nA ->> B\n@enduml"                    => "an arrow head other than ->",
    "@startuml\nA -> B : x\\ny\n@enduml"             => "a multi-line label",
    "@startuml\nA -> B ++ : x\n@enduml"              => "an activation on a message",
    "@startuml\n[-> A : in\n@enduml"                 => "a found or lost message",
    "@startuml\n!pragma teoz false\nA -> B\n@enduml" => "!pragma teoz false",
    "@startuml\nA -> B : **bold**\n@enduml"          => "creole or an escape in a label",
    "@startuml\nA -> B : 中文\n@enduml"                => "text the measure cannot size",
  }.each do |src, construct|
    it "refuses what slice 1 does not draw: #{construct}" do
      expect_raises(PlantUML::Render::Refused, construct) { PlantUML::Render::Layout.compute(PlantUML.parse(src)) }
    end
  end
end

describe PlantUML::Render::Svg do
  it "prints numbers as the oracle does: four decimals, trailing zeros dropped" do
    {10.0, 44.06792, 66.24207, 0.5, 117.0}.map { |v| PlantUML::Render::Svg.num(v) }.should eq({"10", "44.0679", "66.2421", "0.5", "117"})
  end

  it "escapes as the oracle does, non-ASCII as decimal references" do
    PlantUML::Render::Svg.escape(%(a<b & "ü")).should eq("a&lt;b &amp; &quot;&#252;&quot;")
  end
end
