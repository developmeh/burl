require "./spec_helper"
require "../src/burl_ui/frame_pin"

# #569 S1, ADR-0049. Crystal 1.21 runs every program on execution contexts
# with no flag at all (stdlib `concurrent.cr`: only `-Dwithout_mt`, or a
# bare `-Dpreview_mt`, opts out), so this spec binary and burl-ui share one
# runtime, and its examples run on the main fiber of the default context:
# the same place ui.cr's frame loop runs.
describe Burl::UI::FramePin do
  it "pins from the default context, and a check on the same thread passes" do
    Burl::UI::FramePin.pin!
    Burl::UI::FramePin.check!
  end

  # The positive control: without it, a check! that could never raise
  # would pass the example above just as well.
  it "raises when the check runs on another thread" do
    Burl::UI::FramePin.pin!
    outcome = Channel(String).new(1)
    elsewhere = Fiber::ExecutionContext::Isolated.new("frame-pin-probe") do
      Burl::UI::FramePin.check!
      outcome.send("passed")
    rescue ex : Burl::UI::FramePin::Unpinned
      outcome.send("raised: #{ex.message}")
    end
    elsewhere.wait
    outcome.receive.should start_with("raised: the frame resumed on a thread other than")
  end

  it "refuses to pin from a context that is not the default one" do
    outcome = Channel(String).new(1)
    elsewhere = Fiber::ExecutionContext::Isolated.new("frame-pin-refusal") do
      Burl::UI::FramePin.pin!
      outcome.send("pinned")
    rescue ex : Burl::UI::FramePin::Unpinned
      outcome.send("refused")
    end
    elsewhere.wait
    outcome.receive.should eq "refused"
    # Leave the pin where the other examples expect it: on this thread.
    Burl::UI::FramePin.pin!
  end
end

# The other half of the invariant, and a source check rather than a
# measurement: resizing the default context is what would let the frame
# migrate, and nothing at runtime can refuse a resize before it happens.
# The rule is per file, not per line, so `ctx = ...default` followed by
# `ctx.resize(n)` is caught as well: no file that names
# `ExecutionContext` may call `resize`. `layout.cr:249`'s `resize` is a
# Clay buffer, in a file that does not name it.
describe "the default execution context" do
  resize_call = /^[^#]*\.resize\b/

  it "is never resized: no ui/src file naming ExecutionContext calls resize" do
    root = File.join(__DIR__, "..", "src")
    files = Dir.glob(File.join(root, "**", "*.cr"))
    files.size.should be > 50 # the glob found the tree, not an empty directory
    offenders = files.select do |path|
      text = File.read(path)
      text.includes?("ExecutionContext") && text.lines.any?(&.matches?(resize_call))
    end
    offenders.should eq [] of String
  end

  it "has a pattern that does see a resize (positive control)" do
    "  Fiber::ExecutionContext.default.resize(4)".matches?(resize_call).should be_true
    "  ctx.resize(4)".matches?(resize_call).should be_true
    "  # a comment that says .resize(4)".matches?(resize_call).should be_false
  end
end
