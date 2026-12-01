require "raylib-cr"
require "./image_header"

module Burl
  module UI
    # The one way burl-ui hands bytes to raylib's decoder.
    #
    # `LoadImageFromMemory` allocates the whole decoded image before it
    # returns, so a pixel cap applied to what came back protects the driver
    # and not this process: a small file can declare an image of gigabytes.
    # `load` reads the size the header declares (`ImageHeader`) and does not
    # call the decoder when it is over the cap or cannot be read. Every
    # image decode in burl-ui goes through here, and a spec reads the
    # sources to hold that.
    module ImageDecode
      alias Loader = Proc(String, Bytes, Raylib::Image)

      # What actually decodes. A spec swaps it to count the calls.
      class_property loader : Loader = ->(hint : String, raw : Bytes) {
        Raylib.load_image_from_memory(hint, raw.to_unsafe, raw.size)
      }

      # The decoded image, or nil when it was refused without decoding.
      # A decoder that fails still answers an image whose `data` is null.
      def self.load(hint : String, raw : Bytes, max_pixels : Int64) : Raylib::Image?
        w, h = ImageHeader.dimensions(raw, hint) || return
        return if w <= 0 || h <= 0 || w * h > max_pixels
        loader.call(hint, raw)
      end
    end
  end
end
