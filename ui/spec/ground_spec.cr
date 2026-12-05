require "./spec_helper"
require "../src/burl_ui/ground"

# Which regions take a ground and which binding paints one (plan 1857 G2,
# REVIEW 2047). How a ground is drawn is the render scenarios'.

private GROUND_ONLY = "#version 330\n// burl: for ground\nvoid main() {}\n"
private EDGES_ONLY  = "#version 330\n// burl: for edges\nvoid main() {}\n"
private BOTH        = "#version 330\n// burl: for edges, ground\nvoid main() {}\n"
private UNDECLARED  = "#version 330\nvoid main() {}\n"
private STICKER     = "#version 330\n// burl: for stickers\nvoid main() {}\n"

describe Burl::UI::Ground do
  it "takes a ground on every pane and every floating panel (2047 item 1 A)" do
    %w[tree body context footer panel panel.help panel.settings].each do |region|
      {region, Burl::UI::Ground.region?(region)}.should eq({region, true})
    end
  end

  it "takes no ground on a panel's parts or a region inside a pane" do
    %w[panel.help.border panel.identity.revoke_box divider tree.views body.author_card panel.].each do |region|
      {region, Burl::UI::Ground.region?(region)}.should eq({region, false})
    end
  end

  it "names the panel a border belongs to, and nothing else" do
    Burl::UI::Ground.panel_of_border("panel.help.border").should eq("panel.help")
    Burl::UI::Ground.panel_of_border("panel.settings.border").should eq("panel.settings")
    Burl::UI::Ground.panel_of_border("body.author_card.border").should be_nil
    Burl::UI::Ground.panel_of_border("panel.composition.outline").should be_nil
    Burl::UI::Ground.panel_of_border("panel.border").should be_nil
    Burl::UI::Ground.panel_of_border("divider").should be_nil
  end

  it "takes a pane's own binding, and a panel's or else every panel's, nearest first" do
    bindings = {"tree" => "dusk", "panel" => "all", "panel.help" => "help"}
    Burl::UI::Ground.binding_for(bindings, "tree").should eq("dusk")
    Burl::UI::Ground.binding_for(bindings, "panel.help").should eq("help")
    Burl::UI::Ground.binding_for(bindings, "panel.settings").should eq("all")
    Burl::UI::Ground.binding_for(bindings, "body").should be_nil
  end

  it "does not hand a pane the binding of `panel`" do
    Burl::UI::Ground.binding_for({"panel" => "all"}, "footer").should be_nil
  end

  # burl-coordinator's ruling, 2026-12-02: a panel's border takes a shader
  # offered for edges and its background one offered for ground.
  it "paints a ground with a ground shader or an undeclared one, never an edge or a sticker shader" do
    Burl::UI::Ground.paints?(GROUND_ONLY).should be_true
    Burl::UI::Ground.paints?(BOTH).should be_true
    Burl::UI::Ground.paints?(UNDECLARED).should be_true
    Burl::UI::Ground.paints?(EDGES_ONLY).should be_false
    Burl::UI::Ground.paints?(STICKER).should be_false
  end

  it "paints a panel's border with an edge shader or an undeclared one, never a ground-only one" do
    Burl::UI::Ground.paints_border?(EDGES_ONLY).should be_true
    Burl::UI::Ground.paints_border?(BOTH).should be_true
    Burl::UI::Ground.paints_border?(UNDECLARED).should be_true
    Burl::UI::Ground.paints_border?(GROUND_ONLY).should be_false
  end

  it "puts a panel's ground inside its 1 px border, and nowhere when nothing is inside" do
    Burl::UI::Ground.inside(360, 200, 560, 380).should eq({361, 201, 558, 378})
    Burl::UI::Ground.inside(0, 0, 2, 10).should be_nil
  end

  # Plan 1857 TEXT-ADAPT: text over a ground keeps the Text contrast
  # setting, 4.5:1 unless a person or the file says otherwise.
  it "keeps text over a ground at 4.5:1 by default, the Text contrast setting's default" do
    Burl::UI::Settings.new.ground_contrast_ratio.should eq(4.5f32)
  end
end
