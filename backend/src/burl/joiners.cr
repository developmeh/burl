module Burl
  # **U+200C and U+200D where they change the writing, and nowhere else**
  # (REVIEW JOINERS; Paul, 2026-12-24, option A).
  #
  # The two are part of ordinary writing: the joiner makes one picture of
  # several emoji, and the non-joiner separates two letters that would
  # otherwise join, as in Persian. Anywhere else they cannot be seen, and
  # two names that look alike would not match, so they are dropped. Every
  # place that cleans a title or a name asks here.
  #
  # The rules are RFC 5892 appendix A's for domain names (A.1 and A.2), and
  # emoji, which that document does not cover. Joining type is taken from
  # the ranges below rather than a table of every letter: the letters of
  # the joining scripts, less those that join on one side or on neither.
  module Joiners
    ZWNJ = '\u200C'
    ZWJ  = '\u200D'

    # Canonical combining class 9.
    VIRAMAS = Set{
      0x094D, 0x09CD, 0x0A4D, 0x0ACD, 0x0B4D, 0x0BCD, 0x0C4D, 0x0CCD, 0x0D3B, 0x0D3C, 0x0D4D, 0x0DCA,
      0x0E3A, 0x0EBA, 0x0F84, 0x1039, 0x103A, 0x1714, 0x1734, 0x17D2, 0x1A60, 0x1B44, 0x1BAA, 0x1BAB,
      0x1BF2, 0x1BF3, 0x2D7F, 0xA806, 0xA8C4, 0xA953, 0xA9C0, 0xAAF6, 0xABED, 0x10A3F, 0x11046,
      0x1107F, 0x110B9, 0x11133, 0x11134, 0x111C0, 0x11235, 0x112EA, 0x1134D, 0x11442, 0x114C2,
      0x115BF, 0x1163F, 0x116B6, 0x1172B, 0x11839, 0x1193D, 0x1193E, 0x119E0, 0x11A34, 0x11A47,
      0x11A99, 0x11C3F, 0x11D44, 0x11D45, 0x11D97,
    }

    # Letters of the joining scripts: Arabic, Syriac, N'Ko, Mandaic,
    # Mongolian, Adlam and Hanifi Rohingya.
    JOINING = [
      0x0620..0x064A, 0x066E..0x06D3, 0x06D5..0x06D5, 0x06EE..0x06EF, 0x06FA..0x06FC, 0x06FF..0x06FF,
      0x0710..0x0710, 0x0712..0x072F, 0x074D..0x077F, 0x07CA..0x07EA, 0x0840..0x0858, 0x08A0..0x08C9,
      0x1807..0x1807, 0x1820..0x1878, 0x1887..0x18A8, 0x18AA..0x18AA, 0x10D00..0x10D23, 0x1E900..0x1E943,
    ]

    # Of those, the ones that join on neither side.
    NOT_JOINING = Set{0x0621, 0x0674, 0x06D4, 0x0855}

    # And the ones that join only the letter before them.
    RIGHT_ONLY = [
      0x0622..0x0625, 0x0627..0x0627, 0x0629..0x0629, 0x062F..0x0632, 0x0648..0x0648, 0x0671..0x0673,
      0x0675..0x0677, 0x0688..0x0699, 0x06C0..0x06C0, 0x06C3..0x06CB, 0x06CD..0x06CD, 0x06CF..0x06CF,
      0x06D2..0x06D3, 0x06D5..0x06D5, 0x06EE..0x06EF, 0x0710..0x0710, 0x0715..0x0719, 0x071E..0x071E,
      0x0728..0x0728, 0x072A..0x072A, 0x072C..0x072C, 0x072F..0x072F, 0x074D..0x074D, 0x0759..0x075B,
      0x076B..0x076C, 0x0771..0x0771, 0x0773..0x0774, 0x0778..0x0779, 0x0846..0x0847, 0x0849..0x0849,
      0x0854..0x0854, 0x0856..0x0858, 0x08AA..0x08AC, 0x08AE..0x08AE, 0x08B1..0x08B2, 0x08B9..0x08B9,
    ]

    # Where the pictures an emoji joiner sits between live.
    PICTURES = [0x2194..0x21FF, 0x2300..0x23FF, 0x2600..0x27BF, 0x2B00..0x2BFF, 0x1F000..0x1FAFF]

    def self.joiner?(char : Char) : Bool
      char == ZWNJ || char == ZWJ
    end

    # `text` without the joiners that do nothing. Text with none comes back
    # as it is.
    def self.tidy(text : String) : String
      return text unless text.includes?(ZWNJ) || text.includes?(ZWJ)
      chars = text.chars
      # Judged against what is kept so far, so the answer to a second ask
      # is the same.
      kept = [] of Char
      chars.each_with_index do |char, i|
        next if joiner?(char) && !does_something?(char, kept, chars, i + 1)
        kept << char
      end
      kept.join
    end

    private def self.does_something?(joiner : Char, before : Array(Char), chars : Array(Char), after : Int32) : Bool
      last = before.last? || return false
      return true if VIRAMAS.includes?(last.ord)
      return false if after >= chars.size
      joiner == ZWJ ? between_pictures?(before, chars[after]) : between_joining?(before, chars, after)
    end

    private def self.between_pictures?(before : Array(Char), following : Char) : Bool
      # A variation selector or a skin tone belongs to the picture before it.
      base = before.reverse_each.find { |c| c.ord != 0xFE0F && !(0x1F3FB..0x1F3FF).includes?(c.ord) }
      !!base && picture?(base) && picture?(following)
    end

    private def self.picture?(char : Char) : Bool
      PICTURES.any?(&.includes?(char.ord))
    end

    # RFC 5892 A.1: a letter that joins forward, the non-joiner, a letter
    # that joins backward, with any marks between.
    private def self.between_joining?(before : Array(Char), chars : Array(Char), after : Int32) : Bool
      left = before.reverse_each.find { |c| !c.mark? } || return false
      right = chars[after..].find { |c| !c.mark? } || return false
      joins?(left) && !RIGHT_ONLY.any?(&.includes?(left.ord)) && joins?(right)
    end

    private def self.joins?(char : Char) : Bool
      code = char.ord
      JOINING.any?(&.includes?(code)) && !NOT_JOINING.includes?(code)
    end
  end
end
