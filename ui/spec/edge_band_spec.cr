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
      Band.edge?("context.header_rule").should be_true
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

  describe ".binding_for" do
    it "answers the edge's own binding" do
      Band.binding_for({"divider" => "drift"}, "divider").should eq("drift")
      Band.binding_for({"panel.help.border" => "drift"}, "panel.help.border").should eq("drift")
    end

    it "gives a panel's border the binding of its panel, then of `panel`" do
      Band.binding_for({"panel.help" => "a"}, "panel.help.border").should eq("a")
      Band.binding_for({"panel" => "b"}, "panel.help.border").should eq("b")
    end

    it "lets the more specific name win" do
      all = {"panel" => "general", "panel.help" => "panel-wide", "panel.help.border" => "own"}
      Band.binding_for(all, "panel.help.border").should eq("own")
      Band.binding_for(all.reject("panel.help.border"), "panel.help.border").should eq("panel-wide")
      Band.binding_for(all.reject("panel.help.border").reject("panel.help"), "panel.help.border").should eq("general")
    end

    it "does not give a panel another panel's binding, or a non-border edge a panel's" do
      Band.binding_for({"panel.settings" => "a"}, "panel.help.border").should be_nil
      Band.binding_for({"panel" => "b"}, "divider").should be_nil
      Band.binding_for({"panel" => "b"}, "context.header_rule").should be_nil
    end

    it "does not read a binding outside `panel` for a border" do
      Band.binding_for({"body" => "a", "body.author_card" => "a"}, "body.author_card.border").should be_nil
      Band.binding_for({} of String => String, "panel.help.border").should be_nil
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

  # REVIEW 1947 B: `// burl: reach N` grows the band on both sides.
  describe ".rect with reach" do
    it "is the 3 px band exactly with no reach" do
      Band.rect(379, 0, 1, 780, 0).should eq(Band.rect(379, 0, 1, 780))
      Band.rect(0, 780, 1280, 1, 0).should eq(Band.rect(0, 780, 1280, 1))
    end

    it "grows the divider and the footer rule by the reach on both sides, as burl-13 measured at 64" do
      Band.rect(379, 0, 1, 780, 64).should eq({314, 0, 131, 780})
      Band.rect(0, 780, 1280, 1, 64).should eq({0, 715, 1280, 131})
    end

    it "keeps the line at the middle of the grown band" do
      x, _, w, _ = Band.rect(500, 0, 1, 10, 40)
      (x + w // 2).should eq(500)
    end
  end

  describe ".intersect and .subtract" do
    it "intersects two rectangles, or answers nil when they only touch" do
      Band.intersect({0, 0, 10, 10}, {5, 5, 10, 10}).should eq({5, 5, 5, 5})
      Band.intersect({0, 0, 10, 10}, {10, 0, 5, 5}).should be_nil
    end

    it "cuts a band's core out of a pane's piece of it, leaving pieces that do not overlap" do
      # The divider's reach in the tree column: the core's two columns
      # inside the column are cut off its right side.
      Band.subtract({314, 0, 66, 752}, {378, 0, 3, 780}).should eq([{314, 0, 64, 752}])
      # A hole in the middle leaves four pieces that cover the rest exactly.
      pieces = Band.subtract({0, 0, 10, 10}, {4, 4, 2, 2})
      pieces.sum { |(_, _, w, h)| w * h }.should eq(100 - 4)
      pieces.each_combination(2) { |(a, b)| Band.intersect(a, b).should be_nil }
    end

    it "leaves a rectangle the hole misses whole" do
      Band.subtract({0, 0, 10, 10}, {20, 20, 2, 2}).should eq([{0, 0, 10, 10}])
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

  it "ships on: ENABLED is true, since plan 186 slice 12" do
    Feature::ENABLED.should be_true
    Feature.on?.should be_true
  end

  it "stays on when forced and unforced, because ENABLED alone holds it open" do
    Feature.force!
    Feature.on?.should be_true
    Feature.unforce!
    Feature.on?.should be_true
  end

  it "answers ShaderInventory.by_name from the file without any forcing" do
    with_test_db do |db|
      Burl::Shaders.new(db.db).create("drift", Band::DRIFT)
      Burl::UI::ShaderInventory.by_name(db).keys.should eq(["drift"])
    end
  end
end
