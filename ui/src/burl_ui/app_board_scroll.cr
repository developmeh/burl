require "./app"

module Burl
  module UI
    @[Part("window")]
    class App
      # --- scrolling a board sideways -------------------------------------------
      #
      # Paul, review 1098 item 2: "b with a scroll bar"; item 9a: "Build it
      # as drawn"; item 9b: "Yes, scroll at the edge". A board wider than
      # its pane scrolls by its bar (a press on the track jumps, the thumb
      # drags), by Shift and the wheel over it, and, while one of its cards
      # is held, by the pointer held at the pane's edge, so the "+" target
      # and any column can be reached in one drag.

      # The bar being dragged: the board's index and where on the thumb it
      # was grabbed. Nil when no bar is held.
      @board_bar : {Int32, Int32}? = nil

      # The band at each side of the board's visible part that scrolls it
      # while a card is held, and how far one frame there scrolls it.
      BOARD_EDGE      = 24
      BOARD_EDGE_STEP =  8
      # How far one notch of Shift and the wheel scrolls a board.
      BOARD_WHEEL_STEP = 40

      private def board_geo_at(index : Int32) : BoardGeo?
        @board_geo.find { |g| g.index == index }
      end

      # Board *index*'s sideways scroll set to *value*, clamped to what it
      # can scroll. Nothing for a board that fits.
      private def set_board_scroll(index : Int32, value : Int32) : Nil
        geo = board_geo_at(index)
        key = board_scroll_key(index)
        return unless geo && key && geo.total > geo.avail
        @board_scroll[key] = value.clamp(0, geo.total - geo.avail)
      end

      # The board whose kept scroll waits to be settled by its next layout.
      @board_scroll_settle : {Int64, String}? = nil

      # The scroll kept under *key* (the name field's "to the end") settled
      # by its board's next layout to what that layout draws, or dropped if
      # the board then fits: not left behind as a number a later, wider
      # layout would jump to (burl-support's L2, and L3: settled at once,
      # it took the naming layout's 1051 where the board drew 412).
      private def settle_board_scroll!(key : {Int64, String}) : Nil
        @board_scroll_settle = key
      end

      # Called by the layout with the scroll it drew board *key* at, nil
      # for a board that fits: settles a waiting board.
      private def settle_board_scroll_at!(key : {Int64, String}, drawn : Int32?) : Nil
        return unless @board_scroll_settle == key
        @board_scroll_settle = nil
        drawn ? (@board_scroll[key] = drawn) : @board_scroll.delete(key)
      end

      # The bar let go of.
      private def release_board_bar! : Nil
        @board_bar = nil
      end

      # A press on board *index*'s bar: on the thumb, it grabs it where it
      # was pressed; on the track, the thumb's middle jumps to the pointer.
      private def press_board_bar!(index : Int32, mx : Int32) : Nil
        geo = board_geo_at(index)
        return unless geo && geo.total > geo.avail
        tx, tw = board_thumb(geo.scroll, geo.total, geo.avail)
        local = mx - (body_text_x + geo.indent)
        grab = tx <= local < tx + tw ? local - tx : tw // 2
        @board_bar = {index, grab}
        board_bar_drag!(index, mx - grab)
      end

      # The thumb's left edge put at window x *thumb_x*, and the board
      # scrolled to match.
      private def board_bar_drag!(index : Int32, thumb_x : Int32) : Nil
        geo = board_geo_at(index)
        return unless geo && geo.total > geo.avail
        _, tw = board_thumb(geo.scroll, geo.total, geo.avail)
        track = geo.avail - tw
        return unless track > 0
        local = thumb_x - (body_text_x + geo.indent)
        set_board_scroll(index, (local.clamp(0, track).to_i64 * (geo.total - geo.avail) // track).to_i32)
      end

      # One frame of a held card at window x *mx*: within `BOARD_EDGE` of
      # either side of its board's visible part, the board scrolls that way
      # (frame board-scrollbar-drag-at-edge-1280).
      private def board_edge_frame!(mx : Int32) : Nil
        held = board_held_geo
        return unless held
        geo = held[0]
        return unless geo.total > geo.avail
        left = body_text_x + geo.indent
        step = if mx >= left + geo.avail - BOARD_EDGE
                 BOARD_EDGE_STEP
               elsif mx < left + BOARD_EDGE
                 -BOARD_EDGE_STEP
               else
                 0
               end
        set_board_scroll(geo.index, geo.scroll + step) unless step.zero?
      end

      # Shift and the wheel over a board that scrolls: true when it took
      # the notch, so the note does not scroll too.
      def handle_board_wheel(mx : Int32, my : Int32, wheel : Float32) : Bool
        return false if wheel.zero? || !@shift_down.call || !in_body_pane?(mx, my)
        at = (my - body_text_top) // ROW_HEIGHT + @body_scroll.offset
        geo = @board_geo.find { |g| g.total > g.avail && g.header <= at <= g.bottom }
        return false unless geo
        set_board_scroll(geo.index, geo.scroll - (wheel * BOARD_WHEEL_STEP).to_i)
        true
      end
    end
  end
end
