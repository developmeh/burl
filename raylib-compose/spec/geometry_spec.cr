require "./spec_helper"

describe RaylibCompose::Rect do
  it "grows by n on every side" do
    RaylibCompose::Rect.new(10, 20, 30, 40).grow(1).should eq RaylibCompose::Rect.new(9, 19, 32, 42)
  end

  it "contains its top-left pixel and not the pixel past its bottom-right" do
    r = RaylibCompose::Rect.new(10, 20, 30, 40)
    r.contains?(10, 20).should be_true
    r.contains?(39, 59).should be_true
    r.contains?(40, 59).should be_false
    r.contains?(39, 60).should be_false
    r.contains?(9, 20).should be_false
  end
end

describe RaylibCompose::Placement::Centred do
  it "centres a box at its maximum size when the viewport has room" do
    RaylibCompose::Placement::Centred.new(560, 380, 16).place(RaylibCompose::Viewport.new(800, 430))
      .should eq RaylibCompose::Rect.new(120, 25, 560, 380)
  end

  it "shrinks to keep the margin when the viewport is small" do
    RaylibCompose::Placement::Centred.new(560, 380, 16).place(RaylibCompose::Viewport.new(400, 300))
      .should eq RaylibCompose::Rect.new(16, 16, 368, 268)
  end

  # Integer division, as the arithmetic it was moved from: an odd spare
  # pixel goes to the right and the bottom.
  it "rounds an odd spare pixel down on the left and the top" do
    RaylibCompose::Placement::Centred.new(10, 10, 0).place(RaylibCompose::Viewport.new(21, 21))
      .should eq RaylibCompose::Rect.new(5, 5, 10, 10)
  end
end
