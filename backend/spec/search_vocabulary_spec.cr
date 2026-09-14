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

  # #519's vocabulary half. `.of` counted `todo.pairs.each_key` and
  # nothing anywhere distinguished `ike:high` from `ike:low`, so "the
  # autocomplete covers both" had nothing to complete over.
  it "counts a pair's value as its own word, beside the key" do
    with_vocabulary do |entries|
      entry(entries, Family::PairValue, "due:2026-09-12").count.should eq(1)
      entry(entries, Family::PairValue, "ike:high").count.should eq(1)
      # The whole `key:value` is the name, because the value alone
      # names no filter: two keys can carry `high` and mean different
      # things.
      entry(entries, Family::PairValue, "ike:high").label.should eq("ike:high")
      entries.none? { |e| e.family == Family::PairValue && e.name == "high" }.should be_true
    end
  end

  # Two values under one key, which is the case the key's own count
  # exists to be different from -- and the case a single `each_key`
  # walk could not see at all.
  it "counts one key once per task and each of its values separately" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "K", "a ike:high\nb ike:high\nc ike:low", format: "todotxt")
      entries = Vocabulary.of(db.db)
      entry(entries, Family::PairKey, "ike").count.should eq(3)
      entry(entries, Family::PairValue, "ike:high").count.should eq(2)
      entry(entries, Family::PairValue, "ike:low").count.should eq(1)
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

  # #521, then #519. Paul: "priority and kv k are grayed out. they
  # count but are grayed". Priority was greyed because this method
  # answered nil for it long after `Search::Term` was widened to hold
  # one; the pair key was greyed because the comment saying a key is
  # half a filter outlived the decision it described. Both are terms
  # now.
  #
  # ## The control this example is, and how it moved
  #
  # It asserted that a `PairKey` has **no** term, and that line was a
  # positive control rather than an omission: without something in the
  # unacceptable column, a change making *every* family acceptable
  # would pass here, and "make it all acceptable" is the careless
  # version of this fix.
  #
  # #519 made that line false on purpose -- the ticket said so before
  # the work started -- so the control moved rather than being deleted,
  # which is what the instruction on the ticket asked for: keep the
  # *shape*, find another separating condition.
  #
  # **The condition it moved to is malformation, not family.** A
  # `PairValue` names a whole `key:value`, so one whose name carries no
  # colon is not a pair and `#term` refuses it instead of minting
  # `Pair.new(key: name, value: "")`. `.of` never builds such an entry;
  # `Entry` is a public record and this spec, the MCP surface and any
  # future caller can. That is the column a careless widening -- one
  # that returned a term for anything with a name -- would empty, and
  # it is why this example can still fail.
  #
  # Said at length here as well as on the ticket because the person who
  # turns an assertion like this red is reading the example, not the
  # tracker.
  it "makes a chip of every family, and refuses a pair value that is not a pair" do
    with_vocabulary do |entries|
      entry(entries, Family::Project, "burl").term.should eq(
        Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "burl"))
      entry(entries, Family::Context, "desk").term.should eq(
        Burl::Search::Tag.new(kind: Burl::Search::TagKind::Context, name: "desk"))
      entry(entries, Family::Priority, "A").term.should eq(
        Burl::Search::Priority.new(letter: 'A'))
      entry(entries, Family::PairKey, "due").term.should eq(
        Burl::Search::PairKey.new(key: "due"))
      entry(entries, Family::PairKey, "due").label.should eq("due:")
      entry(entries, Family::PairValue, "due:2026-09-12").term.should eq(
        Burl::Search::Pair.new(key: "due", value: "2026-09-12"))
      entry(entries, Family::PairValue, "due:2026-09-12").label.should eq("due:2026-09-12")

      # The separating condition, and the only nil left. Constructed
      # rather than found, because `.of` cannot produce one -- which is
      # the point: it is reachable by anybody holding the type.
      Vocabulary::Entry.new(Family::PairValue, "nocolon", 1).term.should be_nil
    end
  end

  # The half Paul actually sees. `#term` is what `acceptable?` reads in
  # `filter_picker.cr`, so "has a term" and "the row can be accepted"
  # are one fact -- and putting the result into a query is what says the
  # chip survives the trip rather than merely being constructed.
  it "puts an accepted priority, pair key and pair value into the query" do
    with_vocabulary do |entries|
      priority = entry(entries, Family::Priority, "A").term
      priority.should_not be_nil
      query = Burl::Search::Query.new.with_term(priority.not_nil!)
      query.terms.map(&.label).should eq(["(A)"])

      # The two #519 added, at the same depth: constructed by `#term`
      # **and** carried by a query, because a record that merely
      # compiles is not the same claim as a chip that survives the
      # trip. `#label` rather than the record, so a change to how a
      # wildcard is written for a person fails here too.
      key = entry(entries, Family::PairKey, "ike").term
      key.should_not be_nil
      Burl::Search::Query.new.with_term(key.not_nil!).terms.map(&.label).should eq(["ike:"])

      value = entry(entries, Family::PairValue, "ike:high").term
      value.should_not be_nil
      Burl::Search::Query.new.with_term(value.not_nil!).terms.map(&.label).should eq(["ike:high"])

      # And together, which is the pair the wildcard exists beside:
      # they are two terms rather than one absorbing the other.
      both = Burl::Search::Query.new.with_term(key.not_nil!).with_term(value.not_nil!)
      both.terms.map(&.label).should eq(["ike:", "ike:high"])
      both.pair_keys.map(&.key).should eq(["ike"])
      both.pairs.map(&.value).should eq(["high"])
    end
  end

  describe ".matching" do
    it "narrows by a leading sigil, and by prefix without one" do
      with_vocabulary do |entries|
        Vocabulary.matching(entries, "+").map(&.label).should eq(["+Home", "+burl", "+Family"])
        Vocabulary.matching(entries, "@d").map(&.label).should eq(["@desk"])
        Vocabulary.matching(entries, "d").map(&.label).should eq(["@desk", "due:", "due:2026-09-12"])
        Vocabulary.matching(entries, "(").map(&.label).should eq(["(A)"])
        Vocabulary.matching(entries, "(a)").map(&.label).should eq(["(A)"])
        Vocabulary.matching(entries, "").size.should eq(entries.size)
      end
    end

    # Paul's sentence for #519, asserted as one: *"So I can get all
    # `ike:` or `ike:do` and the autocomplete covers both."*
    #
    # Both halves matter and the second is the one with a mechanism
    # behind it. Typing the key offers the key **and** its values;
    # typing the colon drops the key and leaves the values, because a
    # `PairKey` is named `ike` and a `PairValue` `ike:high`, so only
    # the values carry a colon to match. No case in `.split_typed`
    # answers this -- the existing prefix rule does.
    it "offers a key and its values together, and only the values once the colon is typed" do
      with_vocabulary do |entries|
        Vocabulary.matching(entries, "ike").map(&.label).should eq(["ike:", "ike:high"])
        Vocabulary.matching(entries, "ike:").map(&.label).should eq(["ike:high"])
        # And the negative control: the key's own row is gone rather
        # than merely re-sorted, so this cannot pass by ordering.
        Vocabulary.matching(entries, "ike:").map(&.family)
          .should eq([Family::PairValue])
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
