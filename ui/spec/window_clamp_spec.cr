require "./spec_helper"
require "../src/burl_ui/window_clamp"

# #331's monitor clamp (#463). The render suite cannot reach it --
# `harness.sh` sets `BURL_UI_WINDOW` on every scenario, and `ui.cr` skips
# the clamp when it is present -- so this spec is its only automated
# witness. It covers the arithmetic only: that `ui.cr` calls it, and that
# the X server honours the resize, are outside it (see `WindowClamp`).
#
# The first four examples are #463's by-hand table, measured on the real
# binary on a per-case Xvfb, with the 1440x900 first-run default (#461)
# as the window.
describe Burl::UI::WindowClamp do
  it "clamps both axes on a monitor smaller in both (1024x768)" do
    Burl::UI::WindowClamp.clamp(1440, 900, 1024, 768).should eq({1024, 768})
  end

  it "clamps only the axis that does not fit (1280x1024)" do
    # The row that tells a per-axis clamp from an all-or-nothing fallback:
    # the width is clamped and the height is left at 900, not raised to
    # the monitor's 1024.
    Burl::UI::WindowClamp.clamp(1440, 900, 1280, 1024).should eq({1280, 900})
  end

  it "leaves a window that fits alone (1600x1200)" do
    Burl::UI::WindowClamp.clamp(1440, 900, 1600, 1200).should be_nil
  end

  it "lands exactly on the floor when the monitor is the minimum window (500x300)" do
    Burl::UI::WindowClamp.clamp(1440, 900, 500, 300).should eq({500, 300})
  end

  it "does not resize a window that exactly fills the monitor" do
    Burl::UI::WindowClamp.clamp(1440, 900, 1440, 900).should be_nil
  end

  it "never asks for less than the minimum window, even on a smaller monitor" do
    # The floor beats the ceiling: the clamp does not depend on a monitor
    # narrower than 500px not existing.
    Burl::UI::WindowClamp.clamp(1440, 900, 400, 200).should eq({
      Burl::UI::Settings::MIN_WINDOW_WIDTH, Burl::UI::Settings::MIN_WINDOW_HEIGHT,
    })
  end

  it "does not clamp to a monitor raylib could not identify" do
    # A zero is "unknown", not "zero pixels wide". Either axis alone.
    Burl::UI::WindowClamp.clamp(1440, 900, 0, 768).should be_nil
    Burl::UI::WindowClamp.clamp(1440, 900, 1024, 0).should be_nil
  end
end
