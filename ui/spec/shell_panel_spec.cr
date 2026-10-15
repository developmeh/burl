require "./spec_helper"
require "../src/burl_ui/shell_panel"
require "./recording_canvas"

# `ShellPanel` is the kit declaration for a panel Decorate mode froze from
# its "panels >" list that has nothing to show (plan 186 slice 9b, DM10s).
# These examples pin what the declaration owns: its name, which is its
# overlay label; its regions, grown by one for a panel as every kit
# panel's are and exact for a strip as the strip's surface declares it;
# that it draws through the host; and that its update does nothing at
# all, since a frozen panel must never act (seam A).
private class FakeShellHost
  include Burl::UI::ShellPanel::Host

  getter log = [] of String

  def decorate_shell_rect(name : String) : Tuple(Int32, Int32, Int32, Int32)
    {380, 225, 520, 330}
  end

  def draw_decorate_shell(name : String, x : Int32, y : Int32, w : Int32, h : Int32) : Nil
    @log << "draw #{name} #{x},#{y} #{w}x#{h}"
  end
end

private SHELL_VIEW  = RaylibCompose::Viewport.new(1280, 780)
private SHELL_INPUT = RaylibCompose::Input.new(escape_pressed: true, left_pressed: true, wheel: 1.0_f32, mouse_x: 400, mouse_y: 300)

private def shell_regions(panel : Burl::UI::ShellPanel) : Array({String, Int32, Int32, Int32, Int32})
  out = [] of {String, Int32, Int32, Int32, Int32}
  panel.each_region(panel.placement(SHELL_VIEW)) { |name, r| out << {name, r.x, r.y, r.w, r.h} }
  out
end

describe Burl::UI::ShellPanel do
  it "is placed at the host's rectangle and labels its overlay with its name" do
    panel = Burl::UI::ShellPanel.new(FakeShellHost.new, "panel.conflicts", false)
    rect = panel.placement(SHELL_VIEW)
    {rect.x, rect.y, rect.w, rect.h}.should eq({380, 225, 520, 330})
    panel.overlay(rect)[0].should eq "panel.conflicts"
  end

  it "declares a panel's shell grown by one, its own name first and then panel" do
    shell_regions(Burl::UI::ShellPanel.new(FakeShellHost.new, "panel.conflicts", false))
      .should eq [{"panel.conflicts", 379, 224, 522, 332}, {"panel", 379, 224, 522, 332}]
  end

  it "declares a strip's shell at its exact rectangle" do
    shell_regions(Burl::UI::ShellPanel.new(FakeShellHost.new, "panel.guidance_offer", true))
      .should eq [{"panel.guidance_offer", 380, 225, 520, 330}, {"panel", 380, 225, 520, 330}]
  end

  it "draws through the host, at its placement" do
    host = FakeShellHost.new
    panel = Burl::UI::ShellPanel.new(host, "panel.conflicts", false)
    panel.draw(RecordingCanvas.new, panel.placement(SHELL_VIEW))
    host.log.should eq ["draw panel.conflicts 380,225 520x330"]
  end

  # The frozen contract: Escape, a press and the wheel together reach the
  # host not at all, and the panel never asks to be dismissed.
  it "does nothing on update, whatever the input" do
    host = FakeShellHost.new
    panel = Burl::UI::ShellPanel.new(host, "panel.conflicts", false)
    panel.update(SHELL_INPUT, panel.placement(SHELL_VIEW)).should eq RaylibCompose::Panel::Outcome::Stay
    host.log.should be_empty
  end
end
