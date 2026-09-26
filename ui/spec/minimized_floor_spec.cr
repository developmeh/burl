require "./spec_helper"
require "../src/burl_ui/minimized_floor"

# #577: with `WindowAlwaysRun`, a minimized burl's loop keeps running so
# its handoff listener can answer a burl:// link. This floor is what keeps
# that from costing a visible window's idle CPU.
private def pass(minimized : Bool) : Array(Symbol)
  made = [] of Symbol
  Burl::UI::MinimizedFloor.pass(minimized,
    -> { made << :draw; nil }, -> { made << :poll; nil }, -> { made << :nap; nil })
  made
end

describe Burl::UI::MinimizedFloor do
  it "does not draw a minimized frame: it polls, then naps so the listener fiber runs" do
    pass(minimized: true).should eq([:poll, :nap])
  end

  it "draws a frame that is up, and neither polls nor naps (EndDrawing polls)" do
    pass(minimized: false).should eq([:draw])
  end

  it "naps for a quarter second, well inside the sender's 2 s ask" do
    Burl::UI::MinimizedFloor::NAP.should eq(250.milliseconds)
  end
end
