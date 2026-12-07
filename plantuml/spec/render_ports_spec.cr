require "./render_comp1a_spec"

# Ports on a composite component, plan 2290 P1d (formal-spec 12 S42):
# `port`, `portin` and `portout` in a `component C { ... }` body. Each
# fixture in `fixtures/description/ports-*` is the jar's `.dot` through the
# shim and its SVG, recorded 2026-12-07 from 1.2026.10 (a00edda) with
# Graphviz 15.1.0. p1 to p4 are component-diagram-32 to -35 (portout,
# portin, port, both); q1 to q6 are probes of the frame: a wide member,
# one port, a port name wider than 40, an output port over three members,
# ports alone, and a wide port name at the right; r1 to r3 are probes of
# a frame held at its title's width, two ports at a wide member's edge,
# and an output port written after its members (drawn among the entities,
# in source order).
module PortsSpec
  def self.names : Array(String)
    Dir.glob((Comp1aSpec::DIR / "ports-*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort
  end
end

describe "ports on a composite component (12 S42)" do
  it "has the fixtures it was measured on" do
    PortsSpec.names.size.should eq(13)
  end

  PortsSpec.names.each do |name|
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
end

describe "ports, refused where unmeasured (12 S42)" do
  {
    {"component A\nportin p1\nA --> p1", "a portin outside a composite component"},
    {"node N {\nportout p1\n}\ncomponent A\nA --> N", "a node with a stereotype, a colour or a body"},
    {"component C {\nportin p1\ncomponent c1\n}\ncomponent A\nA --> C", "a link written --> in a description diagram"},
    {"component C {\nportin p1\nportout p2\ncomponent c1\n}\np1 --> p2", "a link between two ports of one composite component"},
    # Probes u1 to u9 of 2026-12-07: a title wider than its
    # ports' frame, the frame moved by the second pass, the page wider than
    # either.
    {"component c\ncomponent AVeryLongCompositeComponentName {\nportin p1\nportin p2\n}\nc --> p1", "a composite component whose ports' frame does not settle"},
    {"component c\ncomponent AVeryLongCompositeComponentName {\nportin p1\ncomponent c1\n}\nc --> p1\np1 --> c1", "a composite component whose ports' frame does not settle"},
  }.each do |(body, name)|
    it "refuses #{name} by name" do
      Comp1aSpec.refusal(body).to_s.should contain(name)
    end
  end
end
