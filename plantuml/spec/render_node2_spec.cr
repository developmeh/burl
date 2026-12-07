require "./render_comp1a_spec"

# Nodes, and the `..`, `~~` and `==` links, plan 2290 P2a (formal-spec 12
# G8, S37, S38). Each fixture in `fixtures/description/node2-*` is a source
# (deployment-diagram-07 from plantuml.com, and probes n1, n2 and n4-n7),
# the jar's `.dot` through the shim, and the jar's SVG, recorded
# 2026-12-06 from 1.2026.10 (a00edda) with Graphviz 15.1.0.
module Node2Spec
  def self.names : Array(String)
    Dir.glob((Comp1aSpec::DIR / "node2-*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort
  end
end

describe "nodes and the .., ~~ and == links (12 G8, S37, S38)" do
  it "has the fixtures it was measured on" do
    Node2Spec.names.size.should eq(7)
  end

  Node2Spec.names.each do |name|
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

  {
    {"node A\nA --> bar", "a link to the undeclared bar, which 1.2026.10 draws as an interface"},
    {"node A <<s>>\nnode B\nA --> B", "a node with a stereotype, a colour or a body"},
    {"node A {\nnode B\n}\nnode C\nA --> C", "a node with a stereotype, a colour or a body"},
    {"node A\ncloud B\nA --> B", "cloud in a description diagram"},
  }.each do |(body, name)|
    it "refuses #{name} by name" do
      Comp1aSpec.refusal(body).to_s.should contain(name)
    end
  end
end
