module Burl
  module UI
    # The "+ stamp" button's geometry and when it shows (plan 1857, ADR-0062
    # design F; Paul, 2026-11-27, stickers anywhere merge review item 3 B:
    # "show + stamp only while the pointer is over the path row").
    #
    # Pure, so the rule a hover-only control most often gets wrong is a spec:
    # a press at the button's spot while it is hidden does nothing. The draw
    # and the press both ask `#rect`, so they cannot disagree about whether
    # the button is there.
    module StampButton
      alias Rect = {Int32, Int32, Int32, Int32}

      # The button's rectangle at the right end of the path row, or nil when
      # it is hidden: when the page cannot take a sticker (`available` false:
      # no note's page, the panel open, a drag going) or the pointer
      # (`mx`, `my`) is not over the path row, which spans the body pane
      # (`pane_x`, `pane_w`) from the top of the window down `row_h`.
      def self.rect(available : Bool, pane_x : Int32, pane_w : Int32, row_h : Int32,
                    text_w : Int32, pad : Int32, mx : Int32, my : Int32) : Rect?
        return unless available
        return unless mx >= pane_x && mx < pane_x + pane_w && my >= 0 && my < row_h
        w = text_w + 16
        {pane_x + pane_w - w - pad, 2, w, row_h - 5}
      end

      # Whether a press at (`mx`, `my`) is the button's: only when it shows
      # and the press is inside it.
      def self.pressed?(rect : Rect?, mx : Int32, my : Int32) : Bool
        return false unless rect
        x, y, w, h = rect
        mx >= x && mx < x + w && my >= y && my < y + h
      end
    end
  end
end
