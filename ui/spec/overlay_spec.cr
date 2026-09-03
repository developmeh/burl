require "./spec_helper"
require "../src/burl_ui/overlay"

# The arithmetic two panels needed and neither had (#191, #256).
#
# Specced here rather than only through the render suite because the
# render suite can only ask this question at window sizes somebody
# thought to write a scenario for, and the interesting cases are the
# degenerate ones: a panel exactly as tall as the budget, a panel taller
# than the whole window, a row height that divides evenly. Those are
# three lines here and three goldens there.
#
# The numbers below are burl's real ones on purpose -- 280px of content
# at the 500x300 minimum, 22px menu rows, 26px form rows -- so a change
# to any of them fails a spec that says what it cost rather than only a
# picture that moved.
describe Burl::UI::Overlay::Budget do
  # `ui.cr` sets a 500x300 minimum and `FOOTER_H` is 20.
  min_window = Burl::UI::Overlay::Budget.new(280)

  describe "#top_for" do
    it "leaves a panel where it asked to be when there is room" do
      # The settings panel at 800x450: 430px of content, 252px of panel,
      # and 60 is nowhere near the limit. This is the case that keeps
      # every committed golden where it is.
      Burl::UI::Overlay::Budget.new(430).top_for(60, 252).should eq 60
    end

    it "slides a panel up until its bottom edge is inside the budget" do
      # #256 exactly: 60 + 252 = 312 against 280, so the panel starts at
      # 28 instead and ends flush with the footer.
      min_window.top_for(60, 252).should eq 28
      (min_window.top_for(60, 252) + 252).should eq 280
    end

    it "puts a panel that exactly fills the budget at the top" do
      min_window.top_for(60, 280).should eq 0
    end

    it "clamps at 0 rather than going negative for a panel that cannot fit" do
      # The state `#fits?` exists to notice. Sliding cannot help here --
      # there is no y at which a 300px panel fits in 280px -- so this
      # returns the least-bad placement and the render invariant is what
      # refuses the frame.
      min_window.top_for(60, 300).should eq 0
      min_window.fits?(min_window.top_for(60, 300), 300).should be_false
    end

    it "never moves a panel down" do
      # A panel asking to start at 0 in a window with room to spare stays
      # at 0: this slides one way. Centring a modal is somebody else's
      # decision and `file_browser_bounds` already makes it.
      Burl::UI::Overlay::Budget.new(430).top_for(0, 100).should eq 0
    end
  end

  describe "#rows" do
    it "counts whole rows only" do
      # #191: 280 / 22 is twelve rows and 16px left over, which is the
      # ceiling `Settings::MAX_RECENT_PATHS` was sized against by hand.
      min_window.rows(22).should eq 12
      Burl::UI::Overlay::Budget.new(430).rows(22).should eq 19
    end

    it "counts an exact division without an off-by-one" do
      Burl::UI::Overlay::Budget.new(264).rows(22).should eq 12
    end

    it "answers 0 for a row height that cannot be divided by" do
      # `PopupMenu`'s row height is a constructor argument, so nothing in
      # the type system stops a 0 arriving here; a division would be a
      # crash in the middle of a frame.
      min_window.rows(0).should eq 0
      min_window.rows(-22).should eq 0
    end
  end

  describe "#fits?" do
    it "accepts a panel flush with the footer and rejects one pixel past it" do
      # One pixel is the whole history of #256: it was six pixels over
      # after #166 and thirty-two after #187, and both shipped because
      # nothing was asking.
      min_window.fits?(28, 252).should be_true
      min_window.fits?(29, 252).should be_false
    end

    it "rejects a panel that starts above the window" do
      min_window.fits?(-6, 280).should be_false
    end
  end
end
