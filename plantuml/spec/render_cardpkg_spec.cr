require "./render_comp1a_spec"

# `card` and `package`, plan 2290 P3a (formal-spec 12 S46). Each fixture
# in `fixtures/description/cardpkg-*` is the jar's `.dot` through the shim
# and its SVG, recorded 2026-12-07 from 1.2026.10 (a00edda) with Graphviz
# 15.1.0: deployment-diagram-49 and -51 (cards in nested packages, the
# second left to right), and probes j01 to j08: two linked cards, a long
# card name with a labelled link, a card in a package, two components in
# a package, a package in a long-named package, a two-line card, cards in
# two packages linked across, and two cards alone.
module CardPkgSpec
  def self.names : Array(String)
    Dir.glob((Comp1aSpec::DIR / "cardpkg-*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort
  end
end

describe "card and package (12 S46)" do
  it "has the fixtures it was measured on" do
    CardPkgSpec.names.size.should eq(10)
  end

  CardPkgSpec.names.each do |name|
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

describe "a package line first, with no plain element after it (12 S46)" do
  it "stays off the description path, as C4's c4m_code does" do
    Comp1aSpec.refusal("left to right direction\npackage P {\nfolder f\n}").to_s.should_not contain("in a description diagram")
  end
end

describe "card and package, refused where unmeasured (12 S46)" do
  {
    {"package P {\n}\ncard a\ncard b\na --> b", "a package with no member"},
    {"package \"two\\nlines\" {\ncard a\n}\ncard b\nb --> a", "a package name of more than one line"},
    {"package P {\nport p1\ncard a\n}\ncard b\nb --> a", "a port outside a composite component"},
    {"card a <<s>>\ncard b\na --> b", "a card with a stereotype, a colour or a body"},
    {"card \"single line\"\ncard b", "a card named by a quoted label alone"},
    {"package P <<s>> {\ncard a\n}\ncard b\nb --> a", "a package with a stereotype or a colour"},
    {"skinparam componentStyle rectangle\npackage P {\ncard a\n}\ncard b\nb --> a", "a package under componentStyle rectangle"},
    {"skinparam component {\nBackgroundColor gold\n}\npackage P {\ncard a\n}\ncard b\nb --> a", "under skinparam component"},
  }.each do |(body, name)|
    it "refuses #{name} by name" do
      Comp1aSpec.refusal(body).to_s.should contain(name)
    end
  end
end
