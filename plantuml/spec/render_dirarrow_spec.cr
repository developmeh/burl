require "./render_comp1a_spec"

# Links first from a name nothing declares, and direction arrows on plain
# links, plan 2290 P2f (formal-spec 12 S47, S48). Each fixture in
# `fixtures/description/dirarrow-*` is the jar's `.dot` through the shim
# and its SVG, recorded 2026-12-07 from 1.2026.10 (a00edda) with Graphviz
# 15.1.0: component-diagram-04 and -10 (a bare name linked to a `[x]`),
# -11 and -12 (`-left->` and the rest, then under `left to right
# direction`), and probes: h01, h02 and h09 (bare names at either end),
# h03 and h07 (`-l->`, `-le->` and the other short forms), h04 (`-left-`,
# `.up.>`, `<-down-`), h05 (a declared component), h08 (a direction on a
# link headed at its near end), h10 (directions to a declared
# interface), h11 (any case), h12 (`-up-->`, minlen 2), h13 (`--left->`)
# and h14 (labels).
module DirArrowSpec
  def self.names : Array(String)
    Dir.glob((Comp1aSpec::DIR / "dirarrow-*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort
  end
end

describe "links from a bare name, and direction arrows (12 S47, S48)" do
  it "has the fixtures it was measured on" do
    DirArrowSpec.names.size.should eq(17)
  end

  DirArrowSpec.names.each do |name|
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

  it "leaves a link between two bare names off the description path" do
    Comp1aSpec.refusal("Foo -- Bar\n[A] --> Foo").to_s.should contain("not sequence-diagram syntax")
  end

  it "refuses a direction word the jar does not take (h15)" do
    Comp1aSpec.refusal("[A] --> x\n[A] -lef-> y").to_s.should contain("a link written -lef->")
  end

  it "refuses a direction arrow headed at both ends by name" do
    Comp1aSpec.refusal("[A] --> x\n[A] <-left-> y").to_s.should contain("a link written <-left->")
  end
end
