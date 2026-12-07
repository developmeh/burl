require "./render_comp1a_spec"

# A node with a body, ports on it, and `file`, plan 2290 P2d (formal-spec
# 12 S45). Each fixture in `fixtures/description/nodebody-*` is the jar's
# `.dot` through the shim and its SVG, recorded 2026-12-07 from 1.2026.10
# (a00edda) with Graphviz 15.1.0: deployment-diagram-45 to -48 (port,
# portin, portout, both, on a node holding a file), and probes f01 to
# f10: a node body, a file, a file in a node body, a port and a member, a
# long file name, a node body in another, a long node name, two members,
# two files and a label, an output port with a file, and (f11) a
# composite component whose title has spaces: one text, as a node body's.
module NodeBodySpec
  def self.names : Array(String)
    Dir.glob((Comp1aSpec::DIR / "nodebody-*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort
  end
end

describe "a node with a body, its ports, and file (12 S45)" do
  it "has the fixtures it was measured on" do
    NodeBodySpec.names.size.should eq(15)
  end

  NodeBodySpec.names.each do |name|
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

describe "a source that opens with a file (12 S45)" do
  it "is handed to the description path, and drawn" do
    Comp1aSpec.refusal("file f\n[c]\nc --> f").should be_nil
  end
end

describe "node bodies and files, refused where unmeasured (12 S45)" do
  {
    {"node N {\n}\ncomponent A\ncomponent B\nA --> B", "a node body with no member"},
    {"file f <<s>>\ncomponent A\nA --> f", "a file with a stereotype, a colour or a body"},
    {"file f #red\ncomponent A\nA --> f", "a file with a stereotype, a colour or a body"},
    {"file f1 as \"File 1\"\ncomponent A\nA --> f1", "a file named alias-first"},
    {"skinparam componentStyle rectangle\nnode N {\n[x]\n}\n[c]\nc --> x", "a node body under componentStyle rectangle"},
    {"skinparam component {\nBackgroundColor gold\n}\nnode N {\n[x]\n}\n[c]\nc --> x", "a composite component under skinparam component"},
  }.each do |(body, name)|
    it "refuses #{name} by name" do
      Comp1aSpec.refusal(body).to_s.should contain(name)
    end
  end
end
