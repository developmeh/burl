require "./app"

module Burl
  module UI
    # The footer's count of write conflicts (plan 2052 S4, REVIEW 2055
    # item 1, frame cl-1a-chip): a chip of its own, left of the bell,
    # reading "24 conflicts". Paul, 2026-12-02: *"I need a way to list and
    # find conflicts the footer was never useful"*.
    #
    # Before this the count was a field inside the file details ("24
    # marked lines"), cut with them by `Footer.truncate` and replaced with
    # them by any transient status. The chip is laid out before the file
    # zone gets its width, like the bell, so it is never cut, and a status
    # never replaces it. It is absent at 0.
    #
    # Drawn by the host, as the bell is, in the conflict blue of the
    # gutter mark. A press walks to the next marked line in the file
    # (`#goto_next_marked_line!`, #457) until the Conflicts view lands
    # (S7), when it opens that view instead.
    class App
      CONFLICT_CHIP_PAD = 6

      # "24 conflicts", "1 conflict", or nil at 0.
      def conflict_chip_text : String?
        n = queued_write_conflicts
        return nil if n.zero?
        n == 1 ? "1 conflict" : "#{n} conflicts"
      end

      # `FooterSurface::Host`: drawn with its right edge at `right`; its
      # left edge, or nil when nothing is owed.
      def footer_conflict_chip(right : Int32, y : Int32, h : Int32) : Int32?
        text = conflict_chip_text || return nil
        w = measure_text(text, FOOTER_FONT_SIZE) + 2 * CONFLICT_CHIP_PAD
        x = right - w
        Raylib.draw_rectangle(x, y + 2, w, h - 4, Palette.link_dangling)
        draw_text(text, x + CONFLICT_CHIP_PAD, y + (h - FOOTER_FONT_SIZE) // 2, FOOTER_FONT_SIZE, Palette.background)
        x
      end

      # `footer.conflicts`, from the layout rather than the last frame, as
      # `#footer_bell_bounds` is: just left of the bell, or of the chips
      # when there is no bell.
      def footer_conflict_chip_bounds : Tuple(Int32, Int32, Int32, Int32)?
        text = conflict_chip_text || return nil
        right = (footer_bell_bounds.try(&.[0]) || footer_chips_left) - FooterSurface::PAD
        w = measure_text(text, FOOTER_FONT_SIZE) + 2 * CONFLICT_CHIP_PAD
        footer = footer_rect
        {right - w, footer.y + 2, w, footer.h - 4}
      end

      def in_footer_conflicts?(px : Int32, py : Int32) : Bool
        x, y, w, h = footer_conflict_chip_bounds || return false
        px >= x && px < x + w && py >= y && py < y + h
      end
    end
  end
end
