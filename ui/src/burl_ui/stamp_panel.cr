module Burl
  module UI
    # The state of the stamp panel (plan 1857 STAMPS S1b, frames
    # "stamp-picker-a-docked" and "stamp-s1-panel", approved by Paul
    # 2026-11-26: item 1 A, stickers item 2 A): a docked, scrolling grid of
    # sticker tiles, the plays toggle, and the size.
    #
    # Pure, so the grid's motion and the numbers' limits are specced on the
    # host with no window: `App` owns one of these while the panel is open
    # and draws it (`app_stamp_panel.cr`).
    class StampPanel
      # One sticker the grid offers. `shader` names the program the stamp is
      # placed with; `animation` is how it plays by default ("once" rests on
      # its last frame, "perpetual" keeps going), as the frame's captions
      # say ("confetti pops; rests", "flickers, keeps going").
      record Choice, shader : String, label : String, caption : String, animation : String, starter : Bool = false

      COLUMNS      = 3
      VISIBLE_ROWS = 2

      # A stamp's side in cells (ADR-0062: a cell is one line height). The
      # upper limit only keeps a stamp in reach of the pane; the schema asks
      # for no more than >= 1. Where it goes is the drop's, not a number
      # here (design F).
      SIZE_MAX = 8

      getter choices : Array(Choice)
      getter selected : Int32 = 0
      getter scroll_row : Int32 = 0
      getter animation : String
      getter size_cells : Int32 = 2

      def initialize(@choices : Array(Choice))
        @animation = @choices.first?.try(&.animation) || "once"
      end

      def empty? : Bool
        @choices.empty?
      end

      def chosen : Choice?
        @choices[@selected]?
      end

      def rows : Int32
        (@choices.size + COLUMNS - 1) // COLUMNS
      end

      # The choice indexes drawn now, in grid order.
      def visible : Range(Int32, Int32)
        first = @scroll_row * COLUMNS
        first...(Math.min(first + VISIBLE_ROWS * COLUMNS, @choices.size))
      end

      # How many tiles lie below the visible rows ("ship it - 4 more below
      # (scroll)").
      def more_below : Int32
        Math.max(0, @choices.size - (@scroll_row + VISIBLE_ROWS) * COLUMNS)
      end

      # Choose tile `index`: scrolls it into view, and takes the sticker's
      # own way of playing, because that is what its caption promised.
      def select!(index : Int32) : Nil
        return if @choices.empty?
        index = index.clamp(0, @choices.size - 1)
        return if index == @selected
        @selected = index
        @animation = @choices[index].animation
        row = index // COLUMNS
        @scroll_row = row if row < @scroll_row
        @scroll_row = row - VISIBLE_ROWS + 1 if row >= @scroll_row + VISIBLE_ROWS
      end

      # Arrow keys: a step across or down the grid. Stops at the ends, and
      # a step down from a short last row lands on the last tile.
      def move!(dcol : Int32, drow : Int32) : Nil
        return if @choices.empty?
        target = @selected + dcol + drow * COLUMNS
        if drow > 0 && target >= @choices.size && @selected // COLUMNS < rows - 1
          target = @choices.size - 1
        end
        select!(target)
      end

      # The wheel over the grid: rows scroll without moving the choice.
      def scroll!(delta : Int32) : Nil
        @scroll_row = (@scroll_row + delta).clamp(0, Math.max(0, rows - VISIBLE_ROWS))
      end

      def animation=(value : String) : Nil
        @animation = value if value == "once" || value == "perpetual"
      end

      def nudge_size!(delta : Int32) : Nil
        @size_cells = (@size_cells + delta).clamp(1, SIZE_MAX)
      end
    end
  end
end
