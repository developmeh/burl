require "./render_comp1a_spec"

# Interfaces on the plain description path, plan 2290 P2b (formal-spec 12
# G9, S39, S40): `() X`, `interface X`, a `() X` link end, and a link end
# nothing declares, drawn as the circle the class path draws (14 S28), one
# piece shared by both (`Render::InterfaceCircle`). Each fixture in
# `fixtures/description/iface2-*` is a probe, the jar's `.dot` through the
# shim, and the jar's SVG, recorded 2026-12-07 from 1.2026.10 (a00edda)
# with Graphviz 15.1.0. i1, i4 and i7 are shielded.
module Iface2Spec
  def self.names : Array(String)
    Dir.glob((Comp1aSpec::DIR / "iface2-*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort
  end
end

describe "interfaces on the plain description path (12 G9, S39, S40)" do
  it "has the fixtures it was measured on" do
    Iface2Spec.names.size.should eq(7)
  end

  Iface2Spec.names.each do |name|
    it "writes #{name}'s .dot as the jar did, byte for byte" do
      Comp1aSpec.dot_text(Comp1aSpec.graph(name)).should eq(File.read(Comp1aSpec::DIR / "#{name}.dot"))
    end

    it "draws #{name} as the oracle does" do
      jar = File.read(Comp1aSpec::DIR / "#{name}.svg")
      ours = Comp1aSpec.svg(Comp1aSpec.graph(name))
      SvgGeometry.difference(jar, ours).should be_nil
      SvgGeometry.size_difference(jar, ours).should be_nil
      Comp1aSpec.paints(ours).should eq(Comp1aSpec.paints(jar))
    end
  end

  it "shields a circle with no link of length 1, and not one with" do
    shielded = PlantUML::Description::Draw.plan(Comp1aSpec.graph("iface2-i1")).nodes.select(&.shield)
    shielded.size.should eq(1)
    PlantUML::Description::Draw.plan(Comp1aSpec.graph("iface2-i3")).nodes.none?(&.shield).should be_true
  end

  it "sizes the shield from the name: its overhang either side, at least 0.5, and its height" do
    wide = PlantUML::Render::InterfaceCircle.shield(22.246, 19.0679)
    wide[0].should be_close(2.123, 1e-9)
    wide[1].should be_close(2.123, 1e-9)
    wide[2].should eq(19.0679)
    PlantUML::Render::InterfaceCircle.shield(12.754, 19.0679).should eq({0.5, 0.5, 19.0679, 19.0679})
  end

  it "hands a source whose first line is an interface to the description path when a component follows" do
    Comp1aSpec.refusal("() I\ncomponent C\nC --> I").should be_nil
    PlantUML::CLI.parsed("@startuml\n() \"Data Access\" as DA\ncomponent C\nDA - C\n@enduml\n").should be_a(PlantUML::Description::Graph)
  end

  it "leaves a source of interfaces alone to the class path" do
    PlantUML::CLI.parsed("@startuml\n() I\n() J\nI -- J\n@enduml\n").should be_a(PlantUML::ClassDiagram::Graph)
  end

  {
    {"() I <<s>>\ncomponent C\nC --> I", "not sequence-diagram syntax"},
  }.each do |(body, name)|
    it "refuses #{body.split('\n').first} by name" do
      Comp1aSpec.refusal(body).to_s.should contain(name)
    end
  end
end
