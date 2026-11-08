require "./spec_helper"
require "../src/plantuml/render"

# The default measure against the oracle's own numbers: each value is a
# `textLength` (or a position it implies) read off PlantUML 1.2026.3 /
# 208af3a's SVG on 2026-10-04, printed by the oracle to four decimals.
# Plan 318, *Text measurement*.
describe PlantUML::Render::TableMeasure do
  m = PlantUML::Render::TableMeasure.default

  {
    {"Alice", 14.0, false, 30.7859},
    {"Bob", 14.0, false, 26.1799},
    {"Long Name WAVE", 14.0, false, 117.9775},
    {"Ünïcödé", 14.0, false, 54.1938},
    {"hello", 13.0, false, 29.939},
    {"hello world", 13.0, false, 68.1201},
    {"x", 13.0, false, 6.877},
    {"AV Ta fi ffl Wo yo 0123456789", 13.0, false, 179.8421},
    {"iiiiiiiiii WWWWWWWWWW", 13.0, false, 157.8202},
    {"a note line", 13.0, false, 64.0511},
    {"ref body", 12.0, false, 47.1124},
    {"alt", 13.0, true, 16.5588},
    {"ref", 13.0, true, 18.3918},
    {"divider text", 13.0, true, 73.4468},
    {"[else label]", 11.0, true, 59.2099},
    {"[kerning AV To]", 11.0, true, 83.6462},
    # burl-ff's W1 and W2 on slice 1, measured 2026-10-05: an en dash is
    # measured as `-`; a combining mark (Mn, Me) adds no bold width.
    {"a–b", 13.0, false, 19.474},
    {"x–y", 13.0, false, 17.693},
    {"a", 13.0, true, 7.6992},
    {"ǎ", 13.0, true, 7.6992},
    {"a҈", 13.0, true, 7.6992},
  }.each do |text, size, bold, want|
    it "measures #{text.inspect} at #{size}#{bold ? " bold" : ""} as the oracle does (#{want})" do
      m.width(text, size, bold).should be_close(want, 0.0001)
    end
  end

  # An invisible format character (Cf) adds no bold width, where a soft
  # hyphen, the one Cf with a visible glyph, does: box titles on 1.2026.8,
  # 2026-10-16, which prints three decimals.
  {
    {"x\u200By", 14.32},
    {"\u200Bx", 7.283},
    {"x\u202Ey", 14.32},
    {"x\u2060y", 22.12},
    {"x\u2066y", 14.32},
    {"x\uFEFFy", 14.32},
    {"x\u00ADy", 18.912},
  }.each do |text, want|
    it "measures #{text.inspect} at 13 bold as the oracle does (#{want})" do
      m.width(text, 13.0, bold: true).should be_close(want, 0.0005)
    end
  end

  # A stereotype's `«X»`, set in italic at 14 pt, read off 1.2026.3's SVG
  # on 2026-10-11. The italic face's own advances: the upright table
  # misses every one of these, by up to 17.4.
  {
    {"«X»", 20.7339},
    {"«Service»", 56.4618},
    {"«AV Ta fi ffl Wo yo»", 116.9835},
    {"«Ünïcödé»", 63.8678},
    {"«0123456789»", 90.4957},
    {"«a much longer stereotype than the name»", 266.461},
    {"«WAVE Long»", 82.5577},
    {"«x-y_z.(q)!»", 66.2618},
  }.each do |text, want|
    it "measures #{text.inspect} at 14 italic as the oracle does (#{want})" do
      m.width(text, 14.0, italic: true).should be_close(want, 0.0005)
      (m.width(text, 14.0) - want).abs.should be > 0.5
    end
  end

  it "measures the oracle's monospace banner in Hack (361.2305)" do
    m.width("Please use CSS style instead of skinparam ParticipantPadding", 10.0, mono: true).should be_close(361.2305, 0.0001)
  end

  # T1 p02: the name's baseline is 31.9659 = 10 + 7 + ascent, the head
  # 33.0679 = line + 14; a 13-pt label's baseline is 69.9649 = 52.0679 +
  # 4 + ascent, and its arrow 75.7739 = 44.0679 + 8 + line + 6.
  it "has the oracle's ascent and line height at 13 and 14 pt" do
    m.ascent(14.0).should be_close(14.9659, 0.0001)
    m.line_height(14.0).should be_close(19.0679, 0.0001)
    m.ascent(13.0).should be_close(13.897, 0.0001)
    (44.0679 + 8 + m.line_height(13.0) + 6).should be_close(75.7739, 0.0001)
  end

  # The oracle draws a glyph Noto Sans lacks from Noto Sans CJK KR, Noto
  # Emoji or Noto Sans Symbols 2, and the shard measures it there (Paul,
  # 2026-11-06, plan 318 REVIEW 1185: "bring in the missing glyphs"; Symbols
  # 2 for C4's legend swatch U+25AF, lane-puml-c4legend, 2026-11-08). Every
  # number here is 1.2026.8's `textLength` at 13 pt, through the oracle's
  # fonts (note 1183).
  it "measures a glyph Noto Sans lacks in the face the oracle draws it from" do
    {
      "中文"        => 26.0,   # CJK at 1 em
      "한국어"       => 35.88,  # Hangul at 0.92 em
      "😀"         => 16.504, # Noto Emoji, 2600 of 2048 units
      "😀😀"        => 33.008,
      "a😀b"       => 31.792, # the laid-out run is still the sum
      "a　b"       => 28.288, # U+3000 in CJK, between Noto Sans letters
      "┌─┐"       => 39.0,   # box drawing is CJK's, not Hack's
      "ＡＢＣ１２３"    => 78.0,
      "a\u25AFb"  => 28.288, # Noto Sans Symbols 2, at 1 em
      "\u{1F44D}" => 13.0,   # an emoji Symbols 2 draws, not Noto Emoji
    }.each do |text, want|
      {text, m.width(text, 13.0).round(3)}.should eq({text, want})
    end
  end

  it "adds bold's size/32 only for a face Java emboldens, not CJK's own bold file" do
    {
      "中文"        => 26.0,   # Noto Sans CJK KR Bold, drawn as it is
      "ab中文"      => 42.101, # bold `ab` 16.101, then 26
      "😀"         => 16.91,  # Noto Emoji has no bold: 16.504 + 0.40625
      "ab\u25AF"  => 29.507, # Symbols 2 has no bold either: 16.101 + 13 + 0.40625
      "\u{1F44D}" => 13.406,
    }.each do |text, want|
      {text, m.width(text, 13.0, bold: true).round(3)}.should eq({text, want})
    end
    {"中文" => 26.0, "😀" => 16.504}.each do |text, want|
      {text, m.width(text, 13.0, italic: true).round(3)}.should eq({text, want})
    end
  end

  # A bold glyph with no outline, in a face Java emboldens, is refused:
  # 1.2026.8 draws bold U+2800 (Symbols 2's braille blank) without the
  # size/32 widening (`**\u2800x**` 16.383 at 13 pt; burl-support-2's
  # b2800 and lone2800), and why is unread. Plain U+2800, and bold U+2801,
  # which has an outline, are measured (1.2026.8, 2026-11-08).
  it "refuses a bold character whose fallback glyph has no outline" do
    {"\u2800", "\u2800x", "\u{E0061}", "\u{FE0F}"}.each do |text|
      expect_raises(PlantUML::Render::Unmeasurable, /a bold character whose fallback glyph has no outline: U\+/) { m.width(text, 13.0, bold: true) }
    end
    {m.width("\u2800x", 13.0).round(3), m.width("\u2801x", 13.0, bold: true).round(3)}.should eq({15.977, 16.79})
  end

  it "refuses a glyph no measured face draws, and monospace, rather than guess" do
    {
      " "         => /U\+1680/,  # no face has it
      "क"         => /U\+0915/,  # Devanagari's face, not measured
      "\u{20000}" => /U\+20000/, # CJK Extension B: no face here has it
    }.each do |text, name|
      expect_raises(PlantUML::Render::Unmeasurable, name) { m.width(text, 13.0) }
    end
    expect_raises(PlantUML::Render::Unmeasurable, /U\+4E2D/) { m.width("中", 13.0, mono: true) }
  end

  # 1.2026.8 draws these narrower than the sum: Noto Emoji joins a
  # regional indicator pair into one flag and a skin-tone modifier into
  # the emoji before it (`\u{1F44B}\u{1F3FD}` 16.504, a flag 16.504). A
  # run Java shapes (a ZWJ, a combining mark) is beyond the table too.
  it "refuses a run where Noto Emoji joins glyphs, or that Java shapes" do
    {
      "\u{1F44B}\u{1F3FD}"  => /may join U\+1F3FD/,
      "\u{1F1F0}\u{1F1F7}"  => /may join U\+1F1F0/,
      "\u{1F600}‍\u{1F600}" => /a run Java shapes, beside U\+1F600 from Noto Emoji Regular/,
      "中́"                  => /a run Java shapes, beside U\+4E2D from Noto Sans CJK KR/,
    }.each do |text, name|
      expect_raises(PlantUML::Render::Unmeasurable, name) { m.width(text, 13.0) }
    end
  end
end
