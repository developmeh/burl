module Burl
  module UI
    # The vertical budget a floating panel has, and the one place that
    # knows it (#191, #256).
    #
    # ## Why this exists
    #
    # burl's window has a minimum of 500x300 (`ui.cr`), the footer owns
    # the bottom `FOOTER_H` pixels, and what is left -- `App#content_h`,
    # 280px at that minimum -- is every floating panel's whole vertical
    # allowance. Two of them outgrew it independently and neither
    # noticed:
    #
    #   * the File menu opens *upward* from the footer at 22px a row, and
    #     thirteen rows is 286px. `#open_menu_with`'s subtraction went
    #     negative and drew the first rows off the top of the window;
    #     #149's `{..., 0}.max` turned that into the bottom rows tucking
    #     under the footer, which is a better failure and still not a
    #     fix -- some row is unreachable either way (#191).
    #   * the settings panel is anchored 60px down and is 252px tall, so
    #     it ends at 312 -- 32px past the budget, and it was already 6px
    #     over before #187 added a row (#256).
    #
    # Two panels, one budget, and **the defect is that nothing measured
    # either of them against it**. Both numbers above were arrived at by
    # a person with a calculator, written into a comment, and then
    # invalidated by the next row somebody appended. That is the part
    # this file is for: the arithmetic lives in one place that every
    # overlay asks, and `App#write_manifest` emits the answer so
    # `ui/spec/render/rules.cr` can fail a frame whose panel does not fit
    # (see the `overlay` field there, and the two 500x300 scenarios).
    #
    # ## Why the two panels still answer it differently
    #
    # They ask the same question and can do different things with the
    # answer, because a list and a form are not the same shape:
    #
    #   * A **list** can drop rows and offer the rest behind another row,
    #     which is what `#open_menu_with` does now -- `More >`, on the
    #     `Open recent >` drill-down this menu already had. That raises
    #     the ceiling rather than moving it: a fifteenth entry pages the
    #     same way a fourteenth does.
    #   * A **form grid** cannot. Its rows are values at fixed
    #     coordinates that four separate sites agree about, and hiding
    #     one would hide a setting. What it *can* stop doing is
    #     pretending it must start 60px down -- `#top_for` slides it up
    #     until it fits, which is one of the three fixes #256 itself
    #     proposes and is enough for the panel burl has.
    #
    # Sliding buys headroom rather than an unbounded supply of it: at the
    # minimum window the settings panel has 28px of slack, i.e. one more
    # 26px row. The row after that will not fit however it is placed, and
    # the point of this file is that the render suite says so on the
    # commit that adds it instead of a person noticing at 500x300 two
    # releases later.
    module Overlay
      # `content_h` pixels between the top of the window and the footer.
      #
      # A struct wrapping one integer rather than three free functions
      # taking it: every caller here is inside `App`, which already has
      # `#content_h`, and the thing worth making hard to get wrong is
      # passing the *window* height to something that means the content
      # height. Naming the budget is how that stops being a plausible
      # typo.
      struct Budget
        getter content_h : Int32

        def initialize(@content_h : Int32)
        end

        # Where a panel `height` tall, which would rather sit at
        # `desired_y`, actually goes.
        #
        # Slides *up* only, and never above 0: a panel that is taller
        # than the whole budget cannot be placed and gets the top of the
        # window, which is the same clamp #149 wrote by hand and the same
        # failure it leaves behind. `#fits?` is what notices, and the
        # render invariant is what makes noticing mandatory.
        def top_for(desired_y : Int32, height : Int32) : Int32
          { {desired_y, @content_h - height}.min, 0 }.max
        end

        # How many whole `row_h`-tall rows there is room for.
        #
        # Zero for a non-positive row height rather than a division by
        # it: `PopupMenu`'s row height is a constructor argument, so
        # nothing in the type system stops one arriving here.
        def rows(row_h : Int32) : Int32
          return 0 if row_h <= 0
          {@content_h // row_h, 0}.max
        end

        # Whether a panel placed at `y` and `height` tall is entirely
        # inside the budget. The question `rules.cr` asks of every frame
        # with an overlay on it.
        def fits?(y : Int32, height : Int32) : Bool
          y >= 0 && y + height <= @content_h
        end
      end
    end
  end
end
