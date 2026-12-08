require "./render_comp1a_spec"

# `cloud` as a leaf and as a body, plan 2290 P4b (formal-spec 12 S50).
# Each fixture in `fixtures/description/cloud-*` is the jar's `.dot`
# through the shim and its SVG, recorded 2026-12-07 from 1.2026.10
# (a00edda) with Graphviz 15.1.0: c01 (a leaf, `cloud X` and `cloud "L"
# as a`, linked to a `[C]`), c02 (a body round a `[L]`), c03 (an
# untitled one, `cloud {`), c04 (a body over 100 by 100, whose corners
# are cut), c06 (a leaf over 176 wide, whose bubbles grow), c07 (a cloud
# leaf in a node body, and a frame leaf in a cloud body), c08 (a cloud
# linked to a folder), c09 (census deployment-diagram-22: clouds, frames,
# databases and storages nested) and c10 (census component-diagram-08:
# an untitled cloud among packages, nodes, folders and frames). A lone
# cloud (c05) is drawn without dot, which is not laid out yet.
module CloudSpec
  def self.names : Array(String)
    Dir.glob((Comp1aSpec::DIR / "cloud-*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort
  end
end

describe "cloud (12 S50)" do
  it "has the fixtures it was measured on" do
    CloudSpec.names.size.should eq(9)
  end

  CloudSpec.names.each do |name|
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

  it "leaves a body round a class on the class path, titled or not (t01, t02)" do
    Comp1aSpec.refusal("cloud f {\nclass A\n}").to_s.should contain("in a class diagram")
    Comp1aSpec.refusal("cloud {\nclass A\n}").to_s.should contain("in a class diagram")
  end

  it "hands a cloud before a sequence arrow to the description path (t03)" do
    Comp1aSpec.refusal("cloud c\nc -> d").to_s.should_not contain("sequence")
  end

  it "hands a lone cloud to the description path, as the jar does (c05)" do
    Comp1aSpec.refusal("cloud c").to_s.should contain("a description diagram of one element")
  end

  it "refuses one named by a quoted label alone by name" do
    Comp1aSpec.refusal("[X] --> c\ncloud \"Only a label\"").to_s.should contain("a cloud named by a quoted label alone")
  end

  it "refuses one with a stereotype by name" do
    Comp1aSpec.refusal("[X]\ncloud c <<net>>").to_s.should contain("a cloud with a stereotype or a color")
  end

  it "refuses an untitled storage body by name" do
    Comp1aSpec.refusal("[X]\nstorage {\n[Y]\n}").to_s.should contain("an untitled storage body")
  end

  it "refuses a body with no member by name" do
    Comp1aSpec.refusal("cloud C {\n}\n[X]").to_s.should contain("a cloud body with no member")
  end
end

describe PlantUML::Description::Cloud do
  # c01's `x1`, 45.414 by 49.068: the jar's outline, its first point and
  # its first piece, less the leaf's top-left (33.661, 223.769), to 3 places.
  it "draws c01's x1 outline from the jar's seed" do
    ps = PlantUML::Description::Cloud.outline(45.414, 49.068)
    ps.size.should eq(25)
    ps.first(4).map { |p| {p[0].round(3), p[1].round(3)} }.should eq([{8.362, 8.944}, {11.753, 0.323}, {18.657, -0.015}, {24.114, 6.842}])
  end
end
