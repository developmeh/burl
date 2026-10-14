module PlantUML
  # A source's bytes as text, decoded the way the oracle decodes them:
  # Java's UTF-8 decoder with malformed input replaced (the JDK 18+
  # default charset; `sun.nio.cs.UTF_8.Decoder` at JDK 21). Each malformed
  # sequence becomes one U+FFFD, and the diagram is drawn with it.
  # Measured 2026-10-11 on 1.2026.3: `A -> B : x<bytes>y` draws `x�y`
  # (textLength 26.507) and exits 0, in pipe and file mode alike, for
  # `ED A0 80` (a surrogate, one U+FFFD for three bytes), `FF` and a lone
  # `C3` before `y`. A UTF-16 file decodes to NULs and U+FFFDs and finds
  # no `@startuml`, as the oracle does: exit 200 piped, 100 as a file.
  #
  # Crystal's own reader would split some of these differently (it never
  # takes three bytes for one surrogate), and every replacement is drawn
  # and measured, so the lengths are Java's, not Crystal's.
  module SourceText
    REPLACEMENT = '�'

    def self.decode(bytes : Bytes) : String
      s = String.new(bytes)
      return s if s.valid_encoding?
      String.build(bytes.size) do |io|
        i = 0
        while i < bytes.size
          n, c = step(bytes, i)
          io << c
          i += n
        end
      end
    end

    # The sequence at `i`: how many bytes it takes and the char it is.
    private def self.step(b : Bytes, i : Int32) : {Int32, Char}
      b1 = b[i]
      left = b.size - i
      return {1, b1.unsafe_chr} if b1 < 0x80
      if 0xC2 <= b1 <= 0xDF
        return {left, REPLACEMENT} if left < 2
        return {1, REPLACEMENT} unless cont?(b[i + 1])
        return {2, (((b1.to_i & 0x1F) << 6) | (b[i + 1].to_i & 0x3F)).unsafe_chr}
      end
      if 0xE0 <= b1 <= 0xEF
        if left < 3
          return {1, REPLACEMENT} if left > 1 && malformed3_2?(b1, b[i + 1])
          return {left, REPLACEMENT}
        end
        b2, b3 = b[i + 1], b[i + 2]
        if malformed3_2?(b1, b2) || !cont?(b3)
          # `malformedN(src, 3)`
          return {(b1 == 0xE0 && b2 & 0xE0 == 0x80) || !cont?(b2) ? 1 : 2, REPLACEMENT}
        end
        cp = ((b1.to_i & 0x0F) << 12) | ((b2.to_i & 0x3F) << 6) | (b3.to_i & 0x3F)
        return {3, REPLACEMENT} if 0xD800 <= cp <= 0xDFFF
        return {3, cp.unsafe_chr}
      end
      if 0xF0 <= b1 <= 0xF7
        if left < 4
          # F5-F7 begin no sequence: Java answers `malformedForLength(1)`
          # before any other test (burl-ff, 2026-10-14: 38,660 of 2,084,520
          # fuzzed inputs differed without this line, 0 with it).
          return {1, REPLACEMENT} if b1 > 0xF4
          return {1, REPLACEMENT} if left > 1 && malformed4_2?(b1, b[i + 1])
          return {2, REPLACEMENT} if left > 2 && !cont?(b[i + 2])
          return {left, REPLACEMENT}
        end
        b2, b3, b4 = b[i + 1], b[i + 2], b[i + 3]
        cp = ((b1.to_i & 0x07) << 18) | ((b2.to_i & 0x3F) << 12) | ((b3.to_i & 0x3F) << 6) | (b4.to_i & 0x3F)
        if !cont?(b2) || !cont?(b3) || !cont?(b4) || !(0x10000 <= cp <= 0x10FFFF)
          # `malformedN(src, 4)`
          return {1, REPLACEMENT} if b1 > 0xF4 || malformed4_2?(b1, b2)
          return {cont?(b3) ? 3 : 2, REPLACEMENT}
        end
        return {4, cp.unsafe_chr}
      end
      # A continuation byte, C0, C1 or F8-FF.
      {1, REPLACEMENT}
    end

    private def self.cont?(b : UInt8) : Bool
      b & 0xC0 == 0x80
    end

    private def self.malformed3_2?(b1 : UInt8, b2 : UInt8) : Bool
      (b1 == 0xE0 && b2 & 0xE0 == 0x80) || !cont?(b2)
    end

    private def self.malformed4_2?(b1 : UInt8, b2 : UInt8) : Bool
      (b1 == 0xF0 && (b2 < 0x90 || b2 > 0xBF)) || (b1 == 0xF4 && b2 & 0xF0 != 0x80) || !cont?(b2)
    end
  end
end
