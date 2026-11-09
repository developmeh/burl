module PlantUML::Description
  # Text measured as 1.2026.8 measures it for Svek, to the sixth decimal of
  # an inch that the `.dot` text prints (formal-spec 12 S5). It is the
  # table's measure (`Render::TableMeasure`) with each Noto Sans glyph's
  # advance in 16.16 fixed point, rounded to the nearest, a tie going up.
  # Measured 2026-11-08 on 23 captured `.dot` widths:
  #
  # - regular, ceil: all 14 (c4-ctx1 to ctx3, p1 to p5, q1 to q6). The
  #   table's exact sum misses 7, round misses 4, floor misses 7. Sixteen
  #   `A`s at 14 pt make 3.024101 inches, ceil's figure, against 3.024099
  #   exact and 3.024097 round. That "round" was not per-glyph half up,
  #   which gives ceil's 3.024101 here (measure-regular-a16 is green under
  #   it; see below);
  # - bold, round: all 3 (b1 to b3, headings at 16 pt). The exact sum
  #   misses 2, ceil misses 3, floor misses 2;
  # - italic, round: all 4 stereotypes at 12 pt that set a box's width
  #   (`«person»`, `«system»`, `«external_person»`, `«external_system»`).
  #   The exact sum misses 2, ceil 3, floor 3.
  #
  # "To the nearest" is Java's `Math.round`, a tie going up, and not
  # Crystal's `round`, a tie going to even. Italic `a` at 12 is exactly
  # 446,696.5 units of 1/65536: over burl-support's 28 italic technology
  # widths (`a`, `e` and `J`, 12 to 64 of each; 2026-11-08), half up
  # matches all 28, and ties-to-even misses all 10 `a`s, short by 8e-6
  # inch at 40 and over.
  #
  # The regular rule was ceil until the first regular text off 14 pt
  # (lane-c4deploy, 2026-11-08). At 14 pt no ASCII glyph's advance has a
  # fraction in (0, 0.5) of a unit, so ceil and half up agree on every one,
  # and the 14 captures above could not tell them apart. At 12 pt 57 ASCII
  # glyphs do. Over 14 descriptions in `<size:12>` that set a System's width
  # (measure-regular12: `Ubuntu 16.04 LTS`, runs of `a`, `J`, `m`, digits
  # and others), half up matches all 14 and ceil 5.
  #
  # The difference from the table is under 1e-5 px a glyph, below what a
  # page's three decimals show, so a sequence diagram keeps the table's
  # measure and never moves for this. Why Java rounds this way was not read.
  class SvekMeasure < Render::TextMeasure
    UNIT = 65536.0

    def initialize(@table : Render::TableMeasure = Render::TableMeasure.default)
    end

    def width(text : String, size : Float64, bold : Bool = false, mono : Bool = false, italic : Bool = false) : Float64
      w = @table.width(text, size, bold, mono, italic)
      return w if mono
      drawn = Render::Text.as_drawn(text)
      return w if PDF::Shape.shaped?(drawn)
      font = italic ? Render::NOTO_SANS_ITALIC : Render::NOTO_SANS
      scale = @table.scale(size, font)
      exact = 0.0
      fixed = 0.0_f32
      drawn.each_char do |c|
        adv = font.advances[c.ord]? || return w
        v = adv * scale
        exact += v
        fixed += ((v * UNIT + 0.5).floor / UNIT).to_f32
      end
      w - exact + fixed.to_f64
    end

    def ascent(size : Float64, mono : Bool = false) : Float64
      @table.ascent(size, mono)
    end

    def descent(size : Float64, mono : Bool = false) : Float64
      @table.descent(size, mono)
    end

    def covers?(c : Char, mono : Bool = false) : Bool
      @table.covers?(c, mono)
    end

    def notdef_width(size : Float64, bold : Bool = false) : Float64
      @table.notdef_width(size, bold)
    end
  end
end
