require "./spec_helper"
require "raylib-compose/raylib_adapter"

# `RaylibCompose.measure_prefixes` (plan 1509, the long note's first click)
# claims to answer, for every prefix of a string, the exact `Int32` that
# measuring that prefix with `MeasureTextEx` answers. The reading view's
# caret stops are built from it (`App#row_read_stops`), so one pixel of
# disagreement puts a click on the wrong character.
#
# These examples ask the real `MeasureTextEx`, linked from the pinned
# raylib, about every prefix. The font is built by hand, because
# `MeasureTextEx` reads only the glyph table and the texture's id, so no
# window or GL context is needed. Its advances and rectangles are chosen
# to reach each of raylib's branches: fractional scales, zero advances (the
# rectangle-and-offset fallback), codepoints outside the atlas (the '?'
# fallback), multi-byte characters, newlines and non-zero spacing.

private SPEC_CODEPOINTS = (32..126).to_a + [0xE9, 0x2014]

# Every seventh codepoint has no advance, so raylib falls back to its
# rectangle's width plus its x offset: 'F', '#', '*', '1', '?', 'M', 'T',
# 'b', 'i', 'p', 'w' and '~' among them.
private def spec_font(base_size : Int32, texture_id : UInt32 = 1_u32) : Raylib::Font
  count = SPEC_CODEPOINTS.size
  glyphs = Pointer(Raylib::GlyphInfo).malloc(count)
  recs = Pointer(Raylib::Rectangle).malloc(count)
  SPEC_CODEPOINTS.each_with_index do |cp, i|
    advance = cp % 7 == 0 ? 0 : 5 + (cp * 37) % 9
    glyphs[i] = Raylib::GlyphInfo.new(value: cp, offset_x: cp % 3, offset_y: 0, advance_x: advance)
    recs[i] = Raylib::Rectangle.new(x: 0_f32, y: 0_f32, width: 4.25_f32 + (cp % 5) * 0.5_f32, height: 20_f32)
  end
  Raylib::Font.new(base_size: base_size, glyph_count: count, glyph_padding: 0,
    texture: Raylib::Texture2D.new(id: texture_id, width: 1, height: 1, mipmaps: 1, format: 0),
    recs: recs, glyphs: glyphs)
end

private SPEC_TEXTS = [
  "a",
  "Hello, world",
  "the quick brown fox jumps over the lazy dog",
  "FM#*1?Tbipw~ zero advances",
  "café — naïve", # é and the dash are in the atlas, ï is not
  "line one\nlonger line two\nx",
  "\nafter a leading newline",
  "  leading and trailing  ",
]

private def one_by_one(font : Raylib::Font, text : String, size : Int32, spacing : Float32) : Array(Int32)
  (1..text.size).map { |n| Raylib.measure_text_ex(font, text[0, n], size.to_f32, spacing).x.round.to_i }
end

describe "RaylibCompose.measure_prefixes" do
  it "answers what MeasureTextEx answers for every prefix, at every size, base and spacing" do
    compared = 0
    fractional = 0
    [20, 32].each do |base|
      font = spec_font(base)
      [10, 13, 18, 20, 31].each do |size|
        [0_f32, 1_f32, 1.5_f32, 2.75_f32].each do |spacing|
          SPEC_TEXTS.each do |text|
            expected = one_by_one(font, text, size, spacing)
            got = RaylibCompose.measure_prefixes(font, text, size, spacing)
            {base, size, spacing, text, got}.should eq({base, size, spacing, text, expected})
            compared += expected.size
            fractional += (1..text.size).count do |n|
              x = Raylib.measure_text_ex(font, text[0, n], size.to_f32, spacing).x
              x != x.round
            end
          end
        end
      end
    end
    # The fixture fired: thousands of prefixes, and the rounding mattered
    # for many of them, so a copy that drifted by a fraction would show.
    compared.should be > 5_000
    fractional.should be > 1_000
  end

  it "reaches the zero-advance fallback, which a copy without it would get wrong" do
    font = spec_font(20)
    # 'F' (70) has no advance: its width is its rectangle (4.25) plus its
    # x offset (70 % 3 = 1), not zero.
    Raylib.measure_text_ex(font, "F", 20_f32, 0_f32).x.should eq(5.25_f32)
    RaylibCompose.measure_prefixes(font, "F", 20, 0_f32).should eq([5])
  end

  it "is empty for an empty string" do
    RaylibCompose.measure_prefixes(spec_font(20), "", 18, 1_f32).should eq([] of Int32)
  end

  it "answers zero for every prefix in a font with no texture, as MeasureTextEx does" do
    font = spec_font(20, texture_id: 0_u32)
    text = "no texture"
    RaylibCompose.measure_prefixes(font, text, 18, 1_f32).should eq(one_by_one(font, text, 18, 1_f32))
    RaylibCompose.measure_prefixes(font, text, 18, 1_f32).should eq([0] * text.size)
  end
end
