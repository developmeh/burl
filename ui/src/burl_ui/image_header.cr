require "./picture_caps"

module Burl
  module UI
    # The size an image's own header declares, read without decoding it.
    #
    # `LoadImageFromMemory` allocates the whole decoded image before it
    # returns, and a small file can declare a very large one (a 200 KB PNG of
    # one colour can declare 30000 by 30000, which is 3.6 GB of pixels). The
    # binding has no header-only probe, so this reads the few header bytes
    # the four formats `PictureCaps.format` names put the size in, and
    # `TextureCache` refuses on it before the decoder is asked.
    #
    # Pure, with no raylib in it. nil means the size could not be read here:
    # the bytes name no format of the four, or the header is cut short. The
    # caller treats a cut-short header of a *named* format as undecodable,
    # since the decoder would refuse it too, and an unnamed format as
    # unprobed (raylib also decodes TGA, PSD and others, which this does not
    # read).
    module ImageHeader
      # Width and height as the header declares them, or nil.
      def self.dimensions(bytes : Bytes) : {Int64, Int64}?
        case PictureCaps.format(bytes)
        in Nil                       then nil
        in PictureCaps::Format::Png  then png(bytes)
        in PictureCaps::Format::Jpeg then jpeg(bytes)
        in PictureCaps::Format::Bmp  then bmp(bytes)
        in PictureCaps::Format::Gif  then gif(bytes)
        end
      end

      # IHDR is always the first chunk: 8 signature bytes, a 4-byte length,
      # "IHDR", then width and height as big-endian 32-bit integers.
      private def self.png(b : Bytes) : {Int64, Int64}?
        return unless b.size >= 24 && String.new(b[12, 4]) == "IHDR"
        {be32(b, 16), be32(b, 20)}
      end

      # The first start-of-frame marker (SOF0-SOF15, bar the three that are
      # not frames: DHT C4, JPG C8, DAC CC) carries height then width.
      private def self.jpeg(b : Bytes) : {Int64, Int64}?
        i = 2
        while i + 4 <= b.size
          return unless b[i] == 0xFF
          marker = b[i + 1]
          if marker == 0xFF
            i += 1
          elsif marker == 0x01 || (0xD0 <= marker <= 0xD9)
            i += 2
          else
            len = (b[i + 2].to_i << 8) | b[i + 3]
            if 0xC0 <= marker <= 0xCF && marker != 0xC4 && marker != 0xC8 && marker != 0xCC
              return unless i + 9 <= b.size
              return {((b[i + 7].to_i64 << 8) | b[i + 8]), ((b[i + 5].to_i64 << 8) | b[i + 6])}
            end
            return if len < 2
            i += 2 + len
          end
        end
        nil
      end

      # BITMAPCOREHEADER (12 bytes) has 16-bit sizes; every later header has
      # signed 32-bit ones, where a negative height means top-down.
      private def self.bmp(b : Bytes) : {Int64, Int64}?
        return unless b.size >= 26
        if le32(b, 14) == 12
          {le16(b, 18), le16(b, 20)}
        else
          return unless b.size >= 26
          w = le32(b, 18).to_i32!.to_i64
          h = le32(b, 22).to_i32!.to_i64
          {w.abs, h.abs}
        end
      end

      private def self.gif(b : Bytes) : {Int64, Int64}?
        return unless b.size >= 10
        {le16(b, 6), le16(b, 8)}
      end

      # The formats raylib decodes through stb_image, whatever the file's own
      # magic: raylib picks the stb branch by this hint, and stb then sniffs.
      STB_HINTS = {".png", ".bmp", ".tga", ".jpg", ".jpeg", ".gif", ".psd", ".hdr", ".pic", ".pnm", ".ppm", ".pgm"}

      # The size the decoder raylib would pick for `hint` will allocate, read
      # from the header, or nil when it cannot be read cheaply and surely.
      # nil is a refusal: the caller does not decode what it cannot size.
      #
      # Probed: PNG, JPEG, BMP, GIF, PSD, HDR, PNM (P5 and P6), TGA, QOI,
      # DDS. Not probed, so refused: PIC, KTX, PKM, PVR, ASTC (GPU and
      # legacy formats whose headers are not read here), and any extension
      # raylib has no decoder for.
      def self.dimensions(bytes : Bytes, hint : String) : {Int64, Int64}?
        ext = hint.downcase
        return qoi(bytes) if ext == ".qoi"
        return dds(bytes) if ext == ".dds"
        return unless STB_HINTS.includes?(ext)
        return dimensions(bytes) if PictureCaps.format(bytes)
        return psd(bytes) if starts?(bytes, "8BPS")
        return hdr(bytes) if starts?(bytes, "#?RADIANCE") || starts?(bytes, "#?RGBE")
        return pnm(bytes) if bytes.size >= 3 && bytes[0] == 0x50 && (bytes[1] == 0x35 || bytes[1] == 0x36)
        return if bytes.size >= 4 && bytes[0, 4] == Bytes[0x53, 0x80, 0xF6, 0x34]
        tga(bytes)
      end

      private def self.starts?(b : Bytes, text : String) : Bool
        b.size >= text.bytesize && b[0, text.bytesize] == text.to_slice
      end

      private def self.psd(b : Bytes) : {Int64, Int64}?
        return unless b.size >= 22
        {be32(b, 18), be32(b, 14)}
      end

      private def self.qoi(b : Bytes) : {Int64, Int64}?
        return unless starts?(b, "qoif") && b.size >= 12
        {be32(b, 4), be32(b, 8)}
      end

      private def self.dds(b : Bytes) : {Int64, Int64}?
        return unless starts?(b, "DDS ") && b.size >= 20
        {le32(b, 16), le32(b, 12)}
      end

      # TGA has no magic, so this is the last guess for the stb hints: the
      # 18-byte header's width and height, which stb also reads if it decodes.
      private def self.tga(b : Bytes) : {Int64, Int64}?
        return unless b.size >= 18
        {le16(b, 12), le16(b, 14)}
      end

      # "-Y height +X width" is the only orientation stb reads, on the line
      # after the header's blank line.
      private def self.hdr(b : Bytes) : {Int64, Int64}?
        head = String.new(b[0, {b.size, 1024}.min])
        blank = head.index("\n\n") || return
        line = head[(blank + 2)..].lines.first? || return
        t = line.split
        return unless t.size == 4 && t[0] == "-Y" && t[2] == "+X"
        h = t[1].to_i64? || return
        w = t[3].to_i64? || return
        {w, h}
      end

      private def self.pnm(b : Bytes) : {Int64, Int64}?
        i = 2
        nums = [] of Int64
        while nums.size < 2 && i < b.size
          c = b[i]
          if c == 0x23
            while i < b.size && b[i] != 0x0A
              i += 1
            end
          elsif c == 0x20 || (0x09 <= c <= 0x0D)
            i += 1
          elsif 0x30 <= c <= 0x39
            n = 0_i64
            while i < b.size && 0x30 <= b[i] <= 0x39
              n = n * 10 + (b[i] - 0x30)
              return if n > 0xFFFFFFFF
              i += 1
            end
            nums << n
          else
            return
          end
        end
        {nums[0], nums[1]} if nums.size == 2
      end

      private def self.be32(b : Bytes, at : Int32) : Int64
        (b[at].to_i64 << 24) | (b[at + 1].to_i64 << 16) | (b[at + 2].to_i64 << 8) | b[at + 3].to_i64
      end

      private def self.le32(b : Bytes, at : Int32) : Int64
        b[at].to_i64 | (b[at + 1].to_i64 << 8) | (b[at + 2].to_i64 << 16) | (b[at + 3].to_i64 << 24)
      end

      private def self.le16(b : Bytes, at : Int32) : Int64
        b[at].to_i64 | (b[at + 1].to_i64 << 8)
      end
    end
  end
end
