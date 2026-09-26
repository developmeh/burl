require "./geometry"

module RaylibCompose
  # Where a panel goes. ADR-0048: each panel carries its own placement,
  # moved as the rectangle it has today, so a policy here is a named copy
  # of arithmetic a consumer already had rather than a new rule.
  module Placement
    # A fixed box centred in the viewport, shrunk to fit a small one,
    # with nothing overhanging it: at most `max_w` by `max_h`, and never
    # closer than `margin` to the viewport's edge.
    #
    # burl's conflicts panel (`#conflict_panel_bounds`) and its help panel
    # (`help_panel_bounds` until #571, #352) both had exactly this
    # arithmetic, the second written as a copy of the first.
    struct Centred
      getter max_w : Int32
      getter max_h : Int32
      getter margin : Int32

      def initialize(@max_w : Int32, @max_h : Int32, @margin : Int32)
      end

      def place(view : Viewport) : Rect
        w = {@max_w, view.w - 2 * @margin}.min
        h = {@max_h, view.h - 2 * @margin}.min
        Rect.new((view.w - w) // 2, (view.h - h) // 2, w, h)
      end
    end
  end
end
