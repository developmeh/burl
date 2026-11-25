require "./spec_helper"
require "../src/burl_ui/fonts_charset"

# The atlas charset: what `Fonts.load` and `Fonts.load_bold` bake, and
# what the codepoints every drawn string is measured against actually
# are. Specced rather than only photographed for the reason
# `word_list_spec.cr` gives for its ASCII rule — a comment has never
# stopped anybody pasting in a nicer character, and this is the file
# that decides what "nicer" renders as.
#
# Requires `fonts_charset`, not `fonts`: the full module's first line is
# `require "raylib-cr"`, which the spec derivation deliberately cannot
# resolve, and as first written this file took the whole ui-spec check
# down with it (#272).
describe Burl::UI::Fonts do
  describe ".CODEPOINTS" do
    it "covers every printable ASCII codepoint" do
      (32..126).each do |cp|
        Burl::UI::Fonts::CODEPOINTS.should contain(cp)
      end
    end

    it "carries the punctuation a markdown note actually meets" do
      # Em dash, curly quotes and apostrophe, en dash, ellipsis, bullet.
      # These were the characters drawing as tofu before the list
      # existed — the standing fact in HANDOFF.md, confirmed by
      # rendering one and looking.
      [0x2013, 0x2014, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2026]
        .each { |cp| Burl::UI::Fonts::CODEPOINTS.should contain(cp) }
    end

    it "covers all of Latin-1 Supplement and Latin Extended-A" do
      # Plan note 255, slice 1: accented letters draw rather than `?`.
      (0xA0..0x17F).each do |cp|
        Burl::UI::Fonts::CODEPOINTS.should contain(cp)
      end
    end

    it "carries the characters slice 1's acceptance names" do
      "é ñ ü ß ¯".each_char do |ch|
        Burl::UI::Fonts::CODEPOINTS.should contain(ch.ord)
      end
    end

    it "is 353 codepoints, so a widening is a decision rather than drift" do
      # 95 ASCII, 224 in U+00A0..U+017F, 34 punctuation, arrows and
      # symbols outside both. The atlas's size and memory follow from
      # this number (plan note 255). 351 since U+22EF, the fence card's
      # `⋯ N more lines` row (plan note 188, frame Q6b-2); 352 since
      # U+270E, the Updates view's `✎ N new` remark marker and its
      # `✎ new remarks` chip (REVIEW 1522 S3, frame 369-R2); 353 since
      # U+03A3, the Σ under a table's columns (plan 1009, TABLE-TOTALS).
      Burl::UI::Fonts::CODEPOINTS.size.should eq 353
    end

    it "is sorted and duplicate-free" do
      # `LoadFontData` compacts the atlas to the codepoints the face
      # actually supplies, so order here is not load-bearing for the
      # index arithmetic the bench validates — but a sorted list keeps
      # `GetGlyphIndex`'s scan predictable and a duplicate would bake
      # two glyphs for one codepoint.
      list = Burl::UI::Fonts::CODEPOINTS
      list.should eq(list.uniq)
      list.should eq(list.sort)
    end
  end
  describe ".FALLBACKS" do
    it "takes only codepoints the base atlas does not already carry" do
      # A fallback for a codepoint DejaVu has would put two glyphs for
      # one codepoint in the atlas, and `GetGlyphIndex` would find
      # whichever came first.
      Burl::UI::Fonts::FALLBACKS.each do |(_file, cps)|
        cps.each { |cp| Burl::UI::Fonts::CODEPOINTS.should_not contain(cp) }
      end
    end

    it "covers every character of the two decorations (plan note 255, slice 2)" do
      covered = Burl::UI::Fonts::CODEPOINTS + Burl::UI::Fonts::FALLBACKS.flat_map(&.[1])
      ("¯\\_(ツ)_/¯" + "ಠ_ಠ").each_char do |ch|
        covered.should contain(ch.ord)
      end
    end
  end
end
