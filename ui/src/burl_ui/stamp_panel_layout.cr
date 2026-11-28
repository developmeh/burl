module Burl
  module UI
    # Where the stamp panel's parts sit (plan 1857 STAMPS S1b, frames
    # "stamp-picker-a-docked" and "stamp-s1-panel"), as pure arithmetic over
    # the panel's top-left corner: the draw and the click both ask here, so
    # what is drawn is what is hit, and a spec can point at it with no window.
    module StampPanelLayout
      alias Rect = {Int32, Int32, Int32, Int32}

      W      = 250
      PAD    =   8
      TILE_W =  74
      TILE_H =  60
      GAP    =   6
      GRID_H = 2 * TILE_H + GAP
      ROW_H  = 20
      # Size, a label over a minus, a value and a plus (design F: where a
      # sticker goes is the drop, so along and down went).
      GROUP_W  = 78
      BUTTON_W = 70
      BUTTON_H = 24
      STEP_W   = 18
      GRID_TOP = 28
      # The caption row (plan 1857 S1d, frame pic-1-tile, Paul 2026-11-27:
      # "Yes, as drawn, with all four choices"): a label and a one-line field
      # under the tile's label line, for every sticker.
      CAPTION_ROW = 26
      CAPTION_X   = 62
      H           = GRID_TOP + GRID_H + 4 + 22 + CAPTION_ROW + 28 + 44 + BUTTON_H + PAD

      enum Target
        None
        Inside
        Tile
        Caption
        Once
        Perpetual
        SizeDown
        SizeUp
        Place
        Cancel
      end

      def self.title_y(py : Int32) : Int32
        py + 8
      end

      def self.grid_top(py : Int32) : Int32
        py + GRID_TOP
      end

      # Tile `slot` (0 to 5, row by row) of the grid as drawn.
      def self.tile(px : Int32, py : Int32, slot : Int32) : Rect
        {px + PAD + (slot % StampPanel::COLUMNS) * (TILE_W + GAP),
         grid_top(py) + (slot // StampPanel::COLUMNS) * (TILE_H + GAP), TILE_W, TILE_H}
      end

      def self.caption_y(py : Int32) : Int32
        grid_top(py) + GRID_H + 4
      end

      # The caption row's top: under the tile's label line.
      def self.words_y(py : Int32) : Int32
        caption_y(py) + 22
      end

      # The caption field.
      def self.words(px : Int32, py : Int32) : Rect
        {px + CAPTION_X, words_y(py) + 2, W - PAD - CAPTION_X, ROW_H}
      end

      def self.plays_y(py : Int32) : Int32
        words_y(py) + CAPTION_ROW
      end

      def self.once(px : Int32, py : Int32) : Rect
        {px + PAD + 46, plays_y(py), 48, ROW_H}
      end

      def self.perpetual(px : Int32, py : Int32) : Rect
        {px + PAD + 98, plays_y(py), 104, ROW_H}
      end

      def self.numbers_y(py : Int32) : Int32
        plays_y(py) + 28
      end

      # The two small buttons of group `g` (0, the size, is the only group).
      def self.minus(px : Int32, py : Int32, g : Int32) : Rect
        {px + PAD + g * GROUP_W, numbers_y(py) + 16, STEP_W, ROW_H}
      end

      def self.plus(px : Int32, py : Int32, g : Int32) : Rect
        {px + PAD + g * GROUP_W + GROUP_W - STEP_W - 6, numbers_y(py) + 16, STEP_W, ROW_H}
      end

      def self.buttons_y(py : Int32) : Int32
        numbers_y(py) + 44
      end

      def self.place(px : Int32, py : Int32) : Rect
        {px + PAD, buttons_y(py), BUTTON_W, BUTTON_H}
      end

      def self.cancel(px : Int32, py : Int32) : Rect
        {px + PAD + BUTTON_W + 8, buttons_y(py), BUTTON_W, BUTTON_H}
      end

      def self.in?(rect : Rect, mx : Int32, my : Int32) : Bool
        mx >= rect[0] && mx < rect[0] + rect[2] && my >= rect[1] && my < rect[1] + rect[3]
      end

      # What the point (`mx`, `my`) is on, with the grid slot for a tile.
      # `tiles` is how many tiles are drawn (a short grid has fewer than six).
      def self.hit(px : Int32, py : Int32, mx : Int32, my : Int32, tiles : Int32) : {Target, Int32}
        return {Target::None, 0} unless in?({px, py, W, H}, mx, my)
        tiles.times { |slot| return {Target::Tile, slot} if in?(tile(px, py, slot), mx, my) }
        return {Target::Caption, 0} if in?(words(px, py), mx, my)
        return {Target::Once, 0} if in?(once(px, py), mx, my)
        return {Target::Perpetual, 0} if in?(perpetual(px, py), mx, my)
        return {Target::SizeDown, 0} if in?(minus(px, py, 0), mx, my)
        return {Target::SizeUp, 0} if in?(plus(px, py, 0), mx, my)
        return {Target::Place, 0} if in?(place(px, py), mx, my)
        return {Target::Cancel, 0} if in?(cancel(px, py), mx, my)
        {Target::Inside, 0}
      end
    end
  end
end
