require "./gif_delays"

module Burl
  module UI
    # What `+ picture` refuses, and says (plan 1857 STAMPS S1d, ADR-0062, as
    # Paul's items 3 and 6 and the coordinator's ruling of 2026-11-26 read
    # together): it refuses only what cannot be stored or played. A still
    # (PNG, JPEG, BMP) of any size is accepted here, because it is scaled and
    # re-encoded on add; it is refused only when it is not an image burl can
    # name by its first bytes. A GIF is kept as it is, so it is refused when
    # over the stored-size cap or over 60 frames.
    #
    # **Pure, with no raylib in it.** Whether a still then *decodes* is the
    # add's own answer, and it says the same words (`UNREADABLE`).
    module PictureCaps
      MAX_GIF_BYTES  = 1024 * 1024
      MAX_GIF_FRAMES = 60

      enum Format
        Png
        Jpeg
        Bmp
        Gif
      end

      # The format the file's first bytes name, or nil.
      def self.format(bytes : Bytes) : Format?
        if bytes.size >= 8 && bytes[0, 8] == Bytes[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
          Format::Png
        elsif bytes.size >= 3 && bytes[0, 3] == Bytes[0xFF, 0xD8, 0xFF]
          Format::Jpeg
        elsif bytes.size >= 2 && bytes[0, 2] == Bytes[0x42, 0x4D]
          Format::Bmp
        elsif bytes.size >= 6 && String.new(bytes[0, 3]) == "GIF" && {"87a", "89a"}.includes?(String.new(bytes[3, 3]))
          Format::Gif
        end
      end

      # The footer line for a file that is not added, or nil when it is.
      def self.refusal(name : String, bytes : Bytes) : String?
        case format(bytes)
        in Nil
          unreadable(name)
        in Format::Png, Format::Jpeg, Format::Bmp
          nil
        in Format::Gif
          return "#{prefix(name)} is over 1 MiB" if bytes.size > MAX_GIF_BYTES
          frames = GifDelays.read(bytes).try(&.frames) || 0
          return unreadable(name) if frames == 0
          "#{prefix(name)} has more than #{MAX_GIF_FRAMES} frames" if frames > MAX_GIF_FRAMES
        end
      end

      # The same words for a still that was named by its bytes and then did
      # not decode.
      def self.unreadable(name : String) : String
        "#{prefix(name)} could not be read as an image"
      end

      private def self.prefix(name : String) : String
        "picture not added: #{name}"
      end
    end
  end
end
