require "./spec_helper"
require "../src/burl_ui/unseen_target"

# The footer's words for a caret the view cannot show (plan 1501, K1 and
# K2), shared with TASKCARET. The App half, deciding when to say them, is
# exercised through next_action_app_spec's calendar examples and the
# next-action-matrix-* scenarios.
describe Burl::UI::UnseenTarget do
  it "names an item by its 1-based line and its words, cut to fit" do
    Burl::UI::UnseenTarget.named(6, "  call the printer ").should eq "line 7: call the printer"
    Burl::UI::UnseenTarget.named(0, "x" * 60).should eq "line 1: #{"x" * 45}..."
  end

  it "says the caller's noun, or puts a prefix such as the wrap message first" do
    Burl::UI::UnseenTarget.message("open item", 6, "a").should eq "open item on line 7: a"
    Burl::UI::UnseenTarget.message("remark", 11, "tighten this").should eq "remark on line 12: tighten this"
    Burl::UI::UnseenTarget.message("open item", 0, "a", prefix: "wrapped to the first open item").should eq "wrapped to the first open item, line 1: a"
  end
end
