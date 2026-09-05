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

  describe "#rows with a reservation" do
    it "counts rows against what is left, not against the whole budget" do
      # The settings panel at 500x300 (#330): 280px of content, 44px of
      # popup strip under the form that no scrolling can move, 26px
      # rows. Nine fit. The panel has ten.
      min_window.rows(26, reserved: 44).should eq 9
      # ...and the same window with the form alone would say ten, which
      # is the off-by-a-row this parameter exists to stop. It is the
      # same class of mistake as measuring a panel against the *window*
      # rather than against `content_h`, one level in.
      min_window.rows(26).should eq 10
    end

    it "answers 0 rather than a negative for a reservation past the budget" do
      min_window.rows(26, reserved: 300).should eq 0
    end
  end
end

# The scroll offset that four separate sites have to agree about (#330).
#
# `app_settings.cr` refused scrolling on the ground that its rows are
# values at coordinates the drawing, the hit test, the dropdown
# arithmetic and the render manifest all have to place identically, and
# that an offset only some of them applied would be a click landing on
# the wrong setting, silently. `Overlay::Scroll` is the answer, and this
# is where the answer is checked rather than asserted.
#
# The numbers below are burl's real ones on purpose, as the `Budget`
# block above says: 280px of content at the 500x300 minimum, a 44px
# popup strip, 26px rows, ten of them.
describe Burl::UI::Overlay::Scroll do
  min_window = Burl::UI::Overlay::Budget.new(280)
  # `SETTINGS_ROW_H`, `#settings_menu_h` and `SETTINGS_FORM_ROWS` as
  # they ship: ten rows, nine of which fit.
  small = ->(want : Int32) {
    Burl::UI::Overlay::Scroll.fit(min_window, 26, 10, reserved: 44, want: want)
  }

  describe ".fit" do
    it "shows every row when there is room for every row" do
      # 800x450, which is every settings scenario in the render suite
      # but one. Ten rows fit in 430 - 44, so there is nothing to
      # scroll and no bar is drawn -- which is what keeps this change
      # from putting a scrollbar in a hundred committed goldens.
      roomy = Burl::UI::Overlay::Scroll.fit(
        Burl::UI::Overlay::Budget.new(430), 26, 10, reserved: 44, want: 0)
      roomy.visible.should eq 10
      roomy.scrolls?.should be_false
      roomy.max_offset.should eq 0
    end

    it "shows as many as fit and scrolls the rest" do
      small.call(0).visible.should eq 9
      small.call(0).scrolls?.should be_true
      small.call(0).max_offset.should eq 1
    end

    it "clamps a want that the window no longer has room for" do
      # The case that makes clamping-on-read rather than on-write
      # necessary: the panel is open, the window is resized, and a
      # stored offset that was legal a frame ago is not any more.
      # `#settings_scroll` rebuilds one of these every time it is
      # asked, so there is no state to go stale.
      small.call(7).offset.should eq 1
      small.call(-3).offset.should eq 0
    end

    it "never shows fewer than one row, even in a budget with room for none" do
      # `ui.cr`'s 500x300 minimum means this cannot happen, which is
      # exactly why it must not be the case that decides the
      # arithmetic: a `visible` of 0 is a division by zero in `#thumb`
      # and a form that draws nothing.
      starved = Burl::UI::Overlay::Scroll.fit(
        Burl::UI::Overlay::Budget.new(40), 26, 10, reserved: 44, want: 0)
      starved.visible.should eq 1
      starved.height.should eq 26
    end
  end

  # **The four-site agreement, stated as one property.**
  #
  # Three of the four sites ask this struct a different question --
  # where a row is (`#top_of`, which the drawing turns into the very
  # rectangle raygui both draws and hit-tests), whether a row is there
  # at all (`#visible?`, which gates the draw and therefore the hit
  # test), and how tall the block is (`#height`, which the panel's box,
  # the click-away test and the manifest's overlay rectangle come from).
  # They agree if and only if those three answers are consistent, and
  # this is that consistency:
  #
  #   a row is `#visible?` <=> its whole slot lies inside `[0, #height)`
  #
  # Left to right, that says nothing is drawn outside the box. Right to
  # left, it says nothing inside the box is left undrawn -- which is the
  # half that would show up as a click landing on the wrong setting,
  # because a slot inside the box that no control was drawn into is a
  # gap the row *below* it appears to occupy.
  describe "the drawn block and the visible rows are the same rows" do
    it "holds at every window height and every offset" do
      # Every content height from a window far below the minimum to one
      # well above it, so the degenerate ends are covered rather than
      # only the two sizes the render suite photographs.
      (40..600).each do |content_h|
        budget = Burl::UI::Overlay::Budget.new(content_h)
        probe = Burl::UI::Overlay::Scroll.fit(budget, 26, 10, reserved: 44, want: 0)
        (0..probe.max_offset).each do |want|
          scroll = Burl::UI::Overlay::Scroll.fit(budget, 26, 10, reserved: 44, want: want)
          (0...10).each do |row|
            top = scroll.top_of(row)
            inside = top >= 0 && top + 26 <= scroll.height
            unless scroll.visible?(row) == inside
              fail "content_h #{content_h}, offset #{scroll.offset}, row #{row}: " \
                   "visible?=#{scroll.visible?(row)} but slot #{top}..#{top + 26} " \
                   "against a #{scroll.height}px block"
            end
          end
        end
      end
    end

    it "gives every row a slot of its own, in order" do
      # The other thing a shared offset has to buy: no two rows on the
      # same pixels, and the order on screen is the order in the file.
      # A `#top_of` that clamped a hidden row -- the obvious way to
      # write it -- would put every row above the view at 0.
      scroll = small.call(1)
      tops = (0...10).map { |row| scroll.top_of(row) }
      tops.should eq tops.sort
      tops.uniq.size.should eq 10
      # Row 0 is above the view at offset 1, and says so with a negative
      # slot rather than by pretending to be row 1.
      scroll.top_of(0).should eq -26
      scroll.visible?(0).should be_false
    end

    it "keeps the panel inside the budget at every offset" do
      # The overlay invariant `rules.cr` asserts, asked here of every
      # window rather than of the three sizes `scenarios.tsv` renders.
      # This is what makes "the panel scrolls" and "the panel fits" one
      # statement instead of two that could drift.
      (40..600).each do |content_h|
        budget = Burl::UI::Overlay::Budget.new(content_h)
        scroll = Burl::UI::Overlay::Scroll.fit(budget, 26, 10, reserved: 44, want: 0)
        panel_h = scroll.height + 44
        top = budget.top_for(60, panel_h)
        # Below the minimum window the panel genuinely cannot fit and
        # the invariant is meant to say so -- one row plus the popup is
        # 70px. Above it, it always fits, and that is the claim.
        next if content_h < 70
        unless budget.fits?(top, panel_h)
          fail "content_h #{content_h}: #{panel_h}px panel at #{top} does not fit"
        end
      end
    end
  end

  describe "#thumb and #offset_at" do
    it "keeps the thumb inside its track at every offset" do
      track = 234
      (0..1).each do |want|
        y, h = small.call(want).thumb(track)
        y.should be >= 0
        h.should be > 0
        (y + h).should be <= track
      end
    end

    it "reaches both ends of the range" do
      # The property a round trip cannot have and this one can: a track
      # a few pixels of span long cannot address every offset
      # individually, but a bar that could not reach its own last row
      # would be a bar with a row behind it nobody can get to.
      scroll = small.call(0)
      track = 234
      _, h = scroll.thumb(track)
      span = track - h
      scroll.offset_at(0, track).should eq 0
      scroll.offset_at(span, track).should eq scroll.max_offset
      scroll.offset_at(span * 4, track).should eq scroll.max_offset
      scroll.offset_at(-40, track).should eq 0
    end

    it "gives a full-height thumb and offset 0 when there is nothing to scroll" do
      roomy = Burl::UI::Overlay::Scroll.fit(
        Burl::UI::Overlay::Budget.new(430), 26, 10, reserved: 44, want: 0)
      roomy.thumb(260).should eq({0, 260})
      roomy.offset_at(200, 260).should eq 0
    end

    it "never draws a thumb too small to grab" do
      # A thousand rows in a nine-row window is a proportional thumb of
      # two pixels. `RaylibWidgets::Scrollbar` floors it at 5% of the
      # track, which is its own convention and its own spec's; what is
      # asserted here is that this struct is still asking it rather than
      # having grown a second answer.
      many = Burl::UI::Overlay::Scroll.fit(min_window, 26, 1000, reserved: 44, want: 500)
      y, h = many.thumb(234)
      h.should be >= (234 * 0.05).to_i
      (y + h).should be <= 234
    end

    it "draws the same thumb the widget would" do
      # The whole of the reuse claim, checked rather than asserted: this
      # struct decides how many rows fit and which, and hands the bar's
      # arithmetic to the widget that has owned it since the tree
      # needed it. A copy that drifted would show up here first.
      scroll = small.call(1)
      widget = RaylibWidgets::Scrollbar.new(
        total: scroll.total, visible: scroll.visible, offset: scroll.offset)
      scroll.thumb(234).should eq widget.thumb(234)
      scroll.offset_at(24, 234).should eq widget.offset_for_thumb_position(234, 24)
    end
  end
end
