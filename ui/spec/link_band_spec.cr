require "./spec_helper"
require "../src/burl_ui/link_band"

# Plan 285, BUG CLIPLINK: a link is recorded as the part of it a band of x
# let through. Every case is an edge of the band, from both sides, because
# the reading view reaches only the right edge in any fixture: the left
# edge needs a line scrolled sideways (burl-support's break pass).

private alias LinkCut = Burl::UI::LinkBand

describe Burl::UI::LinkBand do
  it "keeps a run wholly inside the band as it is" do
    LinkCut.clamp(110, 30, 100, 200).should eq({110, 30})
  end

  it "keeps a run that fills the band exactly" do
    LinkCut.clamp(100, 100, 100, 200).should eq({100, 100})
  end

  it "cuts a run crossing the right edge to the edge" do
    LinkCut.clamp(180, 50, 100, 200).should eq({180, 20})
  end

  it "cuts a run crossing the left edge to the edge" do
    LinkCut.clamp(80, 50, 100, 200).should eq({100, 30})
  end

  it "cuts a run wider than the band at both edges" do
    LinkCut.clamp(50, 300, 100, 200).should eq({100, 100})
  end

  it "drops a run wholly right of the band, the clipped link of a narrow window" do
    LinkCut.clamp(210, 40, 100, 200).should be_nil
  end

  it "drops a run that starts exactly at the right edge" do
    LinkCut.clamp(200, 40, 100, 200).should be_nil
  end

  it "drops a run wholly left of the band" do
    LinkCut.clamp(20, 40, 100, 200).should be_nil
  end

  it "drops a run that ends exactly at the left edge" do
    LinkCut.clamp(60, 40, 100, 200).should be_nil
  end

  it "drops a run of no width" do
    LinkCut.clamp(150, 0, 100, 200).should be_nil
  end
end
