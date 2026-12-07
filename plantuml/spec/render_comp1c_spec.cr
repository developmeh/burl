require "./render_comp1a_spec"

# Composite components and `componentStyle`, plan 2290 P1c (formal-spec
# 12 S35, S36). Each fixture in `fixtures/description/comp1c-*` is a
# source (component-diagram-21 and -22 from plantuml.com, and probes
# r1-r5), the jar's `.dot` through the shim, and the jar's SVG, recorded
# 2026-12-06 from 1.2026.10 (a00edda) with Graphviz 15.1.0.
module Comp1cSpec
  def self.names : Array(String)
    Dir.glob((Comp1aSpec::DIR / "comp1c-*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort
  end
end

describe "composite components and componentStyle (12 S35, S36)" do
  it "has the fixtures it was measured on" do
    Comp1cSpec.names.size.should eq(7)
  end

  Comp1cSpec.names.each do |name|
    it "writes #{name}'s .dot as the jar did, byte for byte" do
      Comp1aSpec.dot_text(Comp1aSpec.graph(name)).should eq(File.read(Comp1aSpec::DIR / "#{name}.dot"))
    end

    it "draws #{name} as the oracle does" do
      jar = File.read(Comp1aSpec::DIR / "#{name}.svg")
      ours = Comp1aSpec.svg(Comp1aSpec.graph(name))
      SvgGeometry.difference(jar, ours).should be_nil
      Comp1aSpec.paints(ours).should eq(Comp1aSpec.paints(jar))
    end
  end

  it "makes an empty composite a plain component, last of its parent's and out of the grid" do
    g = PlantUML::Description.parse("@startuml\ncomponent A {\ncomponent E {\n}\n[x]\n[y]\n}\n[z]\n@enduml\n")
    g.groups.map(&.alias).should eq(["A"])
    g.entities.map(&.alias).should eq(["x", "y", "z", "E"])
    g.entities.last.flattened.should be_true
  end

  it "reads a bracketed body as the label, and empty brackets as no line" do
    g = PlantUML::Description.parse("@startuml\ncomponent A.5 [\nA.5]\ncomponent A.6 [\n]\nA.5 -- A.6\n@enduml\n")
    g.entities.map { |e| {e.alias, e.label} }.should eq([{"A.5", "A.5"}, {"A.6", ""}])
  end

  it "writes no page background under BackgroundColor transparent" do
    svg = Comp1aSpec.svg(Comp1aSpec.graph("comp1c-component-diagram-21"))
    svg.should_not contain("background:")
  end

  {
    {"skinparam componentStyle uml1\ncomponent A\ncomponent B\nA --> B", "skinparam componentStyle uml1 in a component diagram"},
    {"skinparam BackgroundColor red\ncomponent A\ncomponent B\nA --> B", "skinparam BackgroundColor red in a component diagram"},
    {"component A {\n[x]\n}\nrectangle \"R\" <<system>> as r", "a plain component beside C4 elements"},
  }.each do |(body, name)|
    it "refuses #{name} by name" do
      Comp1aSpec.refusal(body).to_s.should contain(name)
    end
  end
end
