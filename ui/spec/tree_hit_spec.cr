require "./spec_helper"
require "../src/burl_ui/tree_hit"

# The tree row's marker hit-test width, specced by number rather than
# only photographed -- see `Burl::UI::TreeHit`'s own comment for why the
# old inline formula in `App#handle_tree_click` undershot so badly, and
# HANDOFF.md/#208 for how the depth-0 boundary below was checked against
# a real drawn frame rather than trusted.
describe Burl::UI::TreeHit do
  describe ".marker_column_width" do
    # `App`'s real constants today (`TEXT_X = 10`, `DEPTH_INDENT_PX =
    # 16`), passed explicitly rather than hardcoded a second time inside
    # this file -- if either ever changes, this spec's numbers change
    # with it instead of silently testing stale ones.
    text_x         = 10
    depth_indent   = 16

    it "widens the depth-0 root row past the old 16px, short of the label" do
      # The old formula gave 16 here and never accounted for `text_x`
      # at all. A real running frame puts the title's first glyph at
      # x=28 (measured pixel-by-pixel off a screenshot, #210's
      # investigation); 26 clears the marker with two pixels to spare
      # rather than reaching into the label.
      Burl::UI::TreeHit.marker_column_width(0, text_x, depth_indent).should eq(26)
    end

    it "grows by one indent unit per depth" do
      Burl::UI::TreeHit.marker_column_width(1, text_x, depth_indent).should eq(42)
      Burl::UI::TreeHit.marker_column_width(2, text_x, depth_indent).should eq(58)
    end

    it "always includes the row's left margin, not just the indent and marker" do
      # Regression guard for the actual bug: a formula that forgot
      # `text_x` again would still pass "grows with depth" but fail
      # this by exactly `text_x`.
      Burl::UI::TreeHit.marker_column_width(0, 0, depth_indent).should eq(depth_indent)
      Burl::UI::TreeHit.marker_column_width(0, text_x, depth_indent).should eq(depth_indent + text_x)
    end
  end
end
