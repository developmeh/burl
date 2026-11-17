require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"
require "./render_c4_sprite_spec"

# A run of text under about 7.34 points, by `<size:N>` or by a skinparam's
# font size, drawn as 1.2026.8 draws it (formal-spec 11 S6 as amended,
# T24): at least 10 high (`if (h < 10) h = 10;`, AtomText.java:180), its
# bottom on its line's, so its baseline sits higher than its descent's,
# and a line of such runs alone is 10 high. Each fixture is 1.2026.8's own
# SVG (`oracle/tiny-*`, recorded 2026-11-08, the jar at `149874a` under the
# oracle's fonts), compared as `render_c4_sprite_spec` compares a page,
# canvas size included.
describe "a run of text under 10 high" do
  {
    # A message's label, at 13 points: `text <size:N>sized</size> tail`.
    "l1-msg" => "1 point, on 64.843", "l6-msg" => "6, on 70.188", "l7-msg" => "7, on 71.257",
    "l8-msg" => "8, past the crossover: on the descent, 71.43",
    "l1-self" => "a self-message's", "l6-self" => "a self-message's",
    "s10-label-size0" => "0 points: its baseline 10 above the line's bottom",
    "s11-label-only-tiny" => "alone on its line, which is 10 high (canvas 131, not 127)",
    "s12-label-tiny-then-big" => "beside a 20-point run",
    "s13-label-tiny-bold" => "bold", "s15-label-tiny-multiline" => "a second line of it alone",
    "s17-return-tiny" => "a return's", "s18-found-tiny" => "a found message's",
    "s21-size-unclosed" => "an unclosed <size:5>", "two-5" => "two lines of it alone",
    "ic-5b" => "beside an icon", "arrows-5" => "->>, ->x, -\\\\, <->, [-> and ->]",
    # Notes, at 13 points.
    "n01-note-size1" => "a note's", "l6-note" => "note over", "n08-note-size8" => "8, on the descent",
    "n10-hnote-tiny" => "an hnote's", "n11-rnote-tiny" => "an rnote's",
    "n13-note-block-tiny" => "a block note's line of it alone, 10 high",
    "n14-note-rule-tiny" => "a note with a rule", "n15-note-over-tiny" => "note over two",
    "notes-5" => "note right of, hnote, rnote over two, note across",
    # Heads and box titles, at 14 and 13 points.
    "n19-participant-tiny" => "a name of it alone, 10 high beside a 14-point name",
    "head-5" => "inside a name", "head-8" => "8, inside a name", "actor-5" => "an actor's name",
    "box-5" => "a box title",
    # A small font by skinparam, no <size>.
    "ar-5" => "arrowFontSize 5", "ar-7" => "arrowFontSize 7", "ar-8" => "arrowFontSize 8",
    "pa-5" => "participantFontSize 5",
    # The 10 is points, whatever the line's size: at 30, 7 is 10 high and 8 is not.
    "m-b30-n7" => "7 in a 30-point label", "m-b30-n8" => "8 in a 30-point label",
  }.each do |file, what|
    it "draws tiny-#{file} as the oracle does (#{what})" do
      C4SpriteSpec.difference("tiny-#{file}").should be_nil
    end
  end
end
