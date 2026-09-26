require "raylib-widgets/scrollbar"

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
    #   * A **form grid** could not, when this was written. Its rows are
    #     values at fixed coordinates that four separate sites agree
    #     about, and hiding one would hide a setting. What it *can* stop
    #     doing is pretending it must start 60px down -- `#top_for`
    #     slides it up until it fits, which is one of the three fixes
    #     #256 itself proposes and was enough for the panel burl had.
    #   * A **panel with one elastic row** gives from that row first and
    #     slides only when it has nothing left to give. That is the theme
    #     editor (#265): its colour picker takes any height, so it shrinks
    #     from 76 toward 32 at the panel's anchored y and then steps aside,
    #     and `#top_for` places what remains. See
    #     `App#theme_picker_h`.
    #
    # Sliding buys headroom rather than an unbounded supply of it: at the
    # minimum window the settings panel had 28px of slack, i.e. one more
    # 26px row. The row after that would not fit however it was placed,
    # and the point of this file is that the render suite says so on the
    # commit that adds it instead of a person noticing at 500x300 two
    # releases later.
    #
    # ## Scrolling, and what made it safe (#330)
    #
    # #326 added two more preferences and the slide had nothing left to
    # give, so the owner asked for scroll bars. The paragraph above is
    # the argument that had to be answered, and `Scroll` below is the
    # answer: **the objection was never to scrolling, it was to an
    # offset that only some of the four sites apply.**
    #
    # That is a property of *where the offset lives*, not of forms. A
    # slide is safe because every row moves by one number -- so a scroll
    # is safe on exactly the same terms, provided the number is one
    # number. `Scroll` is that number plus the two things that have to
    # be derived from it and not from each other: which rows are on
    # screen, and how tall the block holding them is. Every site reads
    # this struct; none of them computes an offset.
    #
    # The hiding objection stands and is answered separately: a row that
    # is off screen is reachable by scrolling to it, and every value in
    # the panel also has a named `@actions` entry that addresses it by
    # name rather than by coordinate, so the keyboard never loses a
    # setting the mouse cannot see.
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

        # How many whole `row_h`-tall rows there is room for, once
        # `reserved` pixels of the budget are spoken for by something
        # that is not one of those rows.
        #
        # Zero for a non-positive row height rather than a division by
        # it: `PopupMenu`'s row height is a constructor argument, so
        # nothing in the type system stops one arriving here.
        #
        # `reserved` defaults to nothing, which is the File menu's case:
        # the menu *is* the panel, so every pixel of the budget is a row.
        # The settings panel's form block has `#settings_menu_h` of popup
        # under it that no amount of scrolling can move, so its rows are
        # counted against what is left rather than against the whole
        # budget (#330).
        def rows(row_h : Int32, reserved : Int32 = 0) : Int32
          return 0 if row_h <= 0
          {(@content_h - reserved) // row_h, 0}.max
        end

        # Whether a panel placed at `y` and `height` tall is entirely
        # inside the budget. The question `rules.cr` asks of every frame
        # with an overlay on it.
        def fits?(y : Int32, height : Int32) : Bool
          y >= 0 && y + height <= @content_h
        end
      end

      # Which part of a fixed grid of `total` rows is on screen (#330).
      #
      # ## The one number, and why it is a struct
      #
      # The settings panel's rows are values at coordinates four
      # separate sites agree about -- the drawing, the hit test, the
      # dropdown arithmetic that feeds the panel's own bounds, and the
      # render manifest. `Budget#top_for` is safe with all four because
      # it moves every row by one number; an offset that only some of
      # them applied would be a click landing on the wrong setting,
      # silently, which is the failure `app_settings.cr` refused
      # scrolling over.
      #
      # So the offset is not an integer somebody remembers to add. It is
      # this struct, built once per frame from the budget, and the three
      # questions the four sites actually ask are its three methods:
      #
      #   * `#top_of` -- where a row's slot is, relative to the block.
      #     The drawing hands the rectangle it computes from this
      #     straight to raygui, which hit-tests the very rectangle it
      #     draws, so those two cannot disagree about a row that is on
      #     screen.
      #   * `#visible?` -- whether a row is on screen at all. The
      #     drawing skips a row that is not, and **a raygui control that
      #     is not drawn is not hit-tested**, so this one predicate
      #     settles both.
      #   * `#height` -- how tall the block is. The panel's box, the
      #     click-away hit test and the manifest's overlay rectangle all
      #     come from here.
      #
      # `overlay_spec.cr` asserts the equivalence that ties those
      # together: a row is `#visible?` **if and only if** its whole slot
      # lies inside `[0, #height)`. That is the four-site agreement
      # stated as one property rather than as four call sites that look
      # like they match.
      #
      # ## Immutable, and decided before the frame is drawn
      #
      # A value rather than a mutable cursor, for a reason that bit the
      # first draft: a scrollbar drawn as an immediate-mode control
      # changes the offset *partway through* the frame it is drawn in,
      # so the rows above it were placed by the old number and the rows
      # below it by the new one. That is the misrouted click the whole
      # design is about, arrived at from the inside. `App` keeps the
      # *wanted* offset in an ivar, `#update_settings` is the only thing
      # that writes it, and every reader inside a frame builds one of
      # these -- so the offset a frame uses is fixed before the first
      # pixel of it is drawn.
      #
      # Clamping in `.fit` rather than at the write is the other half of
      # that: the window can be resized while the panel is open, which
      # changes `visible` under a stored offset that was legal a frame
      # ago. Re-deriving from the live budget every time is the same
      # lesson `#update_settings` learned in #256 about the popup strip.
      struct Scroll
        getter offset : Int32
        getter visible : Int32
        getter total : Int32
        getter row_h : Int32

        def initialize(@offset : Int32, @visible : Int32, @total : Int32, @row_h : Int32)
        end

        # The frame's answer: `total` rows of `row_h` in `budget`, with
        # `reserved` pixels already spoken for, showing `want` first.
        #
        # `want` is a request, not a state -- it is clamped here against
        # a `visible` this call has just derived, so a stored offset can
        # never outlive the window size that made it legal.
        def self.fit(budget : Budget, row_h : Int32, total : Int32,
                     reserved : Int32, want : Int32) : Scroll
          # At least one row even in a budget with room for none: the
          # alternative is a panel that draws no rows at all and a
          # scrollbar with nothing to scroll, and a window that small
          # cannot happen (`ui.cr` sets a 500x300 minimum) -- which is
          # exactly why it must not be the case that decides the
          # arithmetic.
          room = {budget.rows(row_h, reserved), 1}.max
          visible = {room, total}.min
          new(want.clamp(0, {total - visible, 0}.max), visible, total, row_h)
        end

        def scrolls? : Bool
          @visible < @total
        end

        def max_offset : Int32
          {@total - @visible, 0}.max
        end

        # Whether `row` is on screen. The one predicate the drawing and
        # the hit test share -- see the note above for why sharing it is
        # the whole design.
        def visible?(row : Int32) : Bool
          row >= @offset && row < @offset + @visible
        end

        # Where `row`'s slot starts, measured from the top of the block.
        #
        # Defined for every row, including the ones off screen, and
        # deliberately: `#visible?` is what decides whether a row is
        # drawn, and a `#top_of` that raised or clamped for a hidden row
        # would be a second, quieter answer to the same question.
        def top_of(row : Int32) : Int32
          (row - @offset) * @row_h
        end

        # How tall the block of rows is.
        def height : Int32
          @visible * @row_h
        end

        # --- the bar's geometry, which is not this file's to invent ----
        #
        # `RaylibWidgets::Scrollbar` is "N items, M visible, an offset"
        # and has been since the tree and the wrapped body pane both
        # needed it. It already owns the thumb arithmetic, its 5%
        # minimum grab target, the rounding that makes a drag reach the
        # last item, and a spec. Writing a second copy of that here --
        # with a different minimum and a different rounding rule -- is
        # the kind of near-duplicate that agrees for a year and then
        # does not.
        #
        # What it does **not** own is `visible`. That number is the
        # whole of what this struct adds: it is derived from
        # `Budget`, which is the thing two panels had to be taught to
        # ask, and it changes when the window does. So the split is the
        # honest one -- this decides *how many rows fit and which*, the
        # widget decides *what a thumb looks like*.
        #
        # Built per call rather than held, because this struct is a
        # value and the widget is a mutable cursor. Constructing one is
        # three assignments and a clamp; holding one would be a second
        # copy of an offset that `App` already keeps, which is the
        # failure the whole of #330 is about.
        private def bar : RaylibWidgets::Scrollbar
          RaylibWidgets::Scrollbar.new(total: @total, visible: @visible, offset: @offset)
        end

        # The thumb inside a `track_h`-tall track, as `{y, h}` relative
        # to the track's top.
        def thumb(track_h : Int32) : Tuple(Int32, Int32)
          bar.thumb(track_h)
        end

        # Which offset a thumb dragged to `thumb_y` means -- `#thumb`'s
        # inverse, and named here beside it so the pair is readable
        # together: a bar whose drawing and whose drag round differently
        # is a bar that cannot reach its own last row.
        def offset_at(thumb_y : Int32, track_h : Int32) : Int32
          bar.offset_for_thumb_position(track_h, thumb_y)
        end
      end
    end
  end
end
