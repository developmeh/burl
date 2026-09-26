require "./spec_helper"
require "../src/raylib-compose/thin_lines"

# `ThinLines` is the one copy of the arithmetic that both draws a 1px
# line or outline (burl's `App#draw_thin_outline`, `#draw_hrule`,
# `#draw_vrule`, and this kit's `RaylibCanvas#outline`) and records it as
# a region (`#record_thin_outline`, `#record_hrule`, `#record_vrule`,
# #250). No draw side can be specced here -- each needs raylib, and this
# binary links none -- so these examples pin the rectangles themselves. A
# change to any of them moves the ink and the recorded region together,
# and fails here first.
#
# Moved here from `ui/spec/` with the module (#571 slice 1), unchanged
# but for the namespace.
private def outline(x, y, w, h)
  rects = [] of Tuple(Int32, Int32, Int32, Int32)
  RaylibCompose::ThinLines.each_outline_rect(x, y, w, h) { |rx, ry, rw, rh| rects << {rx, ry, rw, rh} }
  rects
end

describe RaylibCompose::ThinLines do
  describe ".each_outline_rect" do
    it "is top, bottom, left, right for an ordinary box" do
      outline(10, 20, 5, 4).should eq [
        {10, 20, 5, 1},
        {10, 23, 5, 1},
        {10, 21, 1, 2},
        {14, 21, 1, 2},
      ]
    end

    it "is only the top row for a box one row high" do
      outline(10, 20, 5, 1).should eq [{10, 20, 5, 1}]
    end

    it "is the top and bottom rows, with no sides, for a box two rows high" do
      outline(10, 20, 5, 2).should eq [{10, 20, 5, 1}, {10, 21, 5, 1}]
    end

    it "gives the sides one row between the top and bottom at three rows" do
      outline(10, 20, 5, 3).should eq [
        {10, 20, 5, 1},
        {10, 22, 5, 1},
        {10, 21, 1, 1},
        {14, 21, 1, 1},
      ]
    end

    it "is nothing for a box with no width" do
      outline(10, 20, 0, 4).should be_empty
      outline(10, 20, -3, 4).should be_empty
    end

    it "is nothing for a box with no height" do
      outline(10, 20, 5, 0).should be_empty
      outline(10, 20, 5, -1).should be_empty
    end

    it "covers exactly the box's perimeter, each pixel once" do
      x, y, w, h = 3, 7, 6, 5
      covered = Hash(Tuple(Int32, Int32), Int32).new(0)
      outline(x, y, w, h).each do |(rx, ry, rw, rh)|
        rw.times { |dx| rh.times { |dy| covered[{rx + dx, ry + dy}] += 1 } }
      end
      perimeter = [] of Tuple(Int32, Int32)
      w.times { |dx| h.times { |dy| perimeter << {x + dx, y + dy} if dx == 0 || dy == 0 || dx == w - 1 || dy == h - 1 } }
      covered.keys.sort.should eq perimeter.sort
      covered.values.uniq.should eq [1]
    end
  end

  describe ".hrule_rect" do
    it "is one row at y, w wide" do
      RaylibCompose::ThinLines.hrule_rect(0, 430, 800).should eq({0, 430, 800, 1})
    end

    it "is nil with no width" do
      RaylibCompose::ThinLines.hrule_rect(0, 430, 0).should be_nil
      RaylibCompose::ThinLines.hrule_rect(0, 430, -1).should be_nil
    end
  end

  describe ".vrule_rect" do
    it "is the column to the left of x, which is where #329 pinned the rule" do
      RaylibCompose::ThinLines.vrule_rect(580, 0, 430).should eq({579, 0, 1, 430})
    end

    it "is nil with no height" do
      RaylibCompose::ThinLines.vrule_rect(580, 0, 0).should be_nil
      RaylibCompose::ThinLines.vrule_rect(580, 0, -1).should be_nil
    end
  end
end
