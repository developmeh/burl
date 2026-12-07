require "./render_comp1a_spec"

# A plain link's style, plan 2290 P2c (formal-spec 12 S41): the bracket of
# `-[...]->` (colours, `bold`, `dashed`, `dotted`, `hidden`, `plain`,
# `thickness=N`) and the inline style after a link's far end. Each fixture
# in `fixtures/description/links2-*` is the jar's `.dot` through the shim
# and its SVG, recorded 2026-12-07 from 1.2026.10 (a00edda) with Graphviz
# 15.1.0: d11 to d16 are deployment-diagram-11 to -16; h1 is a hidden link
# whose label reaches past the page, h2 a link of three colours.
module Links2Spec
  def self.names : Array(String)
    Dir.glob((Comp1aSpec::DIR / "links2-*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort
  end
end

describe "a plain link's style (12 S41)" do
  it "has the fixtures it was measured on" do
    Links2Spec.names.size.should eq(8)
  end

  Links2Spec.names.each do |name|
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

describe "a plain link's style, refused where unmeasured (12 S41)" do
  {
    {"node foo\nfoo -[#red]-> bar #blue", "an inline style on a link with a bracket"},
    {"node foo\nfoo -[norank]-> bar", "a link style [norank]"},
    {"node foo\nfoo -[red]-> bar", "a link style [red]"},
    {"node foo\nfoo -[#nocolour]-> bar", "a link colour #nocolour"},
    {"node foo\nfoo ..> bar #red", "a link written ..> with an inline style"},
    {"node foo\nfoo --> bar #red;line.wavy", "a link style #red;line.wavy"},
  }.each do |(body, name)|
    it "refuses #{name} by name" do
      Comp1aSpec.refusal(body).to_s.should contain(name)
    end
  end

  it "draws a plain link's label of several words as one text, coloured or not" do
    g = PlantUML::CLI.parsed("@startuml\nnode foo\nfoo --> bar : two words\nfoo --> baz #red;text:red : two words\n@enduml\n").as(PlantUML::Description::Graph)
    Comp1aSpec.svg(g).scan(/<text[^>]*>two words</).size.should eq(2)
  end
end
