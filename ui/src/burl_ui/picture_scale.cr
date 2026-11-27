module Burl
  module UI
    # How big a still sticker's stored copy is (plan 1857 STAMPS S1d, ADR-0062
    # as the coordinator revised it on 2026-11-26): a PNG, JPEG or BMP added
    # with `+ picture` is scaled to fit `MAX_SIDE` by `MAX_SIDE`, keeping its
    # shape, and is never made larger.
    #
    # Pure, so the arithmetic is specced on the host; the decode and the
    # re-encode around it are `PictureStill`'s.
    module PictureScale
      MAX_SIDE = 512

      # The size to scale a `width` by `height` picture to, or the same size
      # when it already fits. A side is never less than 1.
      def self.fit(width : Int32, height : Int32, max : Int32 = MAX_SIDE) : {Int32, Int32}
        return {width, height} if width <= max && height <= max
        scale = max / {width, height}.max.to_f
        w = {(width * scale).round.to_i, 1}.max
        h = {(height * scale).round.to_i, 1}.max
        {w, h}
      end

      def self.fits?(width : Int32, height : Int32, max : Int32 = MAX_SIDE) : Bool
        width <= max && height <= max
      end
    end
  end
end
