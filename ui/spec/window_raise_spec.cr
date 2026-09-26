require "./spec_helper"
require "../src/burl_ui/window_raise"

# #520, Open line 349: a `burl://note` link delivered to a running burl
# un-maximized its window. Measured on a private Xvfb under marco, 1.57.0
# and d8dbf08e alike: maximized at 1600x978, then 800x450 (the stored
# size) 0.5 s after `xdg-open`, the maximized state gone. A window at
# 1100x700 that was not maximized kept its size, and a no-link hold kept
# the maximized one for 12 s. `RestoreWindow` is GLFW's restore, which
# undoes a maximize as well as a minimize; only the second is a raise.
private def calls(minimized : Bool) : Array(Symbol)
  made = [] of Symbol
  Burl::UI::WindowRaise.raise!(minimized, -> { made << :restore; nil }, -> { made << :focus; nil })
  made
end

describe Burl::UI::WindowRaise do
  it "focuses a window that is up without restoring it, so a maximized one stays maximized" do
    calls(minimized: false).should eq([:focus])
  end

  it "restores a minimized window before focusing it, since a focused icon is still not on screen" do
    calls(minimized: true).should eq([:restore, :focus])
  end
end
