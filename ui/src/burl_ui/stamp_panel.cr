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
      # A picture sticker (S1d) names its picture by `image_hash`, the stored
      # copy's SHA-256, and is stored with the shader name `StampPanel::PICTURE`;
      # the row's picture, not that name, makes it a picture sticker.
      # In a file whose shaders are not enabled, one of burl's shader
      # stickers the file already holds is `in_file` when the file's copy is
      # burl's own, byte for byte: its tile runs burl's built-in program, and
      # Place copies nothing. It is `still` when the copy differs: its tile
      # shows only its name, because nothing of the file's runs before
      # Enable shaders (plan 1857 STARTER-VANISHES, Paul 2026-11-28, items 1
      # A and 2 A).
      record Choice, shader : String, label : String, caption : String, animation : String, starter : Bool = false,
        image_hash : String? = nil, default_caption : String? = nil, in_file : Bool = false, still : Bool = false

      # The shader name a picture sticker is stored with (ADR-0062, the
      # coordinator's ruling of 2026-11-27): `stamps.shader` is NOT NULL, so
      # a picture sticker's row holds this. It is not reserved: a row with a
      # picture is never resolved as a shader, and a person's own shader of
      # this name works like any other.
      PICTURE = "picture"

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

      # The grid's tiles: every choice, then the "+ picture" tile (frame
      # pic-1-tile), which is not a choice: pressing it opens the browser.
      def tiles : Int32
        @choices.size + 1
      end

      # The "+ picture" tile's index in the grid.
      def add_tile : Int32
        @choices.size
      end

      def add_tile?(index : Int32) : Bool
        index == add_tile
      end

      # Whether the arrow keys rest on "+ picture" (frame pics-keys-a), so
      # Enter opens the browser and Place does nothing. `chosen` is nil then.
      def add_tile_chosen? : Bool
        !@choices.empty? && @selected == add_tile
      end

      def rows : Int32
        (tiles + COLUMNS - 1) // COLUMNS
      end

      # The tile indexes drawn now, in grid order; the last tile may be the
      # "+ picture" tile.
      def visible : Range(Int32, Int32)
        first = @scroll_row * COLUMNS
        first...(Math.min(first + VISIBLE_ROWS * COLUMNS, tiles))
      end

      # How many tiles lie below the visible rows ("ship it - 4 more below
      # (scroll)").
      def more_below : Int32
        Math.max(0, tiles - (@scroll_row + VISIBLE_ROWS) * COLUMNS)
      end

      # Choose tile `index`, "+ picture" included: scrolls it into view, and
      # takes the sticker's own way of playing, because that is what its
      # caption promised. "+ picture" has no way of playing, so the last one
      # stays.
      def select!(index : Int32) : Nil
        return if @choices.empty?
        index = index.clamp(0, add_tile)
        return if index == @selected
        @selected = index
        @animation = @choices[index].animation unless add_tile?(index)
        row = index // COLUMNS
        @scroll_row = row if row < @scroll_row
        @scroll_row = row - VISIBLE_ROWS + 1 if row >= @scroll_row + VISIBLE_ROWS
      end

      # Arrow keys: a step across or down the grid. Stops at the ends, and
      # a step down into a short last row lands on its last tile. The last
      # tile is "+ picture" (PICTURE-KEYS, frame pics-keys-a).
      def move!(dcol : Int32, drow : Int32) : Nil
        return if @choices.empty?
        target = @selected + dcol + drow * COLUMNS
        if drow > 0 && target > add_tile && @selected // COLUMNS < rows - 1
          target = add_tile
        end
        select!(target)
      end

      # The wheel over the grid: rows scroll without moving the choice.
      def scroll!(delta : Int32) : Nil
        @scroll_row = (@scroll_row + delta).clamp(0, Math.max(0, rows - VISIBLE_ROWS))
      end

      # A picture just added (frame pic-4-still-added): it joins the grid
      # after the other stickers, before the "+ picture" tile, and is chosen.
      def add!(choice : Choice) : Nil
        @choices << choice
        index = @choices.size - 1
        @selected = -1
        select!(index)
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
