require "./render_comp1a_spec"

# The link-style reader the class path (formal-spec 14 S6) and the
# description path (12 S41) share, `Render::LinkStyle`. Every rule both
# paths take was measured against 1.2026.10 (a00eddaf) by the probes of
# plan 2290's Q-LS1 to Q-LS6 (2026-12-07): `fixtures/description/qls-*`
# and `fixtures/class/qls-*` are those the jar draws, each a source, the
# `.dot` the jar wrote on dot's stdin through the logging shim, and its SVG,
# with Graphviz 15.1.0. The class ones are checked by class_spec's loop.
# What the two paths still take differently is each one's `Policy`, and
# that difference is measured too (14 G1).
module LinkStyleSpec
  alias LS = PlantUML::Render::LinkStyle
  RED  = PlantUML::Render::Colour.parse?("red").not_nil!
  BLUE = PlantUML::Render::Colour.parse?("blue").not_nil!

  def self.read(policy, brackets : Array(String), inline : String? = nil) : {LS::State, LS::Refusal?}
    st = LS::State.new
    {st, LS.read(brackets, inline, st, policy)}
  end

  def self.names : Array(String)
    Dir.glob((Comp1aSpec::DIR / "qls-*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort
  end
end

describe "a link's style, read alike on both paths (14 S6, 12 S41)" do
  {LinkStyleSpec::LS::CLASS, LinkStyleSpec::LS::DESCRIPTION}.each do |policy|
    path = policy.multi_colour ? "description" : "class"

    it "reads bold, dotted, hidden, thickness and an inline line and text colour (#{path})" do
      st, r = LinkStyleSpec.read(policy, ["bold,dotted", "hidden"], nil)
      r.should be_nil
      {st.width, st.dash, st.hidden?}.should eq({2.0, LinkStyleSpec::LS::DOTTED, true})
      LinkStyleSpec.read(policy, ["thickness=3"])[0].width.should eq(3.0)
      st, r = LinkStyleSpec.read(policy, [] of String, "#line:blue;line.dashed;text:red")
      r.should be_nil
      {st.colours, st.dash, st.text}.should eq({[LinkStyleSpec::BLUE], LinkStyleSpec::LS::DASHED, LinkStyleSpec::RED})
    end

    it "matches a word whatever its case, as the jar's equalsIgnoreCase (Q-LS1, #{path})" do
      LinkStyleSpec.read(policy, ["Bold"])[0].width.should eq(2.0)
      LinkStyleSpec.read(policy, ["DASHED"])[0].dash.should eq(LinkStyleSpec::LS::DASHED)
      LinkStyleSpec.read(policy, [] of String, "#Line.Bold")[0].width.should eq(2.0)
    end

    it "leaves a dash by `plain`, which the jar ignores (Q-LS2, #{path})" do
      LinkStyleSpec.read(policy, ["dashed,plain"])[0].dash.should eq(LinkStyleSpec::LS::DASHED)
    end

    it "keeps the last colour of `#a,#b` (Q-LS3, #{path})" do
      LinkStyleSpec.read(policy, ["#red,#blue"])[0].colours.should eq([LinkStyleSpec::BLUE])
    end

    it "takes a bare inline colour first only, as the jar's syntax error past it (Q-LS4, #{path})" do
      LinkStyleSpec.read(policy, [] of String, "#red;line.dashed")[0].colours.should eq([LinkStyleSpec::RED])
      LinkStyleSpec.read(policy, [] of String, "#line.dashed;red")[1].try(&.text).should eq("a link style #line.dashed;red")
    end

    it "draws a bracket's #none white, and refuses none and its kin elsewhere (Q-LS5, #{path})" do
      LinkStyleSpec.read(policy, ["#none"])[0].colours.should eq([LinkStyleSpec::LS::WHITE])
      LinkStyleSpec.read(policy, ["#transparent"])[1].try(&.text).should eq("a link color #transparent")
      LinkStyleSpec.read(policy, [] of String, "#transparent")[1].try(&.text).should eq("a link color transparent")
      LinkStyleSpec.read(policy, [] of String, "#line:none")[1].try(&.text).should eq("a link color line:none")
    end

    it "applies a bracket and then an inline style (Q-LS6, #{path})" do
      st, r = LinkStyleSpec.read(policy, ["bold,#blue"], "#red;line.dashed")
      {st.width, st.colours, st.dash, r}.should eq({2.0, [LinkStyleSpec::RED], LinkStyleSpec::LS::DASHED, nil})
    end
  end

  it "refuses a bad colour by its words" do
    LinkStyleSpec.read(LinkStyleSpec::LS::CLASS, ["#nosuch"])[1].try(&.text).should eq("a link color #nosuch")
    LinkStyleSpec.read(LinkStyleSpec::LS::DESCRIPTION, [] of String, "#text:nosuch")[1].try(&.text).should eq("a link color text:nosuch")
  end
end

describe "a link's style, as each path takes it (14 G1)" do
  it "takes `#a;#b` as one path a part on the description path, and on the class path finds it no class syntax" do
    st, r = LinkStyleSpec.read(LinkStyleSpec::LS::DESCRIPTION, ["#red;#blue"])
    {st.colours, r}.should eq({[LinkStyleSpec::RED, LinkStyleSpec::BLUE], nil})
    r = LinkStyleSpec.read(LinkStyleSpec::LS::CLASS, ["#red;#blue"])[1]
    {r.try(&.text), r.try(&.foreign)}.should eq({"a link style [#red;#blue]", true})
  end

  it "overwrites the colour of a `;` part by a `,` in it, and of no other" do
    LinkStyleSpec.read(LinkStyleSpec::LS::DESCRIPTION, ["#red,#blue;#red"])[0].colours.should eq([LinkStyleSpec::BLUE, LinkStyleSpec::RED])
    LinkStyleSpec.read(LinkStyleSpec::LS::DESCRIPTION, ["#red;#blue,#red"])[0].colours.should eq([LinkStyleSpec::RED, LinkStyleSpec::RED])
  end

  it "names `KEY1`'s other words on the class path, and finds any other word no class syntax" do
    %w(norank single node nonode).each do |w|
      r = LinkStyleSpec.read(LinkStyleSpec::LS::CLASS, [w])[1]
      {r.try(&.text), r.try(&.foreign)}.should eq({"a link style [#{w}]", false})
    end
    LinkStyleSpec.read(LinkStyleSpec::LS::CLASS, ["red"])[1].try(&.foreign).should be_true
    LinkStyleSpec.read(LinkStyleSpec::LS::DESCRIPTION, ["norank"])[1].try(&.text).should eq("a link style [norank]")
  end
end

describe "a plain link's style, measured (12 S41, plan 2290 Q-LS)" do
  it "has the fixtures it was measured on" do
    LinkStyleSpec.names.size.should eq(9)
  end

  LinkStyleSpec.names.each do |name|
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
    {"[a] --> [b] #line.dashed;red", "a link style #line.dashed;red in a description diagram"},
    {"[a] --> [b] #transparent", "a link color transparent in a description diagram"},
    {"class A\nclass B\nA --> B #line.dashed;red", "a link style #line.dashed;red in a class diagram"},
    {"class A\nclass B\nA --> B #transparent", "a link color transparent in a class diagram"},
  }.each do |(body, name)|
    it "refuses #{name} by name" do
      Comp1aSpec.refusal(body).to_s.should contain(name)
    end
  end
end
