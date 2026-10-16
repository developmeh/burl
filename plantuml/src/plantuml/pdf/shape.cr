require "./ttf"
require "./script_runs"

# HarfBuzz's normaliser composes and decomposes by the Unicode Character
# Database. Crystal carries the same data (Unicode 17.0.0, as HarfBuzz
# 13.2.1 does) for its own NFC/NFD, privately; these expose one step of
# it, which is what HarfBuzz's `decompose` and `compose` take.
module ::Unicode
  # :nodoc:
  def self.shape_decompose(cp : Int32) : {Int32, Int32}?
    canonical_decompositions[cp]?
  end

  # :nodoc:
  def self.shape_compose(a : Int32, b : Int32) : Int32?
    canonical_composition(a, b)
  end

  # :nodoc:
  def self.shape_ccc(cp : Int32) : Int32
    canonical_combining_class(cp).to_i
  end
end

module PlantUML::PDF
  # Where 1.2026.8's PNG puts each glyph of a text run (formal-spec 10;
  # plan 318 slice C). Java2D's `drawString` draws a run glyph by glyph at
  # the sum of the advances unless it holds a "complex" codepoint (S3);
  # then the whole run goes through `TextLayout`, which splits it into
  # script runs (S4) and shapes each with HarfBuzz, `kern` and `liga` off,
  # in the default language. `glyphs` reproduces that for the two faces
  # the PDF and PNG draw with, from their own `GDEF`, `GSUB` and `GPOS`:
  # HarfBuzz's normalisation (decompose a base-and-marks cluster, order
  # its marks, recompose what the font maps), the lookups of the enabled
  # features in index order (`ccmp`, and `locl` where a script's default
  # language system has one), then `mark` and `mkmk`. It reads only the
  # lookup kinds those fonts use, and refuses anything else by name, so a
  # run it cannot place as Java does is refused rather than drawn wrong.
  module Shape
    # A construct the shaper does not reproduce; the message names it.
    class Refused < Exception
    end

    # One glyph of a shaped run: its id, its pen-relative position in
    # font units from the run's start (y up), whether GDEF calls it a
    # mark, and the text it stands for (empty for the second and later
    # glyphs a character was split into).
    record Glyph, gid : Int32, x : Float64, y : Float64, mark : Bool, text : String

    # The shaped run: its glyphs and its advance, in font units.
    record Run, glyphs : Array(Glyph), advance : Float64

    # `FontUtilities.isComplexCharCode` (`FontUtilities.java:239-309` at
    # openjdk-21.0.12+8). Note U+11FF itself is outside (`code < 0x11ff`).
    def self.complex?(c : Int32) : Bool
      return false if c < 0x0300 || c > 0x206F
      return true if c <= 0x036F
      return false if c < 0x0590
      return true if c <= 0x06FF
      return false if c < 0x0900
      return true if c <= 0x0E7F
      return false if c < 0x0F00
      return true if c < 0x10A0
      return false if c < 0x1100
      return true if c < 0x11FF
      return false if c < 0x1780
      return true if c <= 0x17FF
      return false if c < 0x200C
      return true if c <= 0x200D
      (0x202A <= c <= 0x202E) || (0x206A <= c <= 0x206F)
    end

    # `CharToGlyphMapper.isVariationSelector` (`:100-103`).
    def self.variation_selector?(c : Int32) : Bool
      (0xFE00 <= c <= 0xFE0F) || (0xE0100 <= c <= 0xE01FF)
    end

    # Whether Java shapes this run at all (`CompositeGlyphMapper.java:214-220`).
    def self.shaped?(text : String) : Bool
      text.each_char.any? { |c| complex?(c.ord) || variation_selector?(c.ord) }
    end

    # The first codepoint that makes Java shape the run, or nil.
    def self.trigger(text : String) : Char?
      text.each_char.find { |c| complex?(c.ord) || variation_selector?(c.ord) }
    end

    # What a shaped run must not hold, because HarfBuzz treats it in a way
    # this shaper does not reproduce: a default-ignorable codepoint (hidden,
    # or joining), a variation selector (a `cmap` format 14 lookup), and
    # U+2044 (which switches on `frac`, `numr` and `dnom` around itself).
    # The list is HarfBuzz's `is_default_ignorable` (`hb-unicode.hh`).
    def self.unreproduced(c : Int32) : String?
      ignorable = c == 0x00AD || c == 0x034F || c == 0x061C || (0x115F <= c <= 0x1160) ||
                  (0x17B4 <= c <= 0x17B5) || (0x180B <= c <= 0x180F) || (0x200B <= c <= 0x200F) ||
                  (0x202A <= c <= 0x202E) || (0x2060 <= c <= 0x206F) || c == 0x3164 ||
                  (0xFE00 <= c <= 0xFE0F) || c == 0xFEFF || c == 0xFFA0 || (0xFFF0 <= c <= 0xFFF8) ||
                  (0x1BCA0 <= c <= 0x1BCA3) || (0x1D173 <= c <= 0x1D17A) || (0xE0000 <= c <= 0xE0FFF)
      return "a default-ignorable codepoint" if ignorable
      return "a fraction slash" if c == 0x2044
      nil
    end

    # The run's glyphs as Java places them, or nil when Java draws it
    # unshaped (S3) and the caller's own glyph-by-glyph placement is the
    # picture. `extra` is added to the advance of every glyph that is
    # neither a mark nor a space: Java's synthetic bold, size/32 pixels,
    # is `upem / 32` units at any size (S7).
    def self.glyphs(font : TTF, text : String, extra : Float64 = 0.0) : Run?
      return nil unless shaped?(text)
      text.each_char do |c|
        if why = unreproduced(c.ord)
          raise Refused.new("#{why}, #{Shape.codepoint(c)}, in a run Java shapes")
        end
      end
      acc = [] of Glyph
      pen = 0.0
      script_runs(text) do |part, script|
        run = harfbuzz(font, part, script, extra)
        run.glyphs.each { |g| acc << g.copy_with(x: g.x + pen) }
        pen += run.advance
      end
      Run.new(acc, pen)
    end

    # One script run as HarfBuzz shapes it, with no gate and no refusal
    # of its own: the part `tools/shape_diff.cr` compares with `hb-shape`.
    def self.harfbuzz(font : TTF, text : String, script : Int32, extra : Float64 = 0.0) : Run
      Runner.new(font, Tables.for(font), text, script, extra).shape
    end

    # How far a shaped run's width may be from the width the layout
    # measured before the run is refused. The two agree to rounding
    # whenever shaping keeps each character's advance, which composition,
    # `ccmp` and mark attachment do in Noto Sans. A run they disagree on
    # was laid out at a width Java does not draw it at.
    WIDTH_SLACK = 0.01

    # A shaped run's glyphs in pixels from its start (y down), at `em`
    # pixels per font unit. When the run has a measured width it is
    # spread to it as `PDF::FromList` spreads an unshaped run: the slack
    # is shared out between the glyphs that advance, and a mark moves with
    # the glyph before it.
    def self.place(run : Run, em : Float64, want : Float64?) : Array({Glyph, Float64, Float64})
      natural = run.advance * em
      advancing = run.glyphs.count { |g| !g.mark }
      spacing = 0.0
      if want
        slack = want - natural
        if slack.abs > WIDTH_SLACK
          raise Refused.new("a run Java shapes to #{natural.round(3)} px where the layout measured #{want.round(3)}")
        end
        spacing = slack / (advancing - 1) if advancing > 1
      end
      k = -1
      run.glyphs.map do |g|
        k += 1 unless g.mark
        {g, g.x * em + {k, 0}.max * spacing, -g.y * em}
      end
    end

    def self.codepoint(c : Char) : String
      "U+#{c.ord.to_s(16).upcase.rjust(4, '0')}"
    end

    COMMON    =  0
    INHERITED =  1
    CYRILLIC  =  8
    GREEK     = 14
    LATIN     = 25

    # `ScriptRunData.getScript`: the script of the last range starting at
    # or below `c`.
    def self.script(c : Int32) : Int32
      i = ScriptRuns::STARTS.bsearch_index { |s| s > c } || ScriptRuns::STARTS.size
      ScriptRuns::SCRIPTS[i - 1]
    end

    # `ScriptRun.next`, ported: common and inherited characters join the
    # run around them, and a closing bracket takes its opener's script.
    def self.script_runs(text : String, & : String, Int32 ->) : Nil
      chars = text.chars
      stack = [] of {Int32, Int32}
      limit = 0
      while limit < chars.size
        code = COMMON
        start = limit
        start_sp = stack.size
        while limit < chars.size
          ch = chars[limit].ord
          sc = script(ch)
          pair = sc == COMMON ? (ScriptRuns::PAIRS.index(ch) || -1) : -1
          if pair >= 0
            if pair.even?
              stack << {pair, code}
            elsif !stack.empty?
              while (top = stack.last?) && top[0] != pair & ~1
                stack.pop
              end
              if top = stack.last?
                sc = top[1]
              end
              start_sp = stack.size if stack.size < start_sp
            end
          end
          if code == sc || code <= INHERITED || sc <= INHERITED
            if code <= INHERITED && sc > INHERITED
              code = sc
              (start_sp...stack.size).each { |k| stack[k] = {stack[k][0], code} }
              start_sp = stack.size
            end
            stack.pop if pair > 0 && pair.odd? && !stack.empty?
            limit += 1
          else
            break
          end
        end
        yield chars[start...limit].join, code
      end
    end
  end
end

require "./shape/tables"
require "./shape/runner"
