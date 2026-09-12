require "./spec_helper"

# The words `+ filter` completes over (#507, AC 2): the file's own
# projects, contexts and pair keys, counted. Specced against a real
# `.burl` with no display, the way `search_query_spec.cr` is.

private alias Vocabulary = Burl::Search::Vocabulary
private alias Family = Burl::Search::Vocabulary::Family

private def with_vocabulary(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Chores", "(A) Call Mom +Family @phone\nPay rent +Home @desk due:2026-09-12\nx 2026-09-01 Mow lawn +Home @garden", format: "todotxt")
    notes.create(nil, "Plan", "Some prose +NotATask\n\n- [ ] Ship the plan +burl @desk\n- [x] Draft it +burl ike:high", format: "markdown")
    notes.create(nil, "Scratch", "- [ ] looks like a task +Nope", format: "plain")
    yield Vocabulary.of(db.db)
  end
end

private def entry(entries : Array(Vocabulary::Entry), family : Family, name : String) : Vocabulary::Entry
  entries.find { |e| e.family == family && e.name == name } ||
    raise "no #{family} #{name.inspect} in #{entries.map(&.label)}"
end

describe Burl::Search::Vocabulary do
  it "counts projects, contexts and pair keys across todotxt and markdown tasks" do
    with_vocabulary do |entries|
      entry(entries, Family::Project, "Home").count.should eq(2)
      entry(entries, Family::Project, "Family").count.should eq(1)
      entry(entries, Family::Project, "burl").count.should eq(2)
      entry(entries, Family::Context, "desk").count.should eq(2)
      entry(entries, Family::Context, "phone").count.should eq(1)
      entry(entries, Family::Context, "garden").count.should eq(1)
      entry(entries, Family::PairKey, "due").count.should eq(1)
      entry(entries, Family::PairKey, "ike").count.should eq(1)
      entry(entries, Family::Priority, "A").count.should eq(1)
      entry(entries, Family::Priority, "A").label.should eq("(A)")
    end
  end

  it "counts done tasks, and nothing that is not a task" do
    with_vocabulary do |entries|
      # `x 2026-09-01 Mow lawn +Home @garden` is done and still a word.
      entry(entries, Family::Context, "garden").count.should eq(1)
      # Prose in a markdown note, and a `- [ ]` in a plain note, are not
      # tasks and carry no vocabulary.
      entries.none? { |e| e.name == "NotATask" }.should be_true
      entries.none? { |e| e.name == "Nope" }.should be_true
    end
  end

  it "orders by count, then family, then name, so a tie is the same order everywhere" do
    with_vocabulary do |entries|
      entries.first(3).map(&.count).should eq([2, 2, 2])
      entries.first(3).map(&.label).should eq(["+Home", "+burl", "@desk"])
      entries.map(&.count).should eq(entries.map(&.count).sort.reverse)
    end
  end

  # #521. Paul: "priority and kv k are grayed out. they count but are
  # grayed". Priority was greyed because this method still answered nil
  # for it, long after `Search::Term` was widened to hold one -- the
  # comment above it described the widening as pending, so it read as
  # not done.
  #
  # **The pair key staying nil is a positive control, not an omission.**
  # Without that line this example passes for a change that made every
  # family acceptable, which is the wrong fix: `Search::Pair` is a key
  # *and* a value, so `due:` alone is half a term. The split is asserted
  # so it cannot be closed by accident.
  #
  # ## #519 step 2 is expected to make that line false
  #
  # Paul's design is that `ike:` becomes a filter in its own right --
  # *any task carrying an `ike` key* -- and also the gateway to its
  # values. When that lands, a `PairKey` **will** have a term and this
  # assertion goes red. **That is the work succeeding, so change it
  # rather than working around it.**
  #
  # What to preserve is the *shape* and not the value: this line is here
  # to separate a deliberate widening from a careless one. If every
  # family becomes acceptable, find another separating condition — do
  # not delete the control and leave the example unable to fail.
  #
  # Said here as well as on #519 because the person who turns this red
  # is reading the example, not the ticket. A red assertion reads as a
  # regression unless somebody already knows it was meant to go red, and
  # the one who knows wrote it and will not be here.
  it "makes a chip of a project, a context or a priority, and none of a pair key" do
    with_vocabulary do |entries|
      entry(entries, Family::Project, "burl").term.should eq(
        Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "burl"))
      entry(entries, Family::Context, "desk").term.should eq(
        Burl::Search::Tag.new(kind: Burl::Search::TagKind::Context, name: "desk"))
      entry(entries, Family::Priority, "A").term.should eq(
        Burl::Search::Priority.new(letter: 'A'))
      entry(entries, Family::PairKey, "due").term.should be_nil
      entry(entries, Family::PairKey, "due").label.should eq("due:")
    end
  end

  # The half Paul actually sees. `#term` is what `acceptable?` reads in
  # `filter_picker.cr`, so "has a term" and "the row can be accepted"
  # are one fact -- and putting the result into a query is what says the
  # chip survives the trip rather than merely being constructed.
  it "puts an accepted priority into the query, and a pair key has no term to put" do
    with_vocabulary do |entries|
      priority = entry(entries, Family::Priority, "A").term
      priority.should_not be_nil
      query = Burl::Search::Query.new.with_term(priority.not_nil!)
      query.terms.map(&.label).should eq(["(A)"])

      # The control beside it rather than in its own example: the same
      # call on a pair key has nothing to pass. A fix that made `due:`
      # acceptable would produce a term here and fail this line.
      #
      # **#519 step 2 is that fix, and is expected to turn this red** —
      # see the example above for what to keep when it does. The two
      # lines go together: this one and the one up there are the same
      # control asserted at two depths, so a change should move both or
      # neither.
      entry(entries, Family::PairKey, "due").term.should be_nil
    end
  end

  describe ".matching" do
    it "narrows by a leading sigil, and by prefix without one" do
      with_vocabulary do |entries|
        Vocabulary.matching(entries, "+").map(&.label).should eq(["+Home", "+burl", "+Family"])
        Vocabulary.matching(entries, "@d").map(&.label).should eq(["@desk"])
        Vocabulary.matching(entries, "d").map(&.label).should eq(["@desk", "due:"])
        Vocabulary.matching(entries, "(").map(&.label).should eq(["(A)"])
        Vocabulary.matching(entries, "(a)").map(&.label).should eq(["(A)"])
        Vocabulary.matching(entries, "").size.should eq(entries.size)
      end
    end

    it "matches case-insensitively and keeps the file's own case" do
      with_vocabulary do |entries|
        Vocabulary.matching(entries, "+home").map(&.name).should eq(["Home"])
        Vocabulary.matching(entries, "FAM").map(&.label).should eq(["+Family"])
      end
    end

    it "offers nothing for a sigil the file does not use that way" do
      with_vocabulary do |entries|
        Vocabulary.matching(entries, "+zzz").should be_empty
        Vocabulary.matching(entries, "@Home").should be_empty
      end
    end
  end

  describe "the source file" do
    it "requires nothing at all" do
      source = File.read(File.join(__DIR__, "..", "src", "burl", "search_vocabulary.cr"))
      source.lines.select(&.match(/^\s*require\b/)).should be_empty
    end

    it "is reached by a plain require of the shard" do
      # The UI shard sees this module only through `burl.cr`; a file
      # nothing requires compiles here and fails there.
      source = File.read(File.join(__DIR__, "..", "src", "burl.cr"))
      source.should contain(%(require "./burl/search_vocabulary"))
    end
  end
end
