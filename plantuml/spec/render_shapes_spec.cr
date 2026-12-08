require "./render_comp1a_spec"

# `database`, `storage`, `folder` and `frame` as leaves and as bodies, plan
# 2290 P4a (formal-spec 12 S49). Each fixture in
# `fixtures/description/shapes-*` is the jar's `.dot` through the shim and
# its SVG, recorded 2026-12-07 from 1.2026.10 (a00edda) with Graphviz
# 15.1.0: k01 to k04 (each a leaf, `x X` and `x "L" as a`, linked to a
# `[C]`), k05 to k08 (each a body round a `[L]`), k09 (a frame in a
# folder), k10 (the four leaves in a chain), k11 (a database body and a
# folder leaf in a storage body), k12 (a frame body and a database leaf
# in a package, and long names) and k13 (a link ending on the slope of a
# folder leaf's tab: the force is part of 21, 7 each side of the tab's end).
module ShapesSpec
  def self.names : Array(String)
    Dir.glob((Comp1aSpec::DIR / "shapes-*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort
  end
end

describe "database, storage, folder and frame (12 S49)" do
  it "has the fixtures it was measured on" do
    ShapesSpec.names.size.should eq(13)
  end

  ShapesSpec.names.each do |name|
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

  it "leaves a body round a class on the class path (t05 to t07)" do
    {"folder", "frame", "database"}.each do |s|
      Comp1aSpec.refusal("#{s} f {\nclass A\n}").to_s.should contain("in a class diagram")
    end
  end

  it "keeps a lone database a sequence participant (t04)" do
    Comp1aSpec.refusal("database d\nd -> e").should be_nil
  end

  it "refuses a body with no member by name" do
    Comp1aSpec.refusal("storage S {\n}\n[X]").to_s.should contain("a storage body with no member")
  end

  it "refuses one named by a quoted label alone by name" do
    Comp1aSpec.refusal("[X] --> f\nfolder \"Only a label\"").to_s.should contain("a folder named by a quoted label alone")
  end

  it "refuses a name of more than one line by name" do
    Comp1aSpec.refusal("[X]\nframe \"two\\nlines\" as f").to_s.should contain("a frame name of more than one line")
    Comp1aSpec.refusal("[X]\nstorage \"two\\nlines\" {\n[Y]\n}").to_s.should contain("a storage name of more than one line")
  end

  it "refuses one with a stereotype by name" do
    Comp1aSpec.refusal("[X]\nstorage s <<disk>>").to_s.should contain("a storage with a stereotype or a color")
  end

  it "refuses a port in a body by name" do
    Comp1aSpec.refusal("frame F {\n[X]\nport p\n}").to_s.should contain("a port outside a composite component")
  end

  it "refuses a body under componentStyle rectangle by name" do
    Comp1aSpec.refusal("skinparam componentStyle rectangle\ndatabase D {\n[X]\n}\n[Y] --> [X]").to_s.should contain("a database body under componentStyle rectangle")
  end
end
