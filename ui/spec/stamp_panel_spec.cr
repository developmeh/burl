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

  it "shows six tiles in two rows of three, and counts the ones below, the \"+ picture\" tile among them" do
    panel = Burl::UI::StampPanel.new(sp_choices(10))
    panel.visible.to_a.should eq([0, 1, 2, 3, 4, 5])
    # Ten stickers and the \"+ picture\" tile: five below.
    panel.more_below.should eq(5)
  end

  describe "the \"+ picture\" tile (plan 1857 S1d, frame pic-1-tile)" do
    it "comes after the last sticker, in the same grid" do
      panel = Burl::UI::StampPanel.new(sp_choices(4))
      panel.tiles.should eq(5)
      panel.add_tile.should eq(4)
      panel.add_tile?(4).should be_true
      panel.add_tile?(3).should be_false
      panel.visible.to_a.should eq([0, 1, 2, 3, 4])
    end

    # PICTURE-KEYS (frame pics-keys-a, Paul 2026-11-27): the arrow keys
    # reach it, and it is chosen like a tile, but it is not a sticker.
    it "is chosen by a step Right from the last sticker, and a step Left goes back" do
      panel = Burl::UI::StampPanel.new(sp_choices(4))
      panel.select!(3)
      panel.move!(1, 0)
      panel.selected.should eq(4)
      panel.add_tile_chosen?.should be_true
      panel.chosen.should be_nil
      panel.move!(1, 0)
      panel.selected.should eq(4)
      panel.move!(-1, 0)
      panel.selected.should eq(3)
      panel.add_tile_chosen?.should be_false
      panel.chosen.not_nil!.shader.should eq("s3")
    end

    it "is chosen by a step Down from the tile above it, and a step Up goes back" do
      panel = Burl::UI::StampPanel.new(sp_choices(6))
      panel.select!(3)
      panel.move!(0, 1)
      panel.selected.should eq(6)
      panel.add_tile_chosen?.should be_true
      panel.move!(0, -1)
      panel.selected.should eq(3)
    end

    it "is chosen by a step Down from a tile above the short last row" do
      panel = Burl::UI::StampPanel.new(sp_choices(6))
      panel.select!(5)
      panel.move!(0, 1)
      panel.selected.should eq(6)
      panel.add_tile_chosen?.should be_true
    end

    it "keeps the way of playing the last sticker set, and scrolls into view" do
      panel = Burl::UI::StampPanel.new(sp_choices(10))
      panel.select!(9)
      panel.animation.should eq("perpetual")
      panel.move!(1, 0)
      panel.add_tile_chosen?.should be_true
      panel.animation.should eq("perpetual")
      panel.scroll_row.should eq(2)
      panel.visible.should contain(10)
    end

    it "stops a choice past it on it" do
      panel = Burl::UI::StampPanel.new(sp_choices(4))
      panel.select!(9)
      panel.selected.should eq(4)
      panel.add_tile_chosen?.should be_true
    end

    it "is not chosen when the panel opens" do
      Burl::UI::StampPanel.new(sp_choices(4)).add_tile_chosen?.should be_false
    end

    it "takes an added picture before it, chosen, and moves along one (frame pic-4-still-added)" do
      panel = Burl::UI::StampPanel.new(sp_choices(4))
      picture = Burl::UI::StampPanel::Choice.new(Burl::UI::StampPanel::PICTURE, "team-offsite - your picture (38 KB)", "", "once",
        image_hash: "a" * 64)
      panel.add!(picture)
      panel.selected.should eq(4)
      panel.chosen.should eq(picture)
      panel.add_tile.should eq(5)
      panel.visible.to_a.should eq([0, 1, 2, 3, 4, 5])
    end

    it "scrolls an added picture into view" do
      panel = Burl::UI::StampPanel.new(sp_choices(7))
      panel.add!(Burl::UI::StampPanel::Choice.new(Burl::UI::StampPanel::PICTURE, "p", "", "once", image_hash: "b" * 64))
      panel.selected.should eq(7)
      panel.scroll_row.should eq(1)
    end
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

    it "lands a step down from a short last row on the last tile, the \"+ picture\" tile" do
      panel = Burl::UI::StampPanel.new(sp_choices(10))
      panel.select!(5)
      panel.move!(0, 1)
      panel.selected.should eq(8)
      # Ten stickers and "+ picture": the last row holds 9 and 10, so a step
      # down from 8 has no tile under it.
      panel.move!(0, 1)
      panel.selected.should eq(10)
      panel.move!(0, 1)
      panel.selected.should eq(10)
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
    # Only the \"+ picture\" tile.
    panel.visible.to_a.should eq([0])
    panel.add_tile?(0).should be_true
  end
end
