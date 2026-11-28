require "./spec_helper"
require "../src/burl_ui/link_rule"

# Where the ink goes under a link (#97).
#
# Two views draw this rule from different code, and the property that
# matters is that they agree -- so the pattern is computed here, once,
# and both call it. Every case below is a boundary: the dash that would
# run past the span, the link too narrow to hold one dash, and the solid
# case, which must stay exactly what was drawn before this module
# existed or every live link's golden moves for nothing.

alias Rule = Burl::UI::LinkRule

describe Burl::UI::LinkRule do
  describe "a live link" do
    it "is one rectangle, the full width" do
      Rule.segments(10, 40, false).should eq [{10, 40}]
    end

    # The reason the 417 goldens carrying a live link do not move: this
    # is byte-for-byte the `draw_rectangle` both views already made.
    it "is the same single rectangle whatever the width" do
      Rule.segments(0, 1, false).should eq [{0, 1}]
      Rule.segments(400, 135, false).should eq [{400, 135}]
    end
  end

  describe "a dangling link" do
    it "breaks into dashes with gaps between them" do
      # width 13 -> dashes at 0, 5, 10; the last clipped to 3.
      Rule.segments(0, 13, true).should eq [{0, 3}, {5, 3}, {10, 3}]
    end

    it "offsets every dash by the rule's own x" do
      Rule.segments(100, 13, true).should eq [{100, 3}, {105, 3}, {110, 3}]
    end

    # The dash that would escape. A rule drawn a pixel wider than the
    # glyphs under it is the class of thing the render harness reports
    # as a region violation, and it is the easy one to get wrong.
    it "clips the last dash rather than overrunning the span" do
      Rule.segments(0, 12, true).should eq [{0, 3}, {5, 3}, {10, 2}]
      Rule.segments(0, 11, true).should eq [{0, 3}, {5, 3}, {10, 1}]
    end

    # **Past 135, which is the only width the corpus actually draws.**
    # 1..60 was exhaustive over a range that excluded the real
    # population -- the shape that has failed repeatedly in this project,
    # and one I flagged in my own work before anybody asked. The mover
    # in this branch is a 135px link: 54 changed pixels, 26 gaps of 2
    # plus a 2px tail, bbox 132 = 135 - 3.
    it "never draws past the width, at any width" do
      (1..400).each do |w|
        Rule.segments(7, w, true).each do |(sx, sw)|
          (sx >= 7).should be_true
          (sx + sw <= 7 + w).should be_true
        end
      end
    end

    # A dangling link with NO rule would read as "not a link" rather
    # than "a link to nowhere" -- the wrong of the two mistakes.
    it "still inks a link narrower than one dash" do
      Rule.segments(0, 1, true).should eq [{0, 1}]
      Rule.segments(0, 3, true).should eq [{0, 3}]
    end

    it "never returns nothing for a width that can be drawn at all" do
      (1..400).each { |w| Rule.segments(0, w, true).should_not be_empty }
    end

    # The whole point: it has to be distinguishable from the solid case.
    it "differs from a live link at every width that can hold a gap" do
      (4..400).each do |w|
        Rule.segments(0, w, true).should_not eq Rule.segments(0, w, false)
      end
    end
  end

  describe "nothing to draw" do
    it "is empty for a zero or negative width, in both states" do
      Rule.segments(5, 0, false).should be_empty
      Rule.segments(5, 0, true).should be_empty
      Rule.segments(5, -3, false).should be_empty
      Rule.segments(5, -3, true).should be_empty
    end
  end
end

# The width the corpus actually draws, tied to the golden it produced
# (#97).
#
# `richtext-bound-link-hidden-in-view`'s link is 135px wide at x=425, and
# replacing its solid rule with a broken one moved **54 pixels inside a
# 132-wide box at x=428**. Both numbers fall out of this module and both
# are asserted here, because the alternative is a commit message reciting
# arithmetic nothing checks.
#
# The box is the box of what CHANGED, which is the complement of the ink
# -- the gaps plus the tail after the last dash -- not the extent of the
# rule. Getting that wrong is how the first version of this example
# asserted 132 against a rule that runs 0..133.
# The pixels a solid rule had and a broken one does not: the gaps, plus
# the tail after the last dash. This is what a golden's diff sees.
private def removed_pixels(width)
  ink = Set(Int32).new
  Rule.segments(0, width, true).each { |(x, w)| (x...(x + w)).each { |px| ink << px } }
  (0...width).reject { |px| ink.includes?(px) }
end

describe "the width this corpus actually draws" do
  it "removes exactly the 54 pixels the golden moved" do
    removed_pixels(135).size.should eq 54
  end

  it "removes them across exactly the 132-wide box the golden reported" do
    gone = removed_pixels(135)
    gone.first.should eq 3
    (gone.last - gone.first + 1).should eq 132
  end
end

# Plan 430, VERBLINKS item 1 (VL-A, Paul 2026-11-28): a step's verb words
# take a dotted rule, which must read apart from the dangling link's dash.
describe "a verb's dotted rule" do
  it "is two on, two off, at the approved frame's spacing" do
    Rule.dots(10, 11).should eq [{10, 2}, {14, 2}, {18, 2}]
  end

  it "clips the last dot to the span" do
    Rule.dots(0, 5).should eq [{0, 2}, {4, 1}]
  end

  it "still inks a span narrower than one dot" do
    Rule.dots(7, 1).should eq [{7, 1}]
  end

  it "draws nothing for no width" do
    Rule.dots(7, 0).should be_empty
  end

  # The point of a second primitive: over the same span, the dots and
  # the dangling dashes put ink in different places.
  it "is not the dangling link's dash" do
    Rule.dots(0, 20).should_not eq Rule.segments(0, 20, true)
  end
end
