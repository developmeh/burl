require "./render_comp1a_spec"

# Sources that open with an interface or a direction and go on with plain
# elements, plan 2290 P2e (formal-spec 12 G9). Each fixture in
# `fixtures/description/ifacefirst-*` is the jar's `.dot` through the shim
# and its SVG, recorded 2026-12-07 from 1.2026.10 (a00edda) with Graphviz
# 15.1.0: component-diagram-13 and -15 (an interface, then links from a
# `[x]`, under uml2 and `componentStyle rectangle`), and probes h01 to h04:
# an interface then a `[x]` link to it, a quoted interface then two links,
# interfaces under `componentStyle rectangle`, and `left to right
# direction` before `[x]` links.
module IfaceFirstSpec
  def self.names : Array(String)
    Dir.glob((Comp1aSpec::DIR / "ifacefirst-*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort
  end
end

describe "sources that open with an interface or a direction (12 G9)" do
  it "has the fixtures it was measured on" do
    IfaceFirstSpec.names.size.should eq(6)
  end

  IfaceFirstSpec.names.each do |name|
    it "hands #{name} to the description path, which draws it" do
      body = File.read(Comp1aSpec::DIR / "#{name}.puml").sub("@startuml\n", "").sub(/@enduml\n?\z/, "")
      Comp1aSpec.refusal(body).should be_nil
    end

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
