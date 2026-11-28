require "./picture_scale"

module Burl
  module UI
    # Where a GIF's frames sit in the one texture that holds them all (plan
    # 1857 STAMPS S1d step 4, ADR-0062). Each frame is scaled to fit `CELL`
    # by `CELL`, keeping its shape, and the frames are laid row by row in
    # the smallest square-ish grid that holds them. At the cap, 60 frames,
    # that is 8 by 8 cells: 2048 by 2048 pixels, 16 MiB of RGBA.
    #
    # The `picture` shader reads the grid as `sprite_grid` (columns, rows)
    # and the frame as `sprite_frame`, so this arithmetic and the shader's
    # must agree: a frame's cell is column `index % columns`, row
    # `index // columns`, from the top left.
    #
    # Pure, so it is specced on the host; the decode and the upload around
    # it are raylib's.
    module PictureAtlas
      CELL = 256

      alias Rect = {Int32, Int32, Int32, Int32}

      # Columns and rows for `frames` frames: as many columns as the square
      # root rounded up, and as few rows as hold the rest. Never less than
      # one of each.
      def self.grid(frames : Int32) : {Int32, Int32}
        n = {frames, 1}.max
        columns = Math.sqrt(n).ceil.to_i
        {columns, (n + columns - 1) // columns}
      end

      # One cell's size for frames `width` by `height`.
      def self.cell(width : Int32, height : Int32) : {Int32, Int32}
        PictureScale.fit(width, height, CELL)
      end

      # Frame `index`'s rectangle in the atlas, for cells `cell_w` by `cell_h`.
      def self.frame_rect(index : Int32, columns : Int32, cell_w : Int32, cell_h : Int32) : Rect
        {(index % columns) * cell_w, (index // columns) * cell_h, cell_w, cell_h}
      end

      # The atlas's size in pixels.
      def self.size(frames : Int32, cell_w : Int32, cell_h : Int32) : {Int32, Int32}
        columns, rows = grid(frames)
        {columns * cell_w, rows * cell_h}
      end

      # What the atlas costs in graphics memory, as RGBA: what the texture
      # budget counts.
      def self.bytes(frames : Int32, cell_w : Int32, cell_h : Int32) : Int64
        w, h = size(frames, cell_w, cell_h)
        w.to_i64 * h * 4
      end
    end
  end
end
