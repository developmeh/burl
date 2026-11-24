require "./spec_helper"
require "../src/burl_ui/shader_feature"
require "../src/burl_ui/shader_inventory"
require "../src/burl_ui/edge_band"

# Plan 186 slice 13, edges. Raylib-free: the band's geometry, which names
# are edges, what the shipped drift shader declares, and the harness's
# switch for the dormant feature. What a band looks like on screen is the
# `edge-*` render scenarios' to say.
private alias Band = Burl::UI::EdgeBand
private alias Feature = Burl::UI::ShaderFeature

describe Burl::UI::EdgeBand do
  it "is 3 px wide (Paul, 2026-11-24, REVIEW 1727 Q1)" do
    Band::WIDTH.should eq(3)
  end

  describe ".edge?" do
    it "names the four kinds of edge a shader can paint" do
      Band.edge?("divider").should be_true
      Band.edge?("footer.rule").should be_true
      Band.edge?("context.rule").should be_true
      Band.edge?("panel.help.border").should be_true
      Band.edge?("panel.bind.border").should be_true
    end

    it "does not name a pane, a panel or a control" do
      Band.edge?("tree").should be_false
      Band.edge?("panel").should be_false
      Band.edge?("panel.help").should be_false
      Band.edge?("footer.menu").should be_false
      Band.edge?("").should be_false
    end
  end

  describe ".rect" do
    it "grows a 1 px vertical rule to 3 px, centered on it" do
      Band.rect(379, 0, 1, 780).should eq({378, 0, 3, 780})
    end

    it "grows a 1 px horizontal rule to 3 px, centered on it" do
      Band.rect(0, 780, 1280, 1).should eq({0, 779, 1280, 3})
    end

    it "grows the thin axis of a border's short edge the same way" do
      Band.rect(100, 200, 1, 40).should eq({99, 200, 3, 40})
      Band.rect(100, 200, 300, 1).should eq({100, 199, 300, 3})
    end

    it "leaves a rectangle that is not a thin line alone, so a band is never a fill" do
      Band.rect(10, 10, 50, 50).should eq({10, 10, 50, 50})
    end

    it "does not move the layout: the grown rect is centered, never offset" do
      x, _, w, _ = Band.rect(500, 0, 1, 10)
      (x + w // 2).should eq(500)
    end
  end

  describe "::DRIFT" do
    it "is a GLSL 330 program that reads time, so it animates" do
      Band::DRIFT.should start_with("#version 330")
      Band::DRIFT.should contain("uniform float time;")
      Band::DRIFT_NAME.should eq("drift")
    end

    it "declares the fg and bg the band is drawn between" do
      Band::DRIFT.should contain("uniform vec4 fg;")
      Band::DRIFT.should contain("uniform vec4 bg;")
      Band::DRIFT.should contain("uniform vec2 resolution;")
    end
  end
end

describe Burl::UI::ShaderFeature do
  after_each { Feature.unforce! }

  it "ships dormant: ENABLED is false and nothing is forced" do
    Feature::ENABLED.should be_false
    Feature.on?.should be_false
  end

  it "can be forced on for a spec or a render scenario, and off again" do
    Feature.force!
    Feature.on?.should be_true
    Feature.unforce!
    Feature.on?.should be_false
  end

  it "does not move ENABLED, which settings.cr reads at compile time" do
    Feature.force!
    Feature::ENABLED.should be_false
  end

  it "lets ShaderInventory.by_name answer while forced and answer nothing otherwise" do
    with_test_db do |db|
      Burl::Shaders.new(db.db).create("drift", Band::DRIFT)
      Burl::UI::ShaderInventory.by_name(db).should be_empty
      Feature.force!
      Burl::UI::ShaderInventory.by_name(db).keys.should eq(["drift"])
    end
  end
end
