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
end
