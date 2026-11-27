require "./spec_helper"
require "../src/burl_ui/stamp_panel"

private def sp_choices(n : Int32) : Array(Burl::UI::StampPanel::Choice)
  (0...n).map do |i|
    Burl::UI::StampPanel::Choice.new("s#{i}", "sticker #{i}", "caption #{i}", i.odd? ? "perpetual" : "once")
  end
end

describe Burl::UI::StampPanel do
  it "starts on the first sticker with its own way of playing, at size 2" do
    panel = Burl::UI::StampPanel.new(sp_choices(10))
    panel.chosen.not_nil!.shader.should eq("s0")
    panel.animation.should eq("once")
    panel.size_cells.should eq(2)
  end

  it "shows six tiles in two rows of three, and counts the ones below" do
    panel = Burl::UI::StampPanel.new(sp_choices(10))
    panel.visible.to_a.should eq([0, 1, 2, 3, 4, 5])
    panel.more_below.should eq(4)
  end

  it "scrolls the chosen tile into view in either direction" do
    panel = Burl::UI::StampPanel.new(sp_choices(10))
    panel.select!(7)
    panel.scroll_row.should eq(1)
    panel.visible.to_a.should eq([3, 4, 5, 6, 7, 8])
    panel.select!(9)
    panel.scroll_row.should eq(2)
    panel.more_below.should eq(0)
    panel.select!(1)
    panel.scroll_row.should eq(0)
  end

  it "takes the chosen sticker's way of playing, and keeps a person's change until the next choice" do
    panel = Burl::UI::StampPanel.new(sp_choices(4))
    panel.select!(1)
    panel.animation.should eq("perpetual")
    panel.animation = "once"
    panel.animation.should eq("once")
    panel.animation = "twice"
    panel.animation.should eq("once")
    panel.select!(1)
    panel.animation.should eq("once")
    panel.select!(3)
    panel.animation.should eq("perpetual")
  end

  describe "#move!" do
    it "steps across and down the grid and stops at the ends" do
      panel = Burl::UI::StampPanel.new(sp_choices(10))
      panel.move!(1, 0)
      panel.selected.should eq(1)
      panel.move!(0, 1)
      panel.selected.should eq(4)
      panel.move!(-1, 0)
      panel.selected.should eq(3)
      panel.move!(0, -1)
      panel.selected.should eq(0)
      panel.move!(-1, 0)
      panel.selected.should eq(0)
    end

    it "lands a step down from a short last row on the last tile" do
      panel = Burl::UI::StampPanel.new(sp_choices(10))
      panel.select!(5)
      panel.move!(0, 1)
      panel.selected.should eq(8)
      panel.move!(0, 1)
      panel.selected.should eq(9)
      panel.move!(0, 1)
      panel.selected.should eq(9)
    end
  end

  it "scrolls with the wheel without moving the choice, within the rows there are" do
    panel = Burl::UI::StampPanel.new(sp_choices(10))
    panel.scroll!(5)
    panel.scroll_row.should eq(2)
    panel.selected.should eq(0)
    panel.scroll!(-9)
    panel.scroll_row.should eq(0)
  end

  it "keeps the size within its limits" do
    panel = Burl::UI::StampPanel.new(sp_choices(3))
    panel.nudge_size!(-5)
    panel.size_cells.should eq(1)
    panel.nudge_size!(50)
    panel.size_cells.should eq(Burl::UI::StampPanel::SIZE_MAX)
  end

  it "has nothing to choose when no sticker is offered, and does not fail" do
    panel = Burl::UI::StampPanel.new([] of Burl::UI::StampPanel::Choice)
    panel.empty?.should be_true
    panel.chosen.should be_nil
    panel.move!(1, 1)
    panel.select!(3)
    panel.more_below.should eq(0)
    panel.visible.to_a.should be_empty
  end
end
