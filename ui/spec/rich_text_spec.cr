require "./spec_helper"
require "../src/burl_ui/rich_text"

# The load-bearing spec for the rich-text item.
#
# `RichText.shift` re-maps character offsets after every edit the user
# makes, and there is no way to look at a screenshot and tell a span that
# is one character off from one that is right -- it only shows up later,
# as formatting that crept, drifted, or vanished. So every case is
# enumerated here, boundaries included, before any of it is wired to a
# window. Same discipline `TreeView#drop_target`'s geometry and the
# multi-cursor shift correction were both built under.

alias Span = Burl::UI::RichText::Span

private def span(from, to, **rest)
  Span.new(from, to, **rest)
end

# `{from, to}` pairs, which is what almost every assertion below is about
# -- comparing whole `Span`s would drag styling into failures that are
# entirely about arithmetic.
private def offsets(spans : Array(Span))
  spans.map { |s| {s.from, s.to} }
end

describe Burl::UI::RichText do
  it ".shift keeps a run that ends at the last offset there, however much is typed before it" do
    last = 1_000_000_000
    offsets(Burl::UI::RichText.shift([span(5, last, bold: true)], 0, 0, 3)).should eq([{8, last}])
    offsets(Burl::UI::RichText.shift([span(5, last, bold: true)], 0, 0, Int32::MAX)).should be_empty
  end

  describe ".shift -- insert" do
    # "abcdefghij" with [3, 6) styled; inserts are two characters ("XX")
    # unless a case needs otherwise.
    it "slides a span forward when text is inserted strictly before it" do
      got = Burl::UI::RichText.shift([span(3, 6)], 0, 0, 2)
      offsets(got).should eq([{5, 8}])
    end

    it "slides a span forward when text is inserted just before its start" do
      got = Burl::UI::RichText.shift([span(3, 6)], 2, 0, 2)
      offsets(got).should eq([{5, 8}])
    end

    # The judgement call, half one: typing at the *start* boundary is
    # outside the run. The run slides; the new text is unstyled.
    it "does NOT extend a span when text is inserted exactly at its start" do
      got = Burl::UI::RichText.shift([span(3, 6)], 3, 0, 2)
      offsets(got).should eq([{5, 8}])
    end

    it "extends a span's end when text is inserted strictly inside it" do
      got = Burl::UI::RichText.shift([span(3, 6)], 4, 0, 2)
      offsets(got).should eq([{3, 8}])
    end

    it "extends a span when text is inserted one character before its end" do
      got = Burl::UI::RichText.shift([span(3, 6)], 5, 0, 2)
      offsets(got).should eq([{3, 8}])
    end

    # The judgement call, half two, and the one that matters most in
    # practice: this is what happens every time the caret is parked at the
    # end of a bold word and the user keeps typing. Extending here would
    # make bold impossible to type your way out of.
    it "does NOT extend a span when text is inserted exactly at its end" do
      got = Burl::UI::RichText.shift([span(3, 6)], 6, 0, 2)
      offsets(got).should eq([{3, 6}])
    end

    it "leaves a span untouched when text is inserted after its end" do
      got = Burl::UI::RichText.shift([span(3, 6)], 7, 0, 2)
      offsets(got).should eq([{3, 6}])
    end

    it "handles a one-character span, whose start and end boundaries touch" do
      # Nothing is 'strictly inside' a one-character run, so both
      # boundaries behave like boundaries: at 3 it slides, at 4 it is
      # untouched.
      offsets(Burl::UI::RichText.shift([span(3, 4)], 3, 0, 1)).should eq([{4, 5}])
      offsets(Burl::UI::RichText.shift([span(3, 4)], 4, 0, 1)).should eq([{3, 4}])
    end

    it "shifts every span in a list independently" do
      got = Burl::UI::RichText.shift([span(0, 2), span(4, 7), span(9, 12)], 5, 0, 3)
      offsets(got).should eq([{0, 2}, {4, 10}, {12, 15}])
    end

    it "preserves styling through a shift" do
      got = Burl::UI::RichText.shift([span(3, 6, bold: true, italic: true, color: {1_u8, 2_u8, 3_u8})], 0, 0, 2)
      got.size.should eq(1)
      got[0].bold.should be_true
      got[0].italic.should be_true
      got[0].color.should eq({1_u8, 2_u8, 3_u8})
    end
  end

  describe ".shift -- delete" do
    it "leaves a span untouched when the deletion is entirely after it" do
      got = Burl::UI::RichText.shift([span(3, 6)], 7, 2, 0)
      offsets(got).should eq([{3, 6}])
    end

    it "leaves a span untouched when the deletion ends exactly at its start" do
      # Deleting [1, 3) removes text before the run, so the run slides
      # back; nothing of it is lost.
      got = Burl::UI::RichText.shift([span(3, 6)], 1, 2, 0)
      offsets(got).should eq([{1, 4}])
    end

    it "leaves a span untouched when the deletion starts exactly at its end" do
      got = Burl::UI::RichText.shift([span(3, 6)], 6, 2, 0)
      offsets(got).should eq([{3, 6}])
    end

    it "slides a span back when the deletion is entirely before it" do
      got = Burl::UI::RichText.shift([span(5, 9)], 0, 2, 0)
      offsets(got).should eq([{3, 7}])
    end

    it "shrinks a span when the deletion is strictly inside it" do
      got = Burl::UI::RichText.shift([span(3, 9)], 5, 2, 0)
      offsets(got).should eq([{3, 7}])
    end

    it "truncates a span's left edge when the deletion cuts into it from before" do
      # "0123456789" with [5, 10) styled, deleting [3, 7): characters 7..9
      # survive and now live at 3..5.
      got = Burl::UI::RichText.shift([span(5, 10)], 3, 4, 0)
      offsets(got).should eq([{3, 6}])
    end

    it "truncates a span's right edge when the deletion cuts into it from after" do
      # [5, 10) styled, deleting [7, 12): characters 5..6 survive in place.
      got = Burl::UI::RichText.shift([span(5, 10)], 7, 5, 0)
      offsets(got).should eq([{5, 7}])
    end

    it "drops a span the deletion exactly covers" do
      Burl::UI::RichText.shift([span(5, 10)], 5, 5, 0).should be_empty
    end

    it "drops a span the deletion strictly subsumes" do
      Burl::UI::RichText.shift([span(6, 9)], 5, 5, 0).should be_empty
    end

    it "drops a span whose surviving remainder is empty on both sides" do
      # A one-character run inside a larger deletion.
      Burl::UI::RichText.shift([span(7, 8)], 5, 5, 0).should be_empty
    end

    it "keeps only the spans that survive, dropping the rest" do
      spans = [span(0, 2), span(4, 6), span(8, 12)]
      # Delete [3, 9): the first is untouched, the second is subsumed, the
      # third is left-truncated down to what was [9, 12).
      got = Burl::UI::RichText.shift(spans, 3, 6, 0)
      offsets(got).should eq([{0, 2}, {3, 6}])
    end

    it "handles deleting the whole document" do
      Burl::UI::RichText.shift([span(0, 4), span(6, 9)], 0, 12, 0).should be_empty
    end
  end

  describe ".shift -- replacement (a delete and an insert at once)" do
    it "slides spans after the replacement by the net delta" do
      # Replace [1, 3) with five characters: everything after moves +3.
      got = Burl::UI::RichText.shift([span(5, 8)], 1, 2, 5)
      offsets(got).should eq([{8, 11}])
      # And the other way round, when the replacement is shorter.
      got = Burl::UI::RichText.shift([span(5, 8)], 1, 4, 1)
      offsets(got).should eq([{2, 5}])
    end

    it "does not adopt the replacement text into a left-truncated span" do
      # [5, 10) styled; replace [3, 7) with two characters. The surviving
      # styled characters are the old 7..9, which now start at 5 -- right
      # after the two inserted ones, which stay unstyled.
      got = Burl::UI::RichText.shift([span(5, 10)], 3, 4, 2)
      offsets(got).should eq([{5, 8}])
    end

    it "does not adopt the replacement text into a right-truncated span" do
      # [5, 10) styled; replace [7, 12) with three characters. Only 5..6
      # survive, and the replacement sits outside them.
      got = Burl::UI::RichText.shift([span(5, 10)], 7, 5, 3)
      offsets(got).should eq([{5, 7}])
    end

    it "drops a span whose whole text was replaced, however long the replacement" do
      # Typing over a fully-selected bold word: v1 treats the new text as
      # new, unstyled text rather than inheriting the old run's styling.
      Burl::UI::RichText.shift([span(5, 10)], 5, 5, 4).should be_empty
    end

    it "grows a span whose interior was replaced by something longer" do
      got = Burl::UI::RichText.shift([span(3, 9)], 5, 2, 6)
      offsets(got).should eq([{3, 13}])
    end
  end

  describe ".shift -- degenerate input" do
    it "is the identity for a no-op edit" do
      spans = [span(3, 6)]
      Burl::UI::RichText.shift(spans, 4, 0, 0).should eq(spans)
    end

    it "is the identity on an empty span list" do
      Burl::UI::RichText.shift([] of Span, 0, 4, 2).should be_empty
    end
  end

  describe ".diff" do
    it "reports nothing for identical text" do
      Burl::UI::RichText.diff("hello", "hello").should eq({0, 0, 0})
    end

    it "reports a pure insertion" do
      Burl::UI::RichText.diff("hello", "heXXllo").should eq({2, 0, 2})
    end

    it "reports an append at the very end" do
      Burl::UI::RichText.diff("hello", "hello!").should eq({5, 0, 1})
    end

    it "reports an insertion at the very start" do
      Burl::UI::RichText.diff("hello", "!hello").should eq({0, 0, 1})
    end

    it "reports a pure deletion" do
      Burl::UI::RichText.diff("hello", "hlo").should eq({1, 2, 0})
    end

    it "reports a replacement" do
      Burl::UI::RichText.diff("hello there", "hello world").should eq({6, 5, 5})
    end

    it "reports a newline insertion, so multi-line edits shift too" do
      Burl::UI::RichText.diff("ab", "a\nb").should eq({1, 0, 1})
    end

    it "counts characters, not bytes" do
      # 'é' is two bytes; the insertion after it must be reported at
      # character offset 2, or every span past it moves by one too many.
      Burl::UI::RichText.diff("aéb", "aéXb").should eq({2, 0, 1})
    end

    it "does not let a repeated character inflate the common suffix past the prefix" do
      # Naive prefix+suffix trimming double-counts the shared "a" here if
      # the suffix scan is not bounded by what the prefix already claimed.
      Burl::UI::RichText.diff("a", "aa").should eq({1, 0, 1})
      Burl::UI::RichText.diff("aa", "a").should eq({1, 1, 0})
    end

    it "round-trips through shift for a realistic typing sequence" do
      # The exact case the live interactive test checks by hand: bold a
      # word, then type before it and after it, and see it neither drift
      # nor swallow the new text.
      before = "hello world"
      spans = [span(6, 11, bold: true)] # "world"
      after = "hello brave world"
      spans = Burl::UI::RichText.shift(spans, *Burl::UI::RichText.diff(before, after))
      offsets(spans).should eq([{12, 17}])
      after.chars[12...17].join.should eq("world")

      final = "hello brave world!"
      spans = Burl::UI::RichText.shift(spans, *Burl::UI::RichText.diff(after, final))
      offsets(spans).should eq([{12, 17}])
      final.chars[12...17].join.should eq("world")
    end
  end

  describe ".normalize" do
    it "drops empty and inverted spans" do
      Burl::UI::RichText.normalize([span(3, 3, bold: true), span(6, 4, bold: true)]).should be_empty
    end

    it "drops runs that carry no styling at all" do
      Burl::UI::RichText.normalize([span(0, 4)]).should be_empty
    end

    it "sorts spans by position" do
      got = Burl::UI::RichText.normalize([span(6, 9, italic: true), span(0, 3, bold: true)])
      offsets(got).should eq([{0, 3}, {6, 9}])
    end

    it "fuses adjacent spans with identical styling" do
      got = Burl::UI::RichText.normalize([span(0, 3, bold: true), span(3, 6, bold: true)])
      offsets(got).should eq([{0, 6}])
    end

    # Plan 279 slice 2 (#91): two images inserted side by side were stored
    # as one run over two anchors and drawn as one picture. A placed object
    # (a run with a `kind`) is never fused with its neighbour, even when
    # every key matches; styling runs still are (the example above).
    it "keeps two adjacent identical images as two runs" do
      two = Array(Span).from_json(%([{"from":0,"to":1,"kind":"image","src":"cat.png"},{"from":1,"to":2,"kind":"image","src":"cat.png"}]))
      got = Burl::UI::RichText.normalize(two)
      offsets(got).should eq([{0, 1}, {1, 2}])
      got.all?(&.placed?).should be_true
    end

    # One image's run, cut by a run it wins over (the bold run is earlier,
    # so the image is the last writer on every interval), comes back whole:
    # the rule is about two objects, not about one object's pieces.
    it "rejoins the pieces of one image that a losing run cut" do
      spans = Array(Span).from_json(%([{"from":1,"to":2,"bold":true},{"from":0,"to":3,"kind":"image","src":"cat.png"}]))
      got = Burl::UI::RichText.normalize(spans)
      offsets(got).should eq([{0, 3}])
      got.first.placed?.should be_true
    end

    it "leaves adjacent spans with different styling alone" do
      got = Burl::UI::RichText.normalize([span(0, 3, bold: true), span(3, 6, italic: true)])
      offsets(got).should eq([{0, 3}, {3, 6}])
    end

    it "leaves a gap between non-adjacent spans" do
      got = Burl::UI::RichText.normalize([span(0, 3, bold: true), span(5, 6, bold: true)])
      offsets(got).should eq([{0, 3}, {5, 6}])
    end

    it "resolves overlaps last-writer-wins" do
      got = Burl::UI::RichText.normalize([span(0, 6, bold: true), span(3, 9, italic: true)])
      got.map { |s| {s.from, s.to, s.bold, s.italic} }
        .should eq([{0, 3, true, false}, {3, 9, false, true}])
    end
  end

  describe ".apply" do
    it "styles a range of previously-plain text" do
      got = Burl::UI::RichText.apply([] of Span, 2, 5, bold: true)
      offsets(got).should eq([{2, 5}])
      got[0].bold.should be_true
    end

    it "is a no-op for an empty or inverted range" do
      Burl::UI::RichText.apply([] of Span, 4, 4, bold: true).should be_empty
      Burl::UI::RichText.apply([] of Span, 6, 2, bold: true).should be_empty
    end

    it "merges with existing styling instead of replacing it" do
      got = Burl::UI::RichText.apply([span(2, 5, italic: true)], 2, 5, bold: true)
      got.size.should eq(1)
      got[0].bold.should be_true
      got[0].italic.should be_true
    end

    it "splits an existing span the new range cuts into from the left" do
      got = Burl::UI::RichText.apply([span(2, 8, italic: true)], 0, 5, bold: true)
      got.map { |s| {s.from, s.to, s.bold, s.italic} }
        .should eq([{0, 2, true, false}, {2, 5, true, true}, {5, 8, false, true}])
    end

    it "splits an existing span the new range cuts into from the right" do
      got = Burl::UI::RichText.apply([span(2, 8, italic: true)], 5, 10, bold: true)
      got.map { |s| {s.from, s.to, s.bold, s.italic} }
        .should eq([{2, 5, false, true}, {5, 8, true, true}, {8, 10, true, false}])
    end

    it "splits an existing span the new range sits strictly inside" do
      got = Burl::UI::RichText.apply([span(0, 10, italic: true)], 4, 6, bold: true)
      got.map { |s| {s.from, s.to, s.bold, s.italic} }
        .should eq([{0, 4, false, true}, {4, 6, true, true}, {6, 10, false, true}])
    end

    it "fills plain gaps between existing spans so the result is not striped" do
      got = Burl::UI::RichText.apply([span(0, 2, italic: true), span(6, 8, italic: true)], 0, 8, bold: true)
      got.map { |s| {s.from, s.to, s.bold, s.italic} }
        .should eq([{0, 2, true, true}, {2, 6, true, false}, {6, 8, true, true}])
    end

    it "fuses the result when the new style makes neighbours identical" do
      got = Burl::UI::RichText.apply([span(0, 3, bold: true)], 3, 6, bold: true)
      offsets(got).should eq([{0, 6}])
    end

    it "sets a colour, leaving bold/italic alone" do
      got = Burl::UI::RichText.apply([span(0, 4, bold: true)], 0, 4, color: {190_u8, 33_u8, 55_u8})
      got.size.should eq(1)
      got[0].bold.should be_true
      got[0].color.should eq({190_u8, 33_u8, 55_u8})
    end

    it "survives being applied over a selection that covers everything" do
      got = Burl::UI::RichText.apply([span(3, 5, italic: true)], 0, 20, bold: true)
      got.map { |s| {s.from, s.to, s.bold, s.italic} }
        .should eq([{0, 3, true, false}, {3, 5, true, true}, {5, 20, true, false}])
    end
  end

  # Ticket #62's half of the coordinate story: the display projection of
  # a span list for a body drawn with the `::<32 hex>` half of each bound
  # link taken out of it.
  #
  # Enumerated here, and not left to a golden render, for the reason at
  # the top of this file with one more turn on it: a colour that is 34
  # columns off is *visible*, but a colour that is one column off is not,
  # and the interesting cases -- a run that starts or ends inside a
  # hidden id -- are ones the running app's atomic-token rule keeps a
  # caret out of and only hand-edited `rich_spans` can produce.
  describe ".hide" do
    # "0123456789" with a four-character cut at 3, so the drawn text is
    # "012" + "789" and every offset from 7 up moves back four.
    cut = [{3, 4}]

    it "leaves a span entirely before the cut alone" do
      offsets(Burl::UI::RichText.hide([span(0, 2, bold: true)], cut)).should eq([{0, 2}])
    end

    it "slides a span entirely after the cut back by its size" do
      offsets(Burl::UI::RichText.hide([span(7, 10, bold: true)], cut)).should eq([{3, 6}])
    end

    it "closes the gap in a span that contains the cut whole" do
      # The ordinary case: a bold run over a whole `[[Text::id]]`. Three
      # characters before the cut and three after, so the drawn run is
      # six columns rather than ten.
      offsets(Burl::UI::RichText.hide([span(0, 10, bold: true)], cut)).should eq([{0, 6}])
    end

    it "stops a span that ends inside the cut at the cut" do
      offsets(Burl::UI::RichText.hide([span(0, 5, bold: true)], cut)).should eq([{0, 3}])
    end

    it "starts a span that begins inside the cut at the cut" do
      offsets(Burl::UI::RichText.hide([span(5, 10, bold: true)], cut)).should eq([{3, 6}])
    end

    it "drops a span that lies wholly inside the cut" do
      # It styles nothing that is drawn, so there is nothing to draw it
      # over -- the same answer `.shift` gives a run a delete subsumed.
      Burl::UI::RichText.hide([span(4, 6, bold: true)], cut).should be_empty
    end

    it "leaves a span that ends exactly where the cut begins alone" do
      offsets(Burl::UI::RichText.hide([span(0, 3, bold: true)], cut)).should eq([{0, 3}])
    end

    it "leaves a span that begins exactly where the cut ends where it lands" do
      offsets(Burl::UI::RichText.hide([span(7, 9, bold: true)], cut)).should eq([{3, 5}])
    end

    it "applies several cuts, each stated in the original body's offsets" do
      # Two bound links, at 3 and at 20, four characters each. A run
      # after both moves back eight; one between them moves back four.
      # Getting the fold's direction wrong makes the second cut land
      # four characters early and this is what says so.
      cuts = [{3, 4}, {20, 4}]
      offsets(Burl::UI::RichText.hide([span(10, 15, bold: true), span(30, 35, italic: true)], cuts))
        .should eq([{6, 11}, {22, 27}])
    end

    it "keeps every run's styling" do
      got = Burl::UI::RichText.hide([span(7, 10, bold: true, italic: true, color: {1_u8, 2_u8, 3_u8})], cut)
      got[0].bold.should be_true
      got[0].italic.should be_true
      got[0].color.should eq({1_u8, 2_u8, 3_u8})
    end

    it "is the identity with nothing to hide" do
      spans = [span(0, 4, bold: true)]
      Burl::UI::RichText.hide(spans, [] of {Int32, Int32}).should be spans
      Burl::UI::RichText.hide([] of Span, cut).should be_empty
    end

    # The invariant the whole feature rests on: this is a *view*, and a
    # note whose stored offsets moved is a note whose formatting has
    # been silently corrupted by having been looked at.
    it "does not touch the list it was given" do
      stored = [span(0, 10, bold: true), span(12, 14, italic: true)]
      snapshot = offsets(stored)
      Burl::UI::RichText.hide(stored, [{3, 4}])
      offsets(stored).should eq(snapshot)
      stored.size.should eq 2
    end
  end

  describe ".slice" do
    it "re-bases a span that sits entirely inside the slice" do
      offsets(Burl::UI::RichText.slice([span(12, 15, bold: true)], 10, 20)).should eq([{2, 5}])
    end

    it "drops spans entirely outside the slice" do
      spans = [span(0, 5, bold: true), span(30, 40, bold: true)]
      Burl::UI::RichText.slice(spans, 10, 20).should be_empty
    end

    it "clips a span that overhangs the slice's start" do
      # The straddling case is the whole reason this clips rather than
      # filters: a bold run crossing a newline or a soft-wrap boundary
      # has to style its share of both pieces.
      offsets(Burl::UI::RichText.slice([span(5, 15, bold: true)], 10, 20)).should eq([{0, 5}])
    end

    it "clips a span that overhangs the slice's end" do
      offsets(Burl::UI::RichText.slice([span(15, 30, bold: true)], 10, 20)).should eq([{5, 10}])
    end

    it "clips a span that covers the slice entirely" do
      offsets(Burl::UI::RichText.slice([span(0, 100, bold: true)], 10, 20)).should eq([{0, 10}])
    end

    it "treats the slice's own bounds as half-open, like every other offset here" do
      # A run ending exactly where the slice starts contributes nothing;
      # one starting exactly where the slice ends likewise. Adjacent
      # lines must not each claim the other's boundary character.
      Burl::UI::RichText.slice([span(5, 10, bold: true)], 10, 20).should be_empty
      Burl::UI::RichText.slice([span(20, 25, bold: true)], 10, 20).should be_empty
    end

    it "keeps styling through the re-basing" do
      got = Burl::UI::RichText.slice([span(12, 15, italic: true, color: {1_u8, 2_u8, 3_u8})], 10, 20)
      got.map { |s| {s.from, s.to, s.italic, s.color} }.should eq([{2, 5, true, {1_u8, 2_u8, 3_u8}}])
    end

    it "returns nothing for an empty or inverted slice" do
      Burl::UI::RichText.slice([span(0, 100, bold: true)], 10, 10).should be_empty
      Burl::UI::RichText.slice([span(0, 100, bold: true)], 20, 10).should be_empty
    end

    it "keeps several spans in order, each re-based" do
      spans = [span(2, 4, bold: true), span(12, 14, italic: true), span(22, 24, bold: true)]
      offsets(Burl::UI::RichText.slice(spans, 10, 20)).should eq([{2, 4}])
    end

    it "composes with .runs to tile one line exactly" do
      # How both renderers actually use it: slice the body's spans down
      # to one line's range, then tile that line.
      line_spans = Burl::UI::RichText.slice([span(8, 12, bold: true)], 6, 16)
      got = Burl::UI::RichText.runs(line_spans, 10)
      got.map { |r| {r[0], r[1], r[2].nil?} }
        .should eq([{0, 2, true}, {2, 6, false}, {6, 10, true}])
    end
  end

  describe ".runs" do
    it "tiles the whole length with one plain run when there is no styling" do
      Burl::UI::RichText.runs([] of Span, 5).map { |r| {r[0], r[1]} }.should eq([{0, 5}])
    end

    it "returns nothing for an empty string" do
      Burl::UI::RichText.runs([span(0, 3, bold: true)], 0).should be_empty
    end

    it "tiles the length exactly, with gaps as nil runs" do
      got = Burl::UI::RichText.runs([span(2, 5, bold: true)], 8)
      got.map { |r| {r[0], r[1], r[2].nil?} }
        .should eq([{0, 2, true}, {2, 5, false}, {5, 8, true}])
      # The tiling contract itself: consecutive, no gaps, ends at `length`.
      got.first[0].should eq(0)
      got.last[1].should eq(8)
      got.each_cons(2) { |(a, b)| b[0].should eq(a[1]) }
    end

    it "clamps a span that runs past the end of the text" do
      # Spans and text can disagree if the column was written by an older
      # build or hand-edited; the renderer must not index past the string.
      got = Burl::UI::RichText.runs([span(2, 99, bold: true)], 5)
      got.map { |r| {r[0], r[1]} }.should eq([{0, 2}, {2, 5}])
    end

    it "drops a span that starts past the end of the text" do
      got = Burl::UI::RichText.runs([span(20, 30, bold: true)], 5)
      got.map { |r| {r[0], r[1], r[2].nil?} }.should eq([{0, 5, true}])
    end
  end

  describe ".parse / .serialize" do
    it "round-trips a list of spans" do
      spans = [
        span(0, 4, bold: true),
        span(6, 9, italic: true, color: {0_u8, 121_u8, 241_u8}),
      ]
      got = Burl::UI::RichText.parse(Burl::UI::RichText.serialize(spans))
      got.should eq(spans)
    end

    it "round-trips through an empty list" do
      Burl::UI::RichText.serialize([] of Span).should eq("[]")
      Burl::UI::RichText.parse("[]").should be_empty
    end

    it "reads an empty or blank column as no spans" do
      Burl::UI::RichText.parse("").should be_empty
      Burl::UI::RichText.parse("   ").should be_empty
    end

    it "reads a malformed column as no spans rather than raising, and says it could not read it" do
      # This runs inside `#draw`, sixty times a second; a corrupt column
      # must degrade to unstyled text, not take the window down. **That
      # half is unchanged and is why `.parse` still exists.**
      #
      # What #545 added is the second assertion on each line. `.parse`
      # answers the same empty array for "no spans" and "unreadable",
      # and the flush used to write that empty array back -- destroying
      # every span in the note. `.read` is what lets a caller that
      # WRITES tell the two apart; `.parse` is for callers that only
      # draw.
      Burl::UI::RichText.parse("not json at all").should be_empty
      Burl::UI::RichText.read("not json at all").unreadable.should be_true

      Burl::UI::RichText.parse(%({"from": 1})).should be_empty
      Burl::UI::RichText.read(%({"from": 1})).unreadable.should be_true

      Burl::UI::RichText.parse(%([{"from": "x", "to": 2}])).should be_empty
      Burl::UI::RichText.read(%([{"from": "x", "to": 2}])).unreadable.should be_true
    end

    it "reports an offset that names no character as unreadable" do
      {9_999_999_999, 2_147_483_647, 1_000_000_001}.each do |offset|
        Burl::UI::RichText.read(%([{"from":0,"to":2,"bold":true},{"from":1,"to":#{offset},"bold":true}])).unreadable.should be_true
      end
      Burl::UI::RichText.read(%([{"from":-5,"to":2,"bold":true}])).unreadable.should be_true
      Burl::UI::RichText.read(%([{"from":0,"to":1000000000,"bold":true}])).unreadable.should be_false
    end

    it "tells an empty column from an unreadable one" do
      # The distinction the whole of #545 turns on. Both of these are
      # `[]` to `.parse`, and writing the first back is correct while
      # writing the second back is data loss.
      Burl::UI::RichText.read("").readable?.should be_true
      Burl::UI::RichText.read("[]").readable?.should be_true
      Burl::UI::RichText.read("   ").readable?.should be_true
      Burl::UI::RichText.read(%([{"from":0,"to":3,"bold":true}])).readable?.should be_true

      # One bad element among good ones -- the headline case, and the
      # reason this is not a niche corruption: `Array(Span).from_json` is
      # ALL-OR-NOTHING, so the good span here is discarded with the bad.
      partial = %([{"from":0,"to":5,"bold":true},{"from":6}])
      Burl::UI::RichText.parse(partial).should be_empty
      Burl::UI::RichText.read(partial).unreadable.should be_true
    end

    it "tolerates spans written without the optional style fields" do
      got = Burl::UI::RichText.parse(%([{"from":0,"to":3,"bold":true}]))
      offsets(got).should eq([{0, 3}])
      got[0].italic.should be_false
      got[0].color.should be_nil
    end

    it "normalizes on the way in and out, so stored data is always tidy" do
      messy = %([{"from":6,"to":9,"bold":true},{"from":0,"to":3,"bold":true},{"from":3,"to":6,"bold":true}])
      offsets(Burl::UI::RichText.parse(messy)).should eq([{0, 9}])
      Burl::UI::RichText.serialize([span(3, 3, bold: true)]).should eq("[]")
    end
  end

  # #545. The whole ticket is this function choosing correctly, and it
  # is a separate function precisely so it can be asserted: `App` is in
  # no spec binary's require graph, so the same logic left inline in
  # `#flush_body!` could not be tested at all.
  describe ".write_back" do
    it "serializes this buffer's spans when the column was readable" do
      spans = [Burl::UI::RichText::Span.new(from: 0, to: 3, bold: true)]
      Burl::UI::RichText.write_back(nil, false, spans, "abc", "abc")
        .should eq(Burl::UI::RichText.serialize(spans))
    end

    it "keeps an unreadable column instead of overwriting it with an empty parse" do
      # **The data-loss case, and the one that must go red on the old
      # code.** Before #545 the flush wrote `RichText.serialize(parse(col))`,
      # and for an unreadable column that is `"[]"` -- every span in the
      # note gone, silently, on the first edit.
      stored = "not json at all"
      got = Burl::UI::RichText.write_back(stored, true, [] of Burl::UI::RichText::Span,
        "hello", "hello")
      got.should_not eq("[]")
      got.should eq(stored)
    end

    it "shifts the elements the backend can read and leaves the rest byte for byte" do
      # The headline shape: **one bad element among good ones.**
      # `Array(Span).from_json` is all-or-nothing so the UI sees nothing
      # readable here, while `Burl::RichSpans` reads element-wise. The
      # good span must follow its characters; the bad one must survive.
      #
      # This is why "leave the column untouched" was the wrong ruling:
      # unreadability is a property of the UI's parser, not of the data,
      # so leaving it would strand a perfectly good offset and the first
      # repair would paint bold over the wrong characters.
      stored = %([{"from":0,"to":5,"bold":true},{"from":6}])
      got = Burl::UI::RichText.write_back(stored, true, [] of Burl::UI::RichText::Span,
        "hello world", "XXhello world").not_nil!

      parsed = JSON.parse(got).as_a

      # The readable element moved by the two inserted characters, so it
      # still covers "hello".
      parsed[0]["from"].as_i.should eq(2)
      parsed[0]["to"].as_i.should eq(7)
      parsed[0]["bold"].as_bool.should be_true

      # ...and the element the backend could not read survives, with the
      # field it does have untouched and no `to` invented for it.
      parsed[1]["from"].as_i.should eq(6)
      parsed[1].as_h.has_key?("to").should be_false
    end

    it "returns the column unchanged when the body did not move" do
      stored = %([{"from":0,"to":5,"bold":true},{"from":6}])
      Burl::UI::RichText.write_back(stored, true, [] of Burl::UI::RichText::Span,
        "hello world", "hello world").should eq(stored)
    end

    it "composes across successive flushes, so an edit is not applied twice" do
      # **The design this is pinning is `#flush_body!`'s state advance.**
      # After each write the app sets `@rich_spans_stored` to the result
      # and `@body_text_at_load` to the text just written, so the next
      # flush remaps from where this one finished. Get that wrong --
      # leave the stored bytes at their load-time value while the text
      # moves on -- and every autosave re-applies the whole edit on top
      # of itself, walking the offsets further out each time.
      #
      # A property that can be checked here even though the wiring that
      # uses it cannot: two remaps across a split edit must land where
      # one remap across the whole edit lands.
      stored = %([{"from":0,"to":5,"bold":true},{"from":6}])
      one_go = Burl::UI::RichText.write_back(stored, true, [] of Burl::UI::RichText::Span,
        "hello world", "XXYYhello world")

      first = Burl::UI::RichText.write_back(stored, true, [] of Burl::UI::RichText::Span,
        "hello world", "XXhello world")
      stepwise = Burl::UI::RichText.write_back(first, true, [] of Burl::UI::RichText::Span,
        "XXhello world", "XXYYhello world")

      stepwise.should eq(one_go)
      JSON.parse(stepwise.not_nil!).as_a[0]["from"].as_i.should eq(4)
    end

    # **Not covered here, and it is the same gap #543 documented:** that
    # `#flush_body!` calls this with the RIGHT arguments -- the stored
    # bytes from the row this buffer came from, the body text as loaded,
    # and the body text being written. `App` is in no spec binary's
    # require graph, so the wiring is reasoned rather than asserted. What
    # is asserted is every decision the wiring delegates to, which is
    # where the bug was.
  end
end

# --- #101: clearing --------------------------------------------------
#
# `RichText.apply`'s own comment used to say attributes could be set but
# not cleared. Two of the three always could, and **nothing asserted
# it**: `bold: false` appeared nowhere in `ui/src` and nowhere in this
# file across 585 lines, which is how a false comment sat on top of
# working code long enough for ADR-0020 to correct it and the comment to
# survive the correction. A behaviour with no caller and no assertion is
# indistinguishable from one that does not exist.
describe Burl::UI::RichText do
  describe "clearing an attribute" do
    it "removes bold when passed an explicit false, rather than storing one" do
      bolded = Burl::UI::RichText.apply([] of Span, 0, 4, bold: true)
      bolded.should eq [span(0, 4, bold: true)]

      # Not `[span(0, 4, bold: false)]`: a run carrying nothing is
      # `plain?`, and `#normalize` drops it. Clearing goes all the way
      # back to the absence of a run, which is what makes it a true
      # inverse rather than a second state that renders the same.
      Burl::UI::RichText.apply(bolded, 0, 4, bold: false).should eq [] of Span
    end

    it "clears bold without disturbing italic on the same run" do
      both = Burl::UI::RichText.apply([] of Span, 0, 4, bold: true, italic: true)
      Burl::UI::RichText.apply(both, 0, 4, bold: false).should eq [span(0, 4, italic: true)]
    end

    it "clears only the characters the range covers" do
      bolded = Burl::UI::RichText.apply([] of Span, 0, 8, bold: true)
      Burl::UI::RichText.apply(bolded, 2, 5, bold: false).should eq [
        span(0, 2, bold: true),
        span(5, 8, bold: true),
      ]
    end

    # The case clearing adds that setting never had: a run whose styling
    # is removed may now match its neighbours, and the fuse has to notice.
    it "fuses neighbours that match once the middle run is cleared" do
      spans = [span(0, 3, italic: true), span(3, 6, bold: true, italic: true), span(6, 9, italic: true)]
      Burl::UI::RichText.apply(spans, 3, 6, bold: false).should eq [span(0, 9, italic: true)]
    end
  end

  # `nil` means "leave this attribute alone" -- every B press passes
  # `color: nil` -- so clearing a colour needed a value of its own rather
  # than an overload of `nil` that would strip every colour in the
  # selection each time somebody bolded something (#101).
  describe "clearing a colour" do
    red = {255_u8, 0_u8, 0_u8}

    it "removes the colour when passed Clear" do
      reddened = Burl::UI::RichText.apply([] of Span, 0, 4, color: red)
      reddened.should eq [span(0, 4, color: red)]
      Burl::UI::RichText.apply(reddened, 0, 4,
        color: Burl::UI::RichText::ColorOp::Clear).should eq [] of Span
    end

    it "leaves the colour alone when passed nil, which is what every B press does" do
      reddened = Burl::UI::RichText.apply([] of Span, 0, 4, color: red)
      Burl::UI::RichText.apply(reddened, 0, 4, bold: true).should eq [
        span(0, 4, bold: true, color: red),
      ]
    end

    it "keeps bold while clearing the colour" do
      both = Burl::UI::RichText.apply([] of Span, 0, 4, bold: true, color: red)
      Burl::UI::RichText.apply(both, 0, 4,
        color: Burl::UI::RichText::ColorOp::Clear).should eq [span(0, 4, bold: true)]
    end

    # Text inside the range that carried no run has no colour to keep, so
    # `Clear` and `nil` agree there and only there.
    it "leaves plain text plain when clearing a colour across a gap" do
      spans = [span(0, 2, color: red), span(6, 8, color: red)]
      Burl::UI::RichText.apply(spans, 0, 8,
        color: Burl::UI::RichText::ColorOp::Clear).should eq [] of Span
    end
  end
end

# --- #91: a span kind this parser does not understand ----------------
#
# The measurement this section was written from, taken before any of it
# existed, on a stored column carrying one bold span and one image span
# with one character typed at offset 0:
#
#     RichText.read     unreadable? false   spans 1
#     write_back        [{"from":1,"to":6,"bold":true,"italic":false}]
#     RichSpans.remap   [{"from":1,"to":6,...},{"from":7,"to":12,"kind":"image",...}]
#
# `unreadable? false` is the whole mechanism: the column parses CLEANLY,
# so `#write_back` took its `serialize(spans)` branch -- and preservation
# there was gated on `unreadable`, which an unknown key does not cause.
# `backend/`'s `RichSpans.remap` had it right, moving the unknown span
# from 6,11 to 7,12, so the offsets were never the problem.
describe Burl::UI::RichText do
  describe "a span carrying keys this parser cannot read" do
    image = %({"from":6,"to":11,"kind":"image","src":"cat.png"})
    both = %([{"from":0,"to":5,"bold":true},#{image}])

    it "keeps it through a parse" do
      spans = Burl::UI::RichText.parse(both)
      spans.size.should eq 2
      spans[1].json_unmapped["kind"].should eq "image"
      spans[1].json_unmapped["src"].should eq "cat.png"
    end

    # The clause `#plain?` was missing. Without it the span is
    # indistinguishable from one whose styling was just removed.
    it "does not call it plain, so normalize keeps it" do
      spans = Burl::UI::RichText.parse(both)
      spans[1].plain?.should be_false
      Burl::UI::RichText.normalize(spans).size.should eq 2
    end

    it "round-trips it through serialize" do
      out = Burl::UI::RichText.serialize(Burl::UI::RichText.parse(both))
      out.should contain %("kind":"image")
      out.should contain %("src":"cat.png")
    end

    # The case the measurement above actually caught.
    it "carries it through a write_back after an edit" do
      reading = Burl::UI::RichText.read(both)
      reading.unreadable.should be_false
      shifted = Burl::UI::RichText.shift(reading.spans, 0, 0, 1)
      out = Burl::UI::RichText.write_back(both, reading.unreadable, shifted,
        "hello world", "Xhello world")
      out.should_not be_nil
      out.not_nil!.should contain %("kind":"image")
      # And the offsets moved with the edit, the way the backend's remap
      # already moved them: 6,11 -> 7,12.
      out.not_nil!.should contain %("from":7)
      out.not_nil!.should contain %("to":12)
    end

    it "carries it through a slice" do
      spans = Burl::UI::RichText.parse(both)
      Burl::UI::RichText.slice(spans, 6, 11)[0].json_unmapped["kind"].should eq "image"
    end

    # Bolding a word must not delete an image anchored in it.
    it "carries it through a restyle of the run it sits on" do
      spans = Burl::UI::RichText.parse(both)
      out = Burl::UI::RichText.apply(spans, 6, 11, bold: true)
      out.size.should eq 2
      out[1].bold.should be_true
      out[1].json_unmapped["kind"].should eq "image"
    end

    # Two runs differing ONLY in a key this parser cannot read are not
    # the same run. They are adjacent and identical in styling, so
    # without `json_unmapped` in `#same_style?` `#normalize` fuses them --
    # merging one span's unknown payload into the other's extent,
    # silently, since neither side can be inspected from here.
    it "does not fuse it with an adjacent neighbour of identical styling" do
      spans = Burl::UI::RichText.parse(
        %([{"from":0,"to":5,"bold":true},{"from":5,"to":10,"bold":true,"kind":"image"}]))
      out = Burl::UI::RichText.normalize(spans)
      out.size.should eq 2
      out[0].json_unmapped.should be_empty
      out[1].json_unmapped["kind"].should eq "image"
    end
  end
end

# --- #91 piece 2: the image encoding ---------------------------------
#
# The carrier was ruled by Paul on #523: an image rides in `rich_spans`,
# which is in `Merkle.serialize_note`, so it is hashed and it travels.
# The accepted cost is that it goes to anybody handed the file, with no
# way to hold one back -- burl cannot distinguish "my other device" from
# "a copy I gave somebody", so "sync to me but not to them" was never on
# the table and a per-image private flag would be a promise the format
# cannot keep.
describe Burl::UI::RichText do
  describe ".image" do
    # Forced by `#normalize`'s opening `reject(&.empty?)`, not chosen:
    # a zero-width span is discarded by the first pass that touches it.
    it "occupies exactly one character, because a zero-width span cannot survive" do
      span = Burl::UI::RichText.image(4, "cat.png")
      span.from.should eq 4
      span.to.should eq 5
      span.empty?.should be_false
      Burl::UI::RichText.normalize([span]).size.should eq 1
    end

    it "reads back as an image" do
      Burl::UI::RichText.image(4, "cat.png").image?.should be_true
      Burl::UI::RichText.image(4, "cat.png").image_src.should eq "cat.png"
    end

    it "is not plain, so nothing drops it" do
      Burl::UI::RichText.image(4, "cat.png").plain?.should be_false
    end

    it "round-trips through the column" do
      json = Burl::UI::RichText.serialize([Burl::UI::RichText.image(4, "cat.png")])
      json.should contain %("kind":"image")
      back = Burl::UI::RichText.parse(json)
      back.size.should eq 1
      back[0].image_src.should eq "cat.png"
    end

    # A styling span is not an image, and a span of some OTHER kind is
    # not an image either -- it is carried, and `#image?` says no.
    it "says no to a styling span and to a kind it does not know" do
      Burl::UI::RichText::Span.new(0, 4, bold: true).image?.should be_false
      # **Carries a `src` of its own**, deliberately: a kind chosen
      # without one would pass this example even if `#image_src` never
      # checked the kind at all, which is what the first version did.
      other = Burl::UI::RichText.parse(%([{"from":0,"to":4,"kind":"video","src":"clip.mp4"}]))[0]
      other.image?.should be_false
      other.image_src.should be_nil
      # ...and it still survives, which is the whole point of reading the
      # kind out of `json_unmapped` rather than declaring it as a field.
      Burl::UI::RichText.serialize([other]).should contain %("kind":"video")
    end

    it "keeps the anchor when text is typed before it" do
      moved = Burl::UI::RichText.shift([Burl::UI::RichText.image(4, "cat.png")], 0, 0, 3)
      moved[0].from.should eq 7
      moved[0].image_src.should eq "cat.png"
    end

    it "survives a style applied over the run it anchors" do
      out = Burl::UI::RichText.apply([Burl::UI::RichText.image(4, "cat.png")], 4, 5, bold: true)
      out.size.should eq 1
      out[0].bold.should be_true
      out[0].image_src.should eq "cat.png"
    end

    # **Recorded, not decided.** #91's "what happens when the anchored
    # text is deleted outright" is open and belongs with #523's anchor
    # model. This asserts what `#shift` does TODAY, inherited rather than
    # chosen: the anchor character goes, the span collapses to `to <=
    # from`, and `#shift`'s `if to > from` drops it. Deleting the
    # character deletes the image.
    #
    # If that is later ruled wrong, this example goes red and is the
    # place to come and read that it was never a decision.
    it "loses the image when the anchor character is deleted (inherited behaviour)" do
      Burl::UI::RichText.shift([Burl::UI::RichText.image(4, "cat.png")], 4, 1, 0).should be_empty
    end
  end
end
