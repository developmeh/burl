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

  it "makes a chip of a project or a context, and none yet of a pair key or a priority" do
    with_vocabulary do |entries|
      entry(entries, Family::Project, "burl").term.should eq(
        Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "burl"))
      entry(entries, Family::Context, "desk").term.should eq(
        Burl::Search::Tag.new(kind: Burl::Search::TagKind::Context, name: "desk"))
      entry(entries, Family::PairKey, "due").term.should be_nil
      entry(entries, Family::PairKey, "due").label.should eq("due:")
      entry(entries, Family::Priority, "A").term.should be_nil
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
