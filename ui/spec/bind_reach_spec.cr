require "./spec_helper"
require "../src/burl_ui/bind_reach"
require "../src/burl_ui/edge_band"

# Plan 1857 G5: a binding's own reach. Raylib-free: the bind panel's
# slider as a value (REVIEW 2053 items 3 B and 4), and the one rule that
# decides how far a bound edge reaches. How the slider and the bands look
# is the `bind-reach-*` and `edge-reach-*` render scenarios' to say.
private alias Reach = Burl::UI::BindReach
private alias Band = Burl::UI::EdgeBand

describe Burl::UI::BindReach do
  it "opens at the shader's own reach, or at the reach the binding chose" do
    Reach.new(64).value.should eq(64)
    Reach.new(64, 32).value.should eq(32)
  end

  it "clamps to 0..96, whatever the binding or the shader says" do
    Reach.new(64, 200).value.should eq(96)
    Reach.new(64, -5).value.should eq(0)
    Reach.new(96).step(1).value.should eq(96)
    Reach.new(64, 0).step(-1).value.should eq(0)
  end

  it "steps by one for Left and Right" do
    Reach.new(64).step(1).value.should eq(65)
    Reach.new(64).step(-1).value.should eq(63)
  end

  it "is grayed at 0 for a shader with no reach line, and cannot be moved" do
    none = Reach.new(0)
    none.live?.should be_false
    none.value.should eq(0)
    none.step(1).value.should eq(0)
    none.at(48).value.should eq(0)
    Reach.new(0, 32).value.should eq(0)
    none.label.should be_nil
    Reach.hint("drift").should eq("drift sets no reach")
  end

  it "labels a live slider with its value" do
    Reach.new(64).label.should eq("64 px")
    Reach.new(64, 32).label.should eq("32 px")
  end

  it "maps the track to 0..96 for a press or a drag" do
    Reach.value_at(0, Reach::TRACK_W).should eq(0)
    Reach.value_at(Reach::TRACK_W, Reach::TRACK_W).should eq(96)
    Reach.value_at(Reach::TRACK_W // 2, Reach::TRACK_W).should eq(48)
    Reach.value_at(-30, Reach::TRACK_W).should eq(0)
    Reach.value_at(Reach::TRACK_W + 30, Reach::TRACK_W).should eq(96)
    Reach.new(64).at(Reach.value_at(50, Reach::TRACK_W)).value.should eq(24)
  end

  it "stores nothing when the value is the shader's own, so a later edit to the shader's line still applies" do
    Reach.new(64).chosen.should be_nil
    Reach.new(64).step(-1).chosen.should eq(63)
    Reach.new(64, 32).step(32).chosen.should be_nil
    Reach.new(0).chosen.should be_nil
  end
end

describe "EdgeBand.reach" do
  it "reaches the four layout edges and every floating panel's border" do
    %w[divider footer.rule context.rule context.header_rule panel.settings.border panel.help.border].each do |name|
      Band.reach(name, 64, nil).should eq(64)
    end
  end

  it "keeps any other border at its 3 px band" do
    Band.reach("body.author_card.border", 64, nil).should eq(0)
  end

  it "takes the binding's own reach over the shader's, clamped" do
    Band.reach("divider", 64, 32).should eq(32)
    Band.reach("divider", 64, 0).should eq(0)
    Band.reach("divider", 64, 500).should eq(96)
  end

  it "honors a binding's reach only for a shader that declares one" do
    Band.reach("divider", 0, 32).should eq(0)
  end

  it "names the binding an edge's reach is stored under, nearest first" do
    bindings = {"panel" => "edge-fire", "divider" => "drift"}
    Band.binding_region_for(bindings, "divider").should eq("divider")
    Band.binding_region_for(bindings, "panel.settings.border").should eq("panel")
    Band.binding_region_for(bindings.merge({"panel.settings" => "x"}), "panel.settings.border").should eq("panel.settings")
    Band.binding_region_for(bindings, "footer.rule").should be_nil
  end
end
