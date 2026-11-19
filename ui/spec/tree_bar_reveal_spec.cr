require "./spec_helper"
require "../src/burl_ui/tree_bar_reveal"

# When the nav tree's overlay bar shows (plan 285, SLICE TREEBAR; Paul,
# 2026-11-18, REVIEW note 1499): while the pointer is over the tree, while a
# thumb drag is held, and for one second after the tree last moved by any
# means. Driven with no window and no clock.
describe Burl::UI::TreeBarReveal do
  it "is hidden while nothing is happening" do
    reveal = Burl::UI::TreeBarReveal.new
    reveal.update(0, pointer_over: false, dragging: false).should be_false
    reveal.update(0, pointer_over: false, dragging: false).should be_false
    reveal.holding?.should be_false
  end

  it "shows while the pointer is over the tree and goes when it leaves" do
    reveal = Burl::UI::TreeBarReveal.new
    reveal.update(0, pointer_over: true, dragging: false).should be_true
    reveal.update(0, pointer_over: true, dragging: false).should be_true
    reveal.update(0, pointer_over: false, dragging: false).should be_false
  end

  it "takes the first offset it sees as a baseline, not a move" do
    # A window that opens with the tree already scrolled must not flash.
    reveal = Burl::UI::TreeBarReveal.new
    reveal.update(30, pointer_over: false, dragging: false).should be_false
    reveal.holding?.should be_false
  end

  it "shows for one second after the offset changes, pointer elsewhere" do
    reveal = Burl::UI::TreeBarReveal.new
    reveal.update(0, pointer_over: false, dragging: false)
    reveal.update(3, pointer_over: false, dragging: false).should be_true
    reveal.holding?.should be_true
    # 0.99 s on: still up. The offset is unchanged from here, so only the
    # clock is running.
    reveal.advance(0.99)
    reveal.update(3, pointer_over: false, dragging: false).should be_true
    reveal.advance(0.02)
    reveal.update(3, pointer_over: false, dragging: false).should be_false
    reveal.holding?.should be_false
  end

  it "restarts the hold when the tree moves again" do
    reveal = Burl::UI::TreeBarReveal.new
    reveal.update(0, pointer_over: false, dragging: false)
    reveal.update(3, pointer_over: false, dragging: false)
    reveal.advance(0.9)
    reveal.update(6, pointer_over: false, dragging: false).should be_true
    reveal.advance(0.9)
    reveal.update(6, pointer_over: false, dragging: false).should be_true
    reveal.advance(0.2)
    reveal.update(6, pointer_over: false, dragging: false).should be_false
  end

  it "stays up while a thumb drag is held, and for the second after" do
    reveal = Burl::UI::TreeBarReveal.new
    reveal.update(0, pointer_over: false, dragging: false)
    reveal.update(0, pointer_over: false, dragging: true).should be_true
    reveal.advance(5.0)
    reveal.update(0, pointer_over: false, dragging: true).should be_true
    # The drag moved the offset on the way, so the hold is live when the
    # button comes up.
    reveal.update(8, pointer_over: false, dragging: true).should be_true
    reveal.update(8, pointer_over: false, dragging: false).should be_true
    reveal.advance(1.0)
    reveal.update(8, pointer_over: false, dragging: false).should be_false
  end

  it "keeps the bar while the pointer rests on the tree after the hold ends" do
    reveal = Burl::UI::TreeBarReveal.new
    reveal.update(0, pointer_over: true, dragging: false)
    reveal.update(4, pointer_over: true, dragging: false)
    reveal.advance(2.0)
    reveal.update(4, pointer_over: true, dragging: false).should be_true
    reveal.holding?.should be_false
  end
end

describe "Burl::UI::TreeBarReveal, always" do
  it "shows with nothing happening when the theme says the bar always shows" do
    reveal = Burl::UI::TreeBarReveal.new
    reveal.update(0, pointer_over: false, dragging: false, always: true).should be_true
    reveal.update(0, pointer_over: false, dragging: false, always: false).should be_false
  end
end
