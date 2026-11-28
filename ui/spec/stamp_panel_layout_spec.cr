require "./spec_helper"
require "../src/burl_ui/stamp_panel"
require "../src/burl_ui/stamp_panel_layout"

alias SpL = Burl::UI::StampPanelLayout

private def centre(rect : SpL::Rect) : {Int32, Int32}
  {rect[0] + rect[2] // 2, rect[1] + rect[3] // 2}
end

describe Burl::UI::StampPanelLayout do
  it "hits each tile of the grid at its own centre" do
    6.times do |slot|
      mx, my = centre(SpL.tile(100, 50, slot))
      SpL.hit(100, 50, mx, my, 6).should eq({SpL::Target::Tile, slot})
    end
  end

  it "does not hit a tile that is not drawn, as in a short grid" do
    mx, my = centre(SpL.tile(100, 50, 5))
    SpL.hit(100, 50, mx, my, 4).should eq({SpL::Target::Inside, 0})
  end

  it "hits the two plays buttons, the size stepper and the two buttons" do
    {% for pair in [["once", "Once"], ["perpetual", "Perpetual"], ["place", "Place"], ["cancel", "Cancel"]] %}
      mx, my = centre(SpL.{{ pair[0].id }}(100, 50))
      SpL.hit(100, 50, mx, my, 6)[0].should eq(SpL::Target::{{ pair[1].id }})
    {% end %}
    [{0, SpL::Target::SizeDown, SpL::Target::SizeUp}].each do |g, down, up|
      mx, my = centre(SpL.minus(100, 50, g))
      SpL.hit(100, 50, mx, my, 6)[0].should eq(down)
      mx, my = centre(SpL.plus(100, 50, g))
      SpL.hit(100, 50, mx, my, 6)[0].should eq(up)
    end
  end

  # Plan 1857 S1d, frame pic-1-tile: the caption row under the tile's label
  # line, the panel 26 px taller, the plays row under it. The frame put the
  # panel at x 782, y 466 and the field at x 844 to 1024, y 648 to 668.
  it "puts the caption field where frame pic-1-tile drew it, and hits it" do
    SpL::H.should eq(310)
    SpL.words(782, 466).should eq({844, 648, 180, 20})
    SpL.plays_y(466).should eq(672)
    mx, my = centre(SpL.words(100, 50))
    SpL.hit(100, 50, mx, my, 6)[0].should eq(SpL::Target::Caption)
  end

  it "answers none outside the panel and inside for its empty space" do
    SpL.hit(100, 50, 99, 60, 6)[0].should eq(SpL::Target::None)
    SpL.hit(100, 50, 100 + SpL::W, 60, 6)[0].should eq(SpL::Target::None)
    SpL.hit(100, 50, 101, 51, 6)[0].should eq(SpL::Target::Inside)
  end

  it "keeps every part inside the panel's rectangle and its parts apart" do
    parts = (0...6).map { |s| SpL.tile(0, 0, s) } + [SpL.once(0, 0), SpL.perpetual(0, 0), SpL.place(0, 0), SpL.cancel(0, 0)] +
            [SpL.minus(0, 0, 0), SpL.plus(0, 0, 0), SpL.words(0, 0)]
    parts.each do |r|
      (r[0] >= 0 && r[1] >= 0 && r[0] + r[2] <= SpL::W && r[1] + r[3] <= SpL::H).should be_true
    end
    parts.combinations(2).each do |(a, b)|
      overlap = a[0] < b[0] + b[2] && b[0] < a[0] + a[2] && a[1] < b[1] + b[3] && b[1] < a[1] + a[3]
      overlap.should be_false
    end
  end
end
