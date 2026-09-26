require "./spec_helper"
require "../src/burl_ui/help_text"
require "../src/burl_ui/fonts_charset"

# `HelpText::TEXT` is `mandoc -T utf8`'s output over `docs/man/burl-ui.1.scd`
# (`ui/flake-module.nix`'s `buildPhase`), and nothing here re-renders it or
# constrains what a future edit to that page could introduce. `mandoc`'s
# utf8 output is not guaranteed ASCII in general — it reaches for U+2010
# HYPHEN on a line-wrapped hyphenated word and U+00AD SOFT HYPHEN for a
# discretionary one, and neither is in `Fonts::CODEPOINTS` (`fonts_spec.cr`
# specs that list, not this one). Today's page happens to need neither, but
# "happens to" is exactly the property `fonts_spec.cr`'s own header argues
# against leaving unchecked: a comment has never stopped anybody pasting in
# a nicer character. This is that argument applied to generated text
# instead of typed text.
#
# Requires `help_text`, not `app_help`: the latter `require`s `./app`,
# which wants raylib-cr, on the identical trap `fonts_spec.cr` documents
# for `fonts.cr` (#272) — `help_text.cr` exists specifically so this file
# does not have to.
describe Burl::UI::HelpText do
  describe ".available?" do
    it "is true when the build embedded real text" do
      # A missing `generated/burl-ui-help.txt` degrades to `""`
      # (`help_text.cr`'s own comment) rather than failing the compile,
      # which means an accidentally-broken buildPhase step would pass
      # this check silently were it not specced separately: every
      # derivation that actually runs `crystal spec` also ran the real
      # `nix build .#burl-ui` buildPhase to produce the source tree it
      # specs against, so a real, non-empty page is what this expects.
      Burl::UI::HelpText.available?.should be_true
    end
  end

  describe "::LINES" do
    it "draws with the atlas burl-ui actually bakes" do
      # `LINES`, not `TEXT` -- `HelpPanel#draw` (help_panel.cr) draws one
      # line at a time from the split array, and `\n` itself never
      # reaches `draw_text`. Checking the raw, unsplit `TEXT` would fail
      # on the separator that is never drawn rather than on a character
      # that is.
      tofu = Burl::UI::HelpText::LINES.join.chars.reject do |ch|
        Burl::UI::Fonts::CODEPOINTS.includes?(ch.ord)
      end.uniq
      tofu.should eq([] of Char)
    end
  end
end
