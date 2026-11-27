module Burl
  module UI
    # Where a stamp is on screen, and where a drop puts one (plan 1857,
    # ADR-0062 design F; Paul, 2026-11-27: a sticker is a spot on the note's
    # page, keeps it when the text changes, and one below shortened text is
    # drawn at the page's bottom).
    #
    # A stamp's `x` and `y` are eighths of a cell in the note's content space:
    # from the left of the body pane and from the top of the note's text at
    # scroll 0. This module turns them into screen pixels and back, and holds
    # the one clamp design F has, which is a **draw position only**: it never
    # answers a spot to store, so nothing here can move a stamp in the file.
    #
    # Pure, so the arithmetic is specced on the host.
    module StampPage
      EIGHTHS = 8

      # `eighths` of a cell, in pixels.
      def self.px(eighths : Int32, row_h : Int32) : Int32
        (eighths * row_h + EIGHTHS // 2) // EIGHTHS
      end

      # `px` pixels in eighths of a cell, to the nearest, never negative.
      def self.eighths(px : Int32, row_h : Int32) : Int32
        {(px * EIGHTHS / row_h).round.to_i, 0}.max
      end

      # The screen top-left of a stamp of side `side` at (`x8`, `y8`). The page
      # is `page_h` pixels tall (the larger of the text and the visible pane);
      # a stamp whose spot is lower than the page allows is drawn with its
      # bottom on the page's bottom (item 4 A), and its stored spot is not
      # touched.
      def self.screen(x8 : Int32, y8 : Int32, side : Int32, origin_x : Int32, origin_y : Int32,
                      scroll_px : Int32, page_h : Int32, row_h : Int32) : {Int32, Int32}
        cy = {px(y8, row_h), {page_h - side, 0}.max}.min
        {origin_x + px(x8, row_h), origin_y + cy - scroll_px}
      end

      # The spot, in eighths, of a stamp whose top-left is dropped at screen
      # (`sx`, `sy`). Never negative: a drop above or left of the page pins
      # at its edge.
      def self.spot(sx : Int32, sy : Int32, origin_x : Int32, origin_y : Int32,
                    scroll_px : Int32, row_h : Int32) : {Int32, Int32}
        {eighths(sx - origin_x, row_h), eighths(sy - origin_y + scroll_px, row_h)}
      end
    end
  end
end
