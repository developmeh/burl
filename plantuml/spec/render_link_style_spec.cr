require "./spec_helper"
require "../src/plantuml/cli"

# The link-style reader the class path (formal-spec 14 S6) and the
# description path (12 S41) share, `Render::LinkStyle`, read under each
# path's policy. Each switch is tested both ways. "measured" means the
# jar's behavior (1.2026.10, a00eddaf: `WithLinkType.applyOneStyle`,
# `CommandLinkElement.LINE_STYLE`); "not measured" is only what a path has
# refused so far, a question on plan 2290's backlog.
module LinkStyleSpec
  alias LS = PlantUML::Render::LinkStyle
  RED  = PlantUML::Render::Colour.parse?("red").not_nil!
  BLUE = PlantUML::Render::Colour.parse?("blue").not_nil!

  def self.read(policy, brackets : Array(String), inline : String? = nil) : {LS::State, LS::Refusal?}
    st = LS::State.new
    {st, LS.read(brackets, inline, st, policy)}
  end
end

describe "a link's style, read for both paths (14 S6, 12 S41)" do
  it "reads the words both take alike" do
    {LinkStyleSpec::LS::CLASS, LinkStyleSpec::LS::DESCRIPTION}.each do |policy|
      st, r = LinkStyleSpec.read(policy, ["bold,dotted", "hidden"], nil)
      r.should be_nil
      {st.width, st.dash, st.hidden?}.should eq({2.0, LinkStyleSpec::LS::DOTTED, true})
      st, r = LinkStyleSpec.read(policy, ["thickness=3"], nil)
      {st.width, r}.should eq({3.0, nil})
      st, r = LinkStyleSpec.read(policy, [] of String, "#line:blue;line.dashed;text:red")
      r.should be_nil
      {st.colours, st.dash, st.text}.should eq({[LinkStyleSpec::BLUE], LinkStyleSpec::LS::DASHED, LinkStyleSpec::RED})
    end
  end

  it "refuses a bad colour by its words on both paths" do
    {LinkStyleSpec::LS::CLASS, LinkStyleSpec::LS::DESCRIPTION}.each do |policy|
      LinkStyleSpec.read(policy, ["#nosuch"])[1].try(&.text).should eq("a link colour #nosuch")
      LinkStyleSpec.read(policy, [] of String, "#text:nosuch")[1].try(&.text).should eq("a link colour text:nosuch")
    end
  end

  it "matches a word whatever its case on the class path (measured) and lower case only on the description path (not measured)" do
    LinkStyleSpec.read(LinkStyleSpec::LS::CLASS, ["Bold"])[0].width.should eq(2.0)
    LinkStyleSpec.read(LinkStyleSpec::LS::DESCRIPTION, ["Bold"])[1].try(&.text).should eq("a link style [Bold]")
  end

  it "leaves a dash by `plain` on the class path (measured) and clears it on the description path (not measured)" do
    LinkStyleSpec.read(LinkStyleSpec::LS::CLASS, ["dashed,plain"])[0].dash.should eq(LinkStyleSpec::LS::DASHED)
    LinkStyleSpec.read(LinkStyleSpec::LS::DESCRIPTION, ["dashed,plain"])[0].dash.should be_nil
  end

  it "takes `#a;#b` on the description path, and on the class path finds it no class syntax (measured)" do
    st, r = LinkStyleSpec.read(LinkStyleSpec::LS::DESCRIPTION, ["#red;#blue"])
    {st.colours, r}.should eq({[LinkStyleSpec::RED, LinkStyleSpec::BLUE], nil})
    r = LinkStyleSpec.read(LinkStyleSpec::LS::CLASS, ["#red;#blue"])[1]
    {r.try(&.text), r.try(&.foreign)}.should eq({"a link style [#red;#blue]", true})
  end

  it "keeps the last of `#a,#b` on the class path and both on the description path (not measured)" do
    LinkStyleSpec.read(LinkStyleSpec::LS::CLASS, ["#red,#blue"])[0].colours.should eq([LinkStyleSpec::BLUE])
    LinkStyleSpec.read(LinkStyleSpec::LS::DESCRIPTION, ["#red,#blue"])[0].colours.should eq([LinkStyleSpec::RED, LinkStyleSpec::BLUE])
  end

  it "takes a bare inline colour in any part on the class path, and in the first only on the description path (not measured)" do
    LinkStyleSpec.read(LinkStyleSpec::LS::CLASS, [] of String, "#line.dashed;red")[0].colours.should eq([LinkStyleSpec::RED])
    LinkStyleSpec.read(LinkStyleSpec::LS::DESCRIPTION, [] of String, "#line.dashed;red")[1].try(&.text).should eq("a link style #line.dashed;red")
    LinkStyleSpec.read(LinkStyleSpec::LS::DESCRIPTION, [] of String, "#red;line.dashed")[0].colours.should eq([LinkStyleSpec::RED])
  end

  it "takes `none` on the class path and refuses it on the description path (not measured)" do
    LinkStyleSpec.read(LinkStyleSpec::LS::CLASS, ["#none"])[0].colours.should eq([PlantUML::Render::Colour::NONE])
    LinkStyleSpec.read(LinkStyleSpec::LS::DESCRIPTION, ["#none"])[1].try(&.text).should eq("a link colour #none")
  end

  it "takes a bracket and an inline style together on the class path, and refuses the pair on the description path (not measured)" do
    st, r = LinkStyleSpec.read(LinkStyleSpec::LS::CLASS, ["bold"], "#red")
    {st.width, st.colours, r}.should eq({2.0, [LinkStyleSpec::RED], nil})
    LinkStyleSpec.read(LinkStyleSpec::LS::DESCRIPTION, ["bold"], "#red")[1].try(&.text).should eq("an inline style on a link with a bracket")
  end

  it "names `KEY1`'s other words on the class path, and finds any other word no class syntax (measured)" do
    %w(norank single node nonode).each do |w|
      r = LinkStyleSpec.read(LinkStyleSpec::LS::CLASS, [w])[1]
      {r.try(&.text), r.try(&.foreign)}.should eq({"a link style [#{w}]", false})
    end
    LinkStyleSpec.read(LinkStyleSpec::LS::CLASS, ["red"])[1].try(&.foreign).should be_true
    LinkStyleSpec.read(LinkStyleSpec::LS::DESCRIPTION, ["norank"])[1].try(&.text).should eq("a link style [norank]")
  end
end
