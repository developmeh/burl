require "./spec_helper"
require "../src/burl_ui/filter_picker"

# The drawer's filter completion (#507 AC 2): which rows the typed
# text offers over the file's vocabulary, and what Enter accepts.
# Specced against a real `.burl`, the way the vocabulary itself is.

private alias FP = Burl::UI::FilterPicker
private alias Vocabulary = Burl::Search::Vocabulary
private alias Tag = Burl::Search::Tag
private alias TagKind = Burl::Search::TagKind
private alias Pair = Burl::Search::Pair
private alias PairKey = Burl::Search::PairKey
private alias Priority = Burl::Search::Priority

private def with_vocabulary(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Chores", "(A) Call Mom +Family @phone\nPay rent +Home @desk due:2026-09-12\nMow lawn +Home @garden", format: "todotxt")
    notes.create(nil, "Plan", "- [ ] Ship the plan +burl @desk\n- [x] Draft it +burl ike:high", format: "markdown")
    yield Vocabulary.of(db.db)
  end
end

describe Burl::UI::FilterPicker do
  describe ".run" do
    it "offers the vocabulary's rows for the typed prefix, most-used first, with counts" do
      with_vocabulary do |vocabulary|
        rows = FP.run(vocabulary, "")
        rows.size.should eq(FP::DEFAULT_LIMIT)
        rows.first(3).map { |r| {r.label, r.count} }.should eq([{"+Home", 2}, {"+burl", 2}, {"@desk", 2}])
        FP.run(vocabulary, "+f").map(&.label).should eq(["+Family"])
        FP.run(vocabulary, "zzz").should be_empty
      end
    end

    # **This example asserted the defect, and that is why it survived.**
    # Until #521 it required `(A)` to be *unacceptable* -- the exact
    # behaviour Paul reported as "priority and kv k are grayed out. they
    # count but are grayed". It was written when the query genuinely
    # could not hold a priority, and it kept passing for weeks after
    # #507 made it able to, because nothing re-reads an assertion whose
    # premise has moved.
    #
    # So the fix could not be verified against this suite: the suite was
    # the thing pinning the bug in place. It went red on the fix, which
    # is the only reason the pinning was visible at all -- a change is a
    # coverage probe, and what it breaks names what was asserting the
    # old answer.
    #
    # **And it happened twice.** The paragraph above is #521 and the
    # priority; the same example then held the pair key greyed, on the
    # same kind of premise -- "a key is half a term" -- which stopped
    # being true when Paul asked for the wildcard in #519. Both halves
    # of this example asserted, in turn, the thing a person was
    # reporting as broken.
    #
    # The control it carried is not deleted, it moves: what stopped a
    # careless "make everything acceptable" from passing was having
    # something unacceptable on the list, and that now lives in
    # `search_vocabulary_spec.cr` on a malformed pair value, which is
    # the only nil `Entry#term` still answers. Asserting it here too
    # would be asserting the backend's guard through a widget.
    #
    # What this example is for now is the half only the picker can
    # say: the row is **live** rather than greyed, and both members of
    # the completion -- the key and one of its values -- are offered
    # together by the same typed prefix.
    it "lists a pair key and its values live, neither hidden" do
      with_vocabulary do |vocabulary|
        FP.run(vocabulary, "due").map { |r| {r.label, r.acceptable?} }
          .should eq([{"due:", true}, {"due:2026-09-12", true}])
        FP.run(vocabulary, "(").map { |r| {r.label, r.acceptable?} }.should eq([{"(A)", true}])
        FP.run(vocabulary, "+bu").map(&.acceptable?).should eq([true])
        # Typing the colon narrows to the values, which is Paul's
        # "once I get to the `:` I want it to show me an additional
        # filter with possible values" seen from the widget.
        FP.run(vocabulary, "ike:").map { |r| {r.label, r.acceptable?} }
          .should eq([{"ike:high", true}])
      end
    end
  end

  describe ".accept" do
    it "takes the selected row's term, with the file's own case" do
      with_vocabulary do |vocabulary|
        rows = FP.run(vocabulary, "+h")
        FP.accept(rows, 0, "+h").should eq(Tag.new(kind: TagKind::Project, name: "Home"))
      end
    end

    it "takes a pair key as the wildcard and a pair value as the whole pair" do
      with_vocabulary do |vocabulary|
        rows = FP.run(vocabulary, "due")
        FP.accept(rows, 0, "due").should eq(PairKey.new(key: "due"))
        # Row 1 is the value under the same typed prefix, so the two
        # come off one completion rather than two interactions -- and
        # they are different terms, not one standing in for the other.
        FP.accept(rows, 1, "due").should eq(Pair.new(key: "due", value: "2026-09-12"))
      end
    end

    it "takes the typed text as a term when nothing matched and it spells one" do
      with_vocabulary do |vocabulary|
        FP.accept(FP::EMPTY, 0, "+design").should eq(Tag.new(kind: TagKind::Project, name: "design"))
        FP.accept(FP::EMPTY, 0, "@train ").should eq(Tag.new(kind: TagKind::Context, name: "train"))
        FP.accept(FP::EMPTY, 0, "design").should be_nil
        FP.accept(FP::EMPTY, 0, "+").should be_nil
        FP.accept(FP::EMPTY, 0, "+two words").should be_nil
      end
    end

    # #519, and the ruling behind it is Paul's own: *should `(Z)` on a
    # file with no `(Z)` be accepted? Yes, for symmetry with the tag
    # arms that already take an unused `+design`* (2026-09-13). He
    # answered about priority; kv is extended from his reason rather
    # than from his case, because the reason he gave was the symmetry
    # and it says nothing specific to a letter.
    #
    # Every term here is one **no task in the file carries**, which is
    # not incidental: `.accept` only reaches `typed_term` when no row
    # matched, so anything the file does carry arrives as a row and
    # never through this path. A fixture using `ike:high` would be
    # testing the row instead and would pass with `typed_term` gutted.
    it "takes a typed priority, pair and wildcard the file does not carry" do
      with_vocabulary do |vocabulary|
        vocabulary.map(&.label).should_not contain("(Z)")
        FP.accept(FP::EMPTY, 0, "(Z)").should eq(Priority.new(letter: 'Z'))
        FP.accept(FP::EMPTY, 0, "ike:later").should eq(Pair.new(key: "ike", value: "later"))
        FP.accept(FP::EMPTY, 0, "sprint:").should eq(PairKey.new(key: "sprint"))
      end
    end

    # The two refusals `typed_term` keeps that the file's own grammar
    # does not, stated as assertions rather than as a comment: the
    # field is one term, and exclusion is a gesture on a chip.
    it "refuses whitespace and a leading minus, which the saved-view grammar allows" do
      with_vocabulary do |_|
        # The control: `SmartView.term_of` reads both of these, so
        # these lines measure this method's own gates and not a
        # shared refusal.
        Burl::SmartView.term_of("-+home").should_not be_nil
        FP.accept(FP::EMPTY, 0, "-+home").should be_nil
        FP.accept(FP::EMPTY, 0, "-ike:high").should be_nil
        FP.accept(FP::EMPTY, 0, "ike:two words").should be_nil
      end
    end
  end
end
