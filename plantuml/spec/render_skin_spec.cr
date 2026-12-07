require "./render_comp1a_spec"

# A plain component's stereotypes and the component and interface
# skinparams, plan 2290 P1c2 (formal-spec 12 S44). Each fixture in
# `fixtures/description/skin-*` is the jar's `.dot` through the shim and its
# SVG, recorded 2026-12-07 from 1.2026.10 (a00edda) with Graphviz 15.1.0.
# a00 is component-diagram-19; a01 is it with no skinparam and no
# stereotype, a02 with its stereotype alone, a04 one stereotyped
# component, a05 its interface block alone. c01 to c09 are its keys one at
# a time: FontSize, FontName Courier, BorderColor, BackgroundColor,
# ArrowFontName Impact, ArrowColor, ArrowFontColor, and the interface's
# BackgroundColor and BorderColor. d02 to d07 are stereotypes: two in a
# row, on a quoted name, a long one, qualified paints and on a `[x]`. e02
# to e07 are a node under the component block, a lone ArrowColor,
# `componentFontSize`, `hide stereotype`, a Courier stereotype and
# FontSize 20 over two lines.
module SkinSpec
  def self.names : Array(String)
    Dir.glob((Comp1aSpec::DIR / "skin-*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort
  end

  # Each text's font family, where it names one other than the page's.
  def self.families(svg : String) : Array(String)
    svg.scan(/<text[^>]*>/).map { |t| t[0][/font-family="([^"]*)"/, 1]? || "-" }.reject(&.in?("-", "sans-serif"))
  end
end

describe "stereotypes and the component skinparams (12 S44)" do
  it "has the fixtures it was measured on" do
    SkinSpec.names.size.should eq(25)
  end

  SkinSpec.names.each do |name|
    it "writes #{name}'s .dot as the jar did, byte for byte" do
      Comp1aSpec.dot_text(Comp1aSpec.graph(name)).should eq(File.read(Comp1aSpec::DIR / "#{name}.dot"))
    end

    it "draws #{name} as the oracle does" do
      jar = File.read(Comp1aSpec::DIR / "#{name}.svg")
      ours = Comp1aSpec.svg(Comp1aSpec.graph(name))
      SvgGeometry.difference(jar, ours).should be_nil
      SvgGeometry.size_difference(jar, ours).should be_nil
      Comp1aSpec.paints(ours).should eq(Comp1aSpec.paints(jar))
      SkinSpec.families(ours).should eq(SkinSpec.families(jar))
    end
  end
end

describe "stereotypes and the component skinparams, refused where unmeasured (12 S44)" do
  {
    {"skinparam component {\nFontName Arial\n}\ncomponent A\ncomponent B\nA --> B", "skinparam componentFontName Arial in a component diagram"},
    {"skinparam ArrowFontName Courier\ncomponent A\ncomponent B\nA --> B : x", "skinparam ArrowFontName Courier in a component diagram"},
    {"skinparam component {\nFontColor red\n}\ncomponent A\ncomponent B\nA --> B", "skinparam componentFontColor red in a component diagram"},
    {"skinparam component {\nFontColor<<s>> red\n}\ncomponent A <<s>>\ncomponent B\nA --> B", "in a component diagram"},
    {"component A <<s>> {\ncomponent B\n}\ncomponent C\nC --> B", "a component with a stereotype, a colour or a body"},
    {"node A <<s>>\ncomponent B\nB --> A", "a node with a stereotype, a colour or a body"},
    {"skinparam component {\nBackgroundColor gold\n}\ncomponent A {\ncomponent B\n}\ncomponent C\nC --> B", "a composite component under skinparam component"},
    {"skinparam component {\nBackgroundColor<<x>> red\nBackgroundColor<<y>> blue\n}\ncomponent A <<x>> <<y>>\ncomponent B\nA --> B", "a component two of whose stereotypes a skinparam colours"},
  }.each do |(body, name)|
    it "refuses #{name} by name" do
      Comp1aSpec.refusal(body).to_s.should contain(name)
    end
  end
end
