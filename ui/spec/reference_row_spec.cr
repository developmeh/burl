require "./spec_helper"
require "../src/burl_ui/reference_row"

# The SEARCHES row's text (#497, note 81 §11 item 6 / §14 Q4).
#
# Ordinary specs rather than goldens, and for #497 the reason is
# sharper than the usual one: `checks.burl-ui-spec` compiles no
# `app_*.cr` file, so a layout rule written inside the drawing is not
# only unspecced but unchecked. These run; the goldens cover the pixels
# at 220 and at 170.
describe Burl::UI::ReferenceRow do
  # A monospace stand-in: every glyph one unit wide. The real column
  # measures a proportional font through `App#measure_text`, so these
  # assert the *rule* -- what is sacrificed, in what order -- rather
  # than any real pixel count.
  mono = ->(s : String) { s.size }

  describe ".tail" do
    it "puts the count and the remove affordance together" do
      Burl::UI::ReferenceRow.tail(2).should eq "2 x"
    end

    it "spells the affordance in ASCII" do
      # #260: burl-ui cannot draw `×`. The same substitution
      # `ContextSection`'s chevron and `... N more` already make.
      Burl::UI::ReferenceRow.tail(12).each_char { |c| c.ascii?.should be_true }
    end

    it "says zero rather than nothing for a search with no hits" do
      # Note 81 §11 item 7: no hits is a real state -- the virtual note
      # exists and says so -- not an absent row.
      Burl::UI::ReferenceRow.tail(0).should eq "0 x"
    end
  end

  describe ".head" do
    it "draws query, glyph and scope when they all fit" do
      Burl::UI::ReferenceRow.head("\"invoice\"", "Examples", ".re", 200) { |s| mono.call(s) }
        .should eq "\"invoice\" .re in Examples"
    end

    it "draws no `in ...` at all for a nil scope" do
      # Nil is the whole notebook, and there is no third state: an empty
      # scope and a cleared one are the same array. `in everything`
      # would spend the column's width on a tautology.
      Burl::UI::ReferenceRow.head("\"invoice\"", nil, nil, 200) { |s| mono.call(s) }
        .should eq "\"invoice\""
    end

    it "puts the glyph directly after the query, not at the end" do
      # It says how the text left of it is being matched. At the far end
      # of the row it would read as a property of the scope.
      Burl::UI::ReferenceRow.head("inv.*", "Examples", ".re", 200) { |s| mono.call(s) }
        .should eq "inv.* .re in Examples"
    end

    it "sacrifices the scope before the query" do
      # `app_attachments.cr`'s rule: truncate what the reader can
      # recover. A lost scope is readable in FILTERS when the row is
      # selected -- which is what §14 Q4 keeps FILTERS for -- and a lost
      # query is the row's identity with nowhere to get it back. This is
      # also the shape of Paul's own `"invoice" in Examp...`.
      fitted = Burl::UI::ReferenceRow.head(
        "\"invoice\"", "Examples And More", nil, 20) { |s| mono.call(s) }
      fitted.size.should be <= 20
      fitted.should start_with "\"invoice\" in "
      fitted.should end_with ".."
    end

    it "keeps the whole query while any scope at all survives" do
      # The boundary the rule above is really about: one character of
      # scope plus the ellipsis is preferred to one character off the
      # query.
      fitted = Burl::UI::ReferenceRow.head("abcdefgh", "Examples", nil, 15) { |s| mono.call(s) }
      fitted.should eq "abcdefgh in E.."
    end

    it "falls back to truncating everything when the query alone will not fit" do
      # 170 with a long query. `Footer.truncate_keeping` degrades to
      # `Footer.truncate` on the whole string, so the row draws
      # something honest rather than nothing -- and note 81 §14 Q1 is
      # explicit that every width from 170 up must draw *everything*.
      fitted = Burl::UI::ReferenceRow.head(
        "a-very-long-query-indeed", "Examples", nil, 12) { |s| mono.call(s) }
      fitted.size.should be <= 12
      # What survives is a prefix of the *query* -- the scope is gone
      # entirely, including its ` in `. Asserted as the property rather
      # than as the exact string: how many characters `Footer.truncate`
      # keeps is its arithmetic, and a spec that pinned the string would
      # be re-stating that method rather than this one's rule.
      "a-very-long-query-indeed".should start_with fitted.rchop("..")
    end

    it "truncates a nil-scope row on its own terms" do
      fitted = Burl::UI::ReferenceRow.head(
        "a-very-long-query-indeed", nil, nil, 12) { |s| mono.call(s) }
      fitted.size.should be <= 12
    end

    it "never returns more than it was given room for" do
      # The property the two callers actually depend on, asserted over a
      # sweep rather than at the three widths that happened to be
      # interesting. 158 is the 170 column's inside and 208 the 220
      # one's; the range covers both and everything between.
      (4..40).each do |width|
        %w[Examples Welcome].each do |scope|
          Burl::UI::ReferenceRow.head("\"invoice\"", scope, ".re", width) { |s| mono.call(s) }
            .size.should be <= width
        end
        Burl::UI::ReferenceRow.head("\"invoice\"", nil, nil, width) { |s| mono.call(s) }
          .size.should be <= width
      end
    end
  end
end
