require "../pdf"

module PlantUML::Render
  # A text the measure cannot size: a codepoint neither the font nor a
  # measured fallback face carries, or a run mixing a fallback glyph with
  # one Java shapes. The layout refuses rather than guess (plan 318).
  class Unmeasurable < Exception
  end

  # `U+0301`: a codepoint as a refusal names it.
  def self.codepoint(c : Char) : String
    "U+#{c.ord.to_s(16).upcase.rjust(4, '0')}"
  end

  # One font's metrics, decoded from a table that
  # `tools/font_metrics.cr` generated: one line per run of consecutive
  # codepoints, the first in hex and then each advance in font units.
  class FontMetrics
    getter family : String
    getter upem : Int32
    getter ascent : Int32
    getter descent : Int32
    # Glyph 0's advance: what Java draws for a codepoint no face in its
    # composite maps (a trailing VT in a divider label; see `DividerTile`).
    getter notdef : Int32

    def initialize(@family, @upem, @ascent, @descent, @notdef, @table : String)
    end

    def advances : Hash(Int32, Int32)
      @advances ||= decode
    end

    @advances : Hash(Int32, Int32)? = nil

    private def decode : Hash(Int32, Int32)
      map = {} of Int32 => Int32
      @table.each_line do |line|
        fields = line.split
        next if fields.empty?
        start = fields[0].to_i(16)
        fields[1..].each_with_index { |adv, i| map[start + i] = adv.to_i }
      end
      map
    end
  end

  # A face the oracle draws a glyph Noto Sans lacks from. `real_bold` is
  # true for a bold file of its own (Noto Sans CJK KR Bold): Java draws
  # bold from it as it is, where a face with no bold file is emboldened
  # like Noto Sans, `size / 32` wider per glyph (bold 😀 at 13 pt is
  # 16.504 + 0.40625; bold 中文 is 26, as regular; plan 318, note 1183).
  record FallbackFace, name : String, upem : Int32, real_bold : Bool

  # The glyphs Noto Sans lacks that the oracle draws from Noto Sans CJK KR,
  # Noto Emoji or Noto Sans Symbols 2, each with its face and advance, for
  # plain text and for bold; italic falls back as plain does.
  # `tools/font_metrics.cr --fallback` generated the table from the
  # oracle's own JVM, because fontconfig's order over the oracle's fonts
  # decides which face draws a codepoint (`font_tables_fallback.cr`).
  class FallbackTable
    getter faces : Array(FallbackFace)

    def initialize(@faces, @table : String)
    end

    # The face and advance the oracle draws `cp` with, or nil when it does
    # not draw it from one of these faces.
    def lookup(cp : Int32, bold : Bool) : {FallbackFace, Int32}?
      (bold ? decoded[1] : decoded[0])[cp]?
    end

    # Whether `cp`'s bold glyph has no outline in a face Java emboldens.
    # 1.2026.8 does not widen U+2800 in bold as it widens the rest
    # (burl-support-2's b2800, 2026-11-08), and why is unread, so the
    # measure refuses every such glyph in bold.
    def blank?(cp : Int32) : Bool
      decoded[2].includes?(cp)
    end

    @decoded : {Hash(Int32, {FallbackFace, Int32}), Hash(Int32, {FallbackFace, Int32}), Set(Int32)}? = nil

    private def decoded
      @decoded ||= begin
        plain = {} of Int32 => {FallbackFace, Int32}
        bold = {} of Int32 => {FallbackFace, Int32}
        blanks = Set(Int32).new
        @table.each_line do |line|
          fields = line.split
          next if fields.empty?
          if fields[0] == "blank"
            fields[2..].each do |run|
              first, _, last = run.partition('-')
              (first.to_i(16)..(last.empty? ? first : last).to_i(16)).each { |c| blanks << c }
            end
            next
          end
          map = fields[0] == "bold" ? bold : plain
          face = @faces[fields[1].to_i]
          fields[2..].each do |token|
            range, adv = token.split('=')
            first, _, last = range.partition('-')
            (first.to_i(16)..(last.empty? ? first : last).to_i(16)).each { |c| map[c] = {face, adv.to_i} }
          end
        end
        {plain, bold, blanks}
      end
    end
  end

  # How wide a text is drawn and how tall its lines are. The layout takes
  # one, so a caller can supply its own (burl, later); `TableMeasure` is
  # the default.
  abstract class TextMeasure
    abstract def width(text : String, size : Float64, bold : Bool = false, mono : Bool = false, italic : Bool = false) : Float64
    abstract def ascent(size : Float64, mono : Bool = false) : Float64
    abstract def descent(size : Float64, mono : Bool = false) : Float64
    abstract def covers?(c : Char, mono : Bool = false) : Bool
    abstract def notdef_width(size : Float64, bold : Bool = false) : Float64

    # 1.2026.8 makes every run of text at least 10 high: `if (h < 10) h = 10;`
    # in `AtomText.calculateDimensionSlow` (AtomText.java:179-181, read at
    # 149874a). The run's baseline stays its ascent below its top
    # (AtomText.java:211-215), so the 10 is all below it. Below about 7.34
    # points that is more than the font's descent (11 S6).
    MIN_RUN_HEIGHT = 10.0

    def line_height(size : Float64, mono : Bool = false) : Float64
      ascent(size, mono) + depth(size, mono)
    end

    # How far a run of text reaches below its baseline: its descent, or
    # more for a run under `MIN_RUN_HEIGHT` high.
    def depth(size : Float64, mono : Bool = false) : Float64
      {descent(size, mono), MIN_RUN_HEIGHT - ascent(size, mono)}.max
    end
  end

  module Text
    # A text as the oracle draws it, before it is measured or written:
    # its en dashes as hyphens (burl-ff's W1 on slice 1, `a–b` drawn and
    # measured as `a-b`, 19.474 at 13 pt).
    def self.as_drawn(text : String) : String
      text.tr("–", "-")
    end
  end

  # Text measured as the oracle measures it, from the generated tables of
  # Noto Sans and Hack. Every rule here was measured against the
  # oracle's own `textLength`s (plan 318, *Text measurement*):
  #
  # - a width is the sum of the glyphs' advances. There is no kerning and
  #   no ligature (`AV`, `To`, `fi` and `ffl` measure unshaped);
  # - units become pixels by FreeType's 16.16 scale,
  #   `round(size × 64 × 65536 / upem) / (64 × 65536)`. That is why
  #   Alice at 14 pt is 30.7859 and not 30.786, and why a 14-pt line is
  #   19.0679;
  # - bold is synthetic, from the regular face: each non-blank glyph is
  #   `size / 32` wider (`alt` at 13 pt: 15.34 + 3 × 0.40625 = 16.5588).
  #   A combining mark is not a glyph for this (`a` followed by U+030C, an
  #   Mn, or by U+0488, an Me, is 7.6992 bold at 13 pt, the same as `a`;
  #   measured 2026-10-05). The table holds no Mc, so none is measured.
  #   Nor is an invisible format character (`FORMAT`, Cf): `x`, U+200B,
  #   `y` is 14.32 bold at 13 pt and `x`, U+2060, `y` 22.12, each the
  #   bold `xy` plus the character's own advance (burl-p8's and burl-44's
  #   probes on box titles, 1.2026.8, 2026-10-16). U+00AD, the one Cf with
  #   a visible glyph, is widened (`x`, U+00AD, `y` is 18.912);
  # - an en dash (U+2013) is measured, and drawn, as `-` (`x–y` is
  #   drawn `x-y`, 17.693 at 13 pt; see `Text.as_drawn`);
  # - italic (a participant's stereotype, `«X»`) is the italic face's own
  #   advances, not the upright ones slanted: `«a much longer stereotype
  #   than the name»` at 14 pt is 266.4608 here and 266.461 there, where
  #   the upright table gives 17.4 more (8 strings, measured 2026-10-11).
  #   The italic face has the upright's ascent and descent;
  # - a line is ascent plus descent from `hhea`.
  #
  # The fourth decimal is not always the oracle's: `lines here` at 13 pt
  # is 59.7481 here and 59.748 there. Summing in float32 does not explain
  # it (it fixed one case in six), so three decimals is the claim.
  #
  # A glyph Noto Sans lacks is measured in the face the oracle draws it
  # from, when that is Noto Sans CJK KR or Noto Emoji (`FALLBACK`), at that
  # face's own advance and scale, summed glyph by glyph as Java draws such
  # a run (`👍🏽` is 13 + 16.504 at 13 pt, and a ZWJ or U+FE0F adds
  # nothing; plan 318, note 1183). It does not change a line's height:
  # 中文 and 😀 sit on the line `hello` does. Any other face, and monospace
  # text, stays refused by name.
  class TableMeasure < TextMeasure
    def initialize(@sans : FontMetrics = NOTO_SANS, @mono : FontMetrics = HACK, @italic : FontMetrics = NOTO_SANS_ITALIC,
                   @fallback : FallbackTable = FALLBACK)
    end

    def self.default : TableMeasure
      @@default ||= new
    end

    @@default : TableMeasure? = nil

    private def font(mono : Bool) : FontMetrics
      mono ? @mono : @sans
    end

    def scale(size : Float64, font : FontMetrics) : Float64
      scale(size, font.upem)
    end

    def scale(size : Float64, upem : Int32) : Float64
      (size * 64 * 65536 / upem).round / (64.0 * 65536)
    end

    # Whether the font's own table has `c`, which is what the PNG and PDF
    # can draw. `width` measures more than this: a glyph from a fallback
    # face, which the PNG and PDF do not draw yet.
    def covers?(c : Char, mono : Bool = false) : Bool
      Text.as_drawn(c.to_s).each_char.all? { |d| font(mono).advances.has_key?(d.ord) }
    end

    # How wide Java draws a character no face in its composite maps:
    # Noto Sans's glyph 0, emboldened like any glyph with an advance
    # (VT after a divider's label is 8.206 bold at 13 pt, 1.2026.8,
    # 2026-11-07). `width` refuses such a character instead; only a
    # divider's trailing controls, which the SVG does not draw, use this.
    def notdef_width(size : Float64, bold : Bool = false) : Float64
      w = @sans.notdef * scale(size, @sans)
      bold ? w + size / 32 : w
    end

    # The Cf characters Noto Sans has an advance for, but U+00AD: bold
    # adds nothing for them. Hack's bold is not measured, so not there.
    FORMAT = [0x200B..0x200F, 0x202A..0x202E, 0x2060..0x2064, 0x2066..0x206F, 0xFEFF..0xFEFF]

    # Regional indicators and skin-tone modifiers: Noto Emoji joins them to
    # a neighbour, which a sum of advances cannot follow.
    JOINS = [0x1F1E6..0x1F1FF, 0x1F3FB..0x1F3FF]

    def width(text : String, size : Float64, bold : Bool = false, mono : Bool = false, italic : Bool = false) : Float64
      raise ArgumentError.new("no monospace italic") if mono && italic
      f = italic ? @italic : font(mono)
      units = 0
      blank = 0
      fallback = 0.0
      from = nil
      drawn = Text.as_drawn(text)
      drawn.each_char do |c|
        if adv = f.advances[c.ord]?
          units += adv
          blank += 1 if c.whitespace? || c.mark? || (!mono && FORMAT.any?(&.includes?(c.ord)))
        elsif !mono && (found = @fallback.lookup(c.ord, bold))
          face, adv = found
          if bold && !face.real_bold && @fallback.blank?(c.ord)
            raise Unmeasurable.new("a bold character whose fallback glyph has no outline: #{Render.codepoint(c)} from #{face.name}")
          end
          from ||= {c, face}
          fallback += adv * scale(size, face.upem)
          # A bold file of its own is drawn as it is, so it adds nothing.
          blank += 1 if c.whitespace? || c.mark? || (bold && face.real_bold)
        else
          raise Unmeasurable.new("#{f.family} has no glyph for U+#{c.ord.to_s(16).upcase.rjust(4, '0')} (#{c.inspect})")
        end
      end
      if from && PDF::Shape.shaped?(drawn)
        raise Unmeasurable.new("a run Java shapes, beside #{Render.codepoint(from[0])} from #{from[1].name}")
      end
      # A codepoint past U+FFFF makes `Font.getStringBounds` lay the run out
      # (`FontUtilities.isNonSimpleChar` takes any surrogate), so Noto
      # Emoji's own substitutions apply: a regional indicator pair is one
      # flag (🇰🇷 16.504, three indicators 33.008) and a skin-tone modifier
      # joins the emoji before it (👋🏽 16.504). Elsewhere the laid-out run
      # is the sum (😀😀 33.008, `a😀b` 31.792; note 1183).
      if from && (c = drawn.each_char.find { |d| JOINS.any?(&.includes?(d.ord)) })
        raise Unmeasurable.new("a run where Noto Emoji may join #{Render.codepoint(c)} to its neighbour")
      end
      w = (shaped_units(drawn, f) || units) * scale(size, f) + fallback
      bold ? w + (text.size - blank) * size / 32 : w
    end

    # A run Java shapes is as wide as its shaped glyphs (formal-spec 10;
    # plan 318 slice C), which composition can make different from the
    # sum of its characters' advances: `ӑ б̆ 1́ (д̆)` at 13 pt is 48.321
    # in 1.2026.8's own SVG, where the sum gives 48.256 (а + U+0306
    # composes to U+04D1, ten units wider than а). Nil for a run Java
    # draws glyph by glyph, for a table that is not one of the Noto faces
    # the PDF embeds, and for a run the shaper refuses: those keep the sum.
    private def shaped_units(text : String, f : FontMetrics) : Float64?
      return nil unless PDF::Shape.shaped?(text)
      face = f.same?(NOTO_SANS) ? PDF::NOTO_SANS : f.same?(NOTO_SANS_ITALIC) ? PDF::NOTO_SANS_ITALIC : return nil
      return nil if text.each_char.any? { |c| face.gid(c.ord) == 0 }
      PDF::Shape.glyphs(face, text).try(&.advance)
    rescue PDF::Shape::Refused
      nil
    end

    def ascent(size : Float64, mono : Bool = false) : Float64
      f = font(mono)
      f.ascent * scale(size, f)
    end

    def descent(size : Float64, mono : Bool = false) : Float64
      f = font(mono)
      f.descent * scale(size, f)
    end
  end
end
