require "./spec_helper"
require "../src/burl_ui/window_raise"

# #520, Open line 349: a `burl://note` link delivered to a running burl
# un-maximized its window. Measured on a private Xvfb under marco, 1.57.0
# and d8dbf08e alike: maximized at 1600x978, then 800x450 (the stored
# size) 0.5 s after `xdg-open`, the maximized state gone. A window at
# 1100x700 that was not maximized kept its size, and a no-link hold kept
# the maximized one for 12 s. `RestoreWindow` is GLFW's restore, which
# undoes a maximize as well as a minimize; only the second is a raise.
#
# RAISE-SPIN (note 2346): on X11 that restore spun a core for good when
# the window was minimized under budgie-wm, Paul's window manager.
# window_raise.cr says why. The repro (note 2346) delivers a link to a
# minimized burl on a private Xvfb while root properties change, and
# reads the main thread's CPU over 3 s and WM_STATE afterwards:
#
#   build              window manager   CPU after the link   WM_STATE after
#   1.81.0             budgie-wm        300 ticks (a core)   Iconic
#   1.81.0             marco            6 ticks              Normal
#   lane-raisespin     budgie-wm        6 ticks              Normal
#   lane-raisespin     marco            6-7 ticks            Normal
#
# A window maximized and then minimized comes back still maximized
# under both, at the same size. ui/spec/realdisplay/raise-spin-gesture.sh
# is the budgie-wm arm as a case.
private def calls(minimized : Bool, x11 : Bool) : Array(Symbol)
  made = [] of Symbol
  Burl::UI::WindowRaise.raise!(minimized, -> { made << :restore; nil }, -> { made << :focus; nil }, x11: x11)
  made
end

describe Burl::UI::WindowRaise do
  it "focuses a window that is up without restoring it, so a maximized one stays maximized" do
    calls(minimized: false, x11: false).should eq([:focus])
    calls(minimized: false, x11: true).should eq([:focus])
  end

  it "restores a minimized window before focusing it on macOS and Windows, since a focused icon is still not on screen" do
    calls(minimized: true, x11: false).should eq([:restore, :focus])
  end

  it "never restores on X11, where GLFW's restore can wait forever; the focus un-minimizes it" do
    calls(minimized: true, x11: true).should eq([:focus])
  end

  it "treats this Linux build as X11" do
    {% if flag?(:linux) %}
      Burl::UI::WindowRaise::X11.should be_true
    {% end %}
  end
end
