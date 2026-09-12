require "./spec_helper"
require "../src/burl_ui/filter_picker"

# The drawer's filter completion (#507 AC 2): which rows the typed
# text offers over the file's vocabulary, and what Enter accepts.
# Specced against a real `.burl`, the way the vocabulary itself is.

private alias FP = Burl::UI::FilterPicker
private alias Vocabulary = Burl::Search::Vocabulary
private alias Tag = Burl::Search::Tag
private alias TagKind = Burl::Search::TagKind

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
    # The pair key stays greyed and is asserted alongside deliberately,
    # so a change that made *every* family acceptable -- the wrong fix
    # -- fails here rather than passing.
    it "lists a pair key greyed and a priority live, neither hidden" do
      with_vocabulary do |vocabulary|
        FP.run(vocabulary, "due").map { |r| {r.label, r.acceptable?} }.should eq([{"due:", false}])
        FP.run(vocabulary, "(").map { |r| {r.label, r.acceptable?} }.should eq([{"(A)", true}])
        FP.run(vocabulary, "+bu").map(&.acceptable?).should eq([true])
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

    it "accepts nothing for a pair key, which is half a term" do
      with_vocabulary do |vocabulary|
        rows = FP.run(vocabulary, "due")
        FP.accept(rows, 0, "due").should be_nil
      end
    end

    it "takes the typed text as a term when nothing matched and it spells one" do
      with_vocabulary do |vocabulary|
        FP.accept(FP::EMPTY, 0, "+design").should eq(Tag.new(kind: TagKind::Project, name: "design"))
        FP.accept(FP::EMPTY, 0, "@train ").should eq(Tag.new(kind: TagKind::Context, name: "train"))
        FP.accept(FP::EMPTY, 0, "design").should be_nil
        FP.accept(FP::EMPTY, 0, "+").should be_nil
        FP.accept(FP::EMPTY, 0, "+two words").should be_nil
        FP.accept(FP::EMPTY, 0, "ike:high").should be_nil
      end
    end
  end
end
