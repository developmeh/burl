require "raylib-cr"
require "./picture_caps"
require "./image_decode"
require "./picture_scale"

module Burl
  module UI
    # Preparing a still for `+ picture` (plan 1857 STAMPS S1d, ADR-0062 as
    # the coordinator revised it on 2026-11-26): the file is decoded, scaled
    # to fit 512 by 512 (`PictureScale`) and re-encoded, PNG when it has any
    # transparency and JPEG otherwise, and that copy is what is stored as the
    # sticker's picture. A 4 MB phone photo becomes tens of kilobytes, so the
    # notebook carries no megabytes for a sticker drawn at about 44 pixels.
    #
    # Image work only, with no window and no GL: raylib's decode, resize and
    # encode run on the CPU, so this is specced where `TextureCache`'s own
    # decode is. It is also a wait, proportional to the photo, which the
    # caller must not spend inside a frame that has to draw (the bench's
    # 12-megapixel arm is what measures it).
    module PictureStill
      # A photo past this many pixels is refused rather than decoded: raylib
      # holds the whole decoded image, and a small file can declare a huge one.
      MAX_PIXELS = 100_000_000_i64

      record Prepared, bytes : Bytes, format : PictureCaps::Format, width : Int32, height : Int32

      # The stored copy of `bytes`, or nil when it is not a still burl can
      # decode (not an image, a GIF, truncated, or absurdly large).
      def self.prepare(bytes : Bytes) : Prepared?
        format = PictureCaps.format(bytes)
        return if format.nil? || format.gif?
        image = ImageDecode.load(extension(format), bytes, MAX_PIXELS) || return
        return if image.data.null?
        if image.width <= 0 || image.height <= 0 || image.width.to_i64 * image.height.to_i64 > MAX_PIXELS
          Raylib.unload_image(image)
          return
        end
        w, h = PictureScale.fit(image.width, image.height)
        Raylib.image_resize(pointerof(image), w, h) unless w == image.width && h == image.height
        out_format = transparent?(image) ? PictureCaps::Format::Png : PictureCaps::Format::Jpeg
        encoded = encode(image, out_format)
        result = Prepared.new(encoded, out_format, image.width, image.height)
        Raylib.unload_image(image)
        result
      end

      private def self.extension(format : PictureCaps::Format) : String
        case format
        in .png?  then ".png"
        in .jpeg? then ".jpg"
        in .bmp?  then ".bmp"
        in .gif?  then ".gif"
        end
      end

      # Whether any pixel is not fully opaque, read off the (already scaled,
      # so at most 512 by 512) pixels.
      private def self.transparent?(image : Raylib::Image) : Bool
        colors = Raylib.load_image_colors(image)
        count = image.width * image.height
        found = false
        count.times do |i|
          if colors[i].a < 255
            found = true
            break
          end
        end
        Raylib.unload_image_colors(colors)
        found
      end

      # The encoded file. raylib 6.0's `ExportImageToMemory` writes PNG only
      # (rtextures.c: any other type returns NULL with a size of 0), so a JPEG
      # goes through `ExportImage` (stb's writer at quality 90) into a
      # temporary file that is read back and removed. raylib-cr declares
      # `ExportImageToMemory` with four parameters, one more than raylib.h's
      # three: the third is the size out-parameter and the declared fourth is
      # never read by C, so the call is made as raylib.h spells it.
      private def self.encode(image : Raylib::Image, format : PictureCaps::Format) : Bytes
        if format.png?
          size = 0_i32
          ptr = Raylib.export_image_to_memory(image, ".png", pointerof(size).as(UInt8*), 0)
          copy = Bytes.new(size)
          ptr.copy_to(copy.to_unsafe, size)
          Raylib.mem_free(ptr.as(Void*))
          return copy
        end
        # raylib writes the file with its own mode, so it goes in a directory
        # only this user can enter (plan 2542, ATREST L4).
        Burl::PrivateTemp.within(Dir.tempdir, "still#{extension(format)}", "burl-picture") do |path|
          # raylib logs "FILEIO: [<path>] File saved successfully" at INFO,
          # naming this temporary file: noise in a person's terminal, and a
          # render log that differs on every run (found recording
          # stamp-picture-still-added). Quiet for the one call, then back to
          # raylib's default, INFO, which burl never changes.
          Raylib.set_trace_log_level(Raylib::TraceLogLevel::Warning)
          saved = Raylib.export_image?(image, path)
          Raylib.set_trace_log_level(Raylib::TraceLogLevel::Info)
          raise IO::Error.new("raylib could not write #{path}") unless saved
          File.read(path).to_slice
        end
      end
    end
  end
end
