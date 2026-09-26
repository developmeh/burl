require "./spec_helper"
require "../src/burl_ui/help_panel"

# `HelpPanel` is the first of burl's panels drawn through the composition
# kit (#571 slice 1), and raylib-free so it can be driven here. The render
# corpus is what proves the move left the pixels alone (every frame at 0
# by `diff-pixels.sh`); these examples pin the declaration itself -- the
# rectangle, the names, the order of the draw calls, and which input
# closes the panel -- so a change to one of them fails with its name
# rather than as a moved golden.
private class Calls < RaylibCompose::Canvas
  getter calls = [] of String

  def fill(rect : RaylibCompose::Rect, role : RaylibCompose::Role) : Nil
    @calls << "fill #{rect.to_tuple} #{role}"
  end

  def outline(name : String, rect : RaylibCompose::Rect, role : RaylibCompose::Role) : Nil
    @calls << "outline #{name} #{rect.to_tuple} #{role}"
  end

  def text(text : String, x : Int32, y : Int32, size : Int32, role : RaylibCompose::Role) : Nil
    @calls << "text #{x} #{y} #{size} #{role}"
  end
end

private def press(escape = false, left = false, wheel = 0.0_f32, x = 0, y = 0)
  RaylibCompose::Input.new(escape_pressed: escape, left_pressed: left, wheel: wheel, mouse_x: x, mouse_y: y)
end

describe Burl::UI::HelpPanel do
  # 800x450 is the harness window; its footer leaves a `content_h` of 430.
  view = RaylibCompose::Viewport.new(800, 430)
  rect = RaylibCompose::Rect.new(120, 25, 560, 380)

  it "is the 560x380 box centred over the content area" do
    Burl::UI::HelpPanel.new(16).placement(view).should eq rect
  end

  it "declares panel.help and panel, one pixel outside the box, in that order" do
    got = [] of Tuple(String, Tuple(Int32, Int32, Int32, Int32))
    Burl::UI::HelpPanel.new(16).each_region(rect) { |n, r| got << {n, r.to_tuple} }
    got.should eq [{"panel.help", {119, 24, 562, 382}}, {"panel", {119, 24, 562, 382}}]
  end

  it "reports panel.help as the overlay, over the box itself" do
    Burl::UI::HelpPanel.new(16).overlay(rect).should eq({"panel.help", rect})
  end

  it "fills, then outlines panel.help.border, then draws its lines from the padded corner" do
    canvas = Calls.new
    Burl::UI::HelpPanel.new(16).draw(canvas, rect)
    canvas.calls[0].should eq "fill {120, 25, 560, 380} Background"
    canvas.calls[1].should eq "outline panel.help.border {120, 25, 560, 380} Border"
    visible = (380 - 2 * 10) // 16
    lines = canvas.calls[2..]
    # A full panel, so every row position below is asserted: with a page
    # shorter than the panel this would check fewer rows, down to none.
    Burl::UI::HelpText::LINES.size.should be > visible
    lines.size.should eq visible
    lines.each_with_index { |call, i| call.should eq "text 130 #{35 + 16 * i} 16 Text" }
  end

  it "asks to be dismissed on Escape" do
    Burl::UI::HelpPanel.new(16).update(press(escape: true), rect).dismiss?.should be_true
  end

  it "stays open with no input" do
    Burl::UI::HelpPanel.new(16).update(press, rect).stay?.should be_true
  end

  it "swallows a press inside the box, and is dismissed by one outside it" do
    Burl::UI::HelpPanel.new(16).update(press(left: true, x: 120, y: 25), rect).stay?.should be_true
    Burl::UI::HelpPanel.new(16).update(press(left: true, x: 119, y: 25), rect).dismiss?.should be_true
  end

  it "scrolls three lines per wheel notch toward the end" do
    panel = Burl::UI::HelpPanel.new(16)
    panel.update(press(wheel: -1.0_f32), rect)
    # The fixture has to be able to fire: with 3 lines or fewer of room
    # to scroll, `{3, most}.min` would assert whatever the scroll clamped
    # to, down to 0 == 0 when the page fits. burl-ui(1) is well past
    # that, and this line is what says so if it ever is not.
    most = {Burl::UI::HelpText::LINES.size - (380 - 2 * 10) // 16, 0}.max
    most.should be > 3
    panel.scroll_offset.should eq 3
  end
end
