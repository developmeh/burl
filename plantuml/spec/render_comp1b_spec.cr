require "./render_comp1a_spec"

# Plain component diagrams' `$tags` and filters, plan 2290 P1b
# (formal-spec 12 G7, S34): `remove`, `hide` and `restore` by tag, by
# name, `*` and `@unlinked`. Each fixture in `fixtures/description/comp1b-*`
# is a source (component-diagram-02 and -24 to -30 from plantuml.com, and
# probes q1-q8), the jar's `.dot` through the shim, and the jar's SVG,
# recorded 2026-12-06 from 1.2026.10 (a00edda) with Graphviz 15.1.0.
module Comp1bSpec
  def self.names : Array(String)
    Dir.glob((Comp1aSpec::DIR / "comp1b-*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort
  end
end

describe "plain component diagrams' remove, hide and restore (12 G7, S34)" do
  it "has the fixtures it was measured on" do
    Comp1bSpec.names.size.should eq(17)
  end

  Comp1bSpec.names.each do |name|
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

  it "keeps a hidden element in dot and draws none of it or its links" do
    g = PlantUML::Description.parse("@startuml\ncomponent C1\ncomponent C2\nC1 -- C2\nhide C1\n@enduml\n")
    g.entities.map(&.alias).should eq(["C1", "C2"])
    g.hidden.should eq(Set{"C1"})
  end

  it "takes a removed element and its links out, wherever the remove is written" do
    g = PlantUML::Description.parse("@startuml\ncomponent C1\ncomponent C2\ncomponent C3\nremove C1\nC1 -- C2\nC2 -- C3\n@enduml\n")
    g.entities.map(&.alias).should eq(["C2", "C3"])
    g.links.map { |l| {l.from, l.to} }.should eq([{"C2", "C3"}])
  end

  it "restores what remove took, and not what hide did" do
    g = PlantUML::Description.parse("@startuml\ncomponent C1 $t\ncomponent C2 $t\ncomponent C3\nC1 -- C3\nremove $t\nhide C3\nrestore C1\nrestore C3\n@enduml\n")
    g.entities.map(&.alias).should eq(["C1", "C3"])
    g.hidden.should eq(Set{"C3"})
  end

  {
    {"component A\ncomponent B\nA --> B\nremove *", "a component diagram whose every element is removed"},
    {"component A\ncomponent B\nA --> B\nhide <<s>>", "hide in a description diagram"},
  }.each do |(body, name)|
    it "refuses #{name} by name" do
      Comp1aSpec.refusal(body).to_s.should contain(name)
    end
  end
end
