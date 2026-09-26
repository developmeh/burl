require "./spec_helper"

private class BoxPanel
  include RaylibCompose::Panel

  def name : String
    "panel.box"
  end

  def placement(view : RaylibCompose::Viewport) : RaylibCompose::Rect
    RaylibCompose::Rect.new(10, 20, view.w - 20, 30)
  end

  def draw(canvas : RaylibCompose::Canvas, rect : RaylibCompose::Rect) : Nil
    canvas.fill(rect, RaylibCompose::Role::Background)
  end

  def update(input : RaylibCompose::Input, rect : RaylibCompose::Rect) : Outcome
    input.escape_pressed ? Outcome::Dismiss : Outcome::Stay
  end
end

describe RaylibCompose::Panel do
  view = RaylibCompose::Viewport.new(200, 100)

  it "declares its box grown by one, under its own name and then the umbrella name" do
    panel = BoxPanel.new
    got = [] of Tuple(String, Tuple(Int32, Int32, Int32, Int32))
    panel.each_region(panel.placement(view)) { |n, r| got << {n, r.to_tuple} }
    got.should eq [{"panel.box", {9, 19, 182, 32}}, {"panel", {9, 19, 182, 32}}]
  end

  # ADR-0048: the overlay label and the region are one declaration, so a
  # frame cannot draw one panel and report another.
  it "reports its overlay under its region name, over its placement, not grown" do
    panel = BoxPanel.new
    panel.overlay(panel.placement(view)).should eq({"panel.box", RaylibCompose::Rect.new(10, 20, 180, 30)})
  end
end
