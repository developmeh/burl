require "./spec_helper"

# #325's vocabulary, asserted where it is a pure function of a line.
# The renderer has its own render scenarios for what the grid *looks*
# like; this is about what a quadrant is, which lines have one, and the
# two places the module deliberately answers differently in each
# direction.
describe Burl::Ike do
  describe ".of" do
    it "reads the quadrant off the line's ike: pair" do
      Burl::Ike.of(Todotxt.parse_line("(A) Ship the release ike:do"))
        .should eq("do")
      Burl::Ike.of(Todotxt.parse_line("(A) Write the ADR ike:schedule"))
        .should eq("schedule")
      Burl::Ike.of(Todotxt.parse_line("(C) Answer the survey ike:delegate"))
        .should eq("delegate")
      Burl::Ike.of(Todotxt.parse_line("(C) Tidy the bench dir ike:drop"))
        .should eq("drop")
    end

    it "answers nil for a line with no pair, which is most lines" do
      Burl::Ike.of(Todotxt.parse_line("Buy milk @errands")).should be_nil
    end

    it "answers nil for a value burl does not recognise" do
      # Unrecognised and absent are the same answer on purpose:
      # `ike:someday` is a value somebody's other tool could write, and a
      # matrix with a fifth quadrant nobody chose is worse than a task
      # that is simply not drawn. The text keeps whatever it said.
      Burl::Ike.of(Todotxt.parse_line("Learn Welsh ike:someday")).should be_nil
    end

    it "does not confuse the quadrant with the priority or the due date" do
      # **The pair IS the quadrant.** Deriving it from `priority` and
      # `due:` with the pair as an override was proposed and rejected --
      # two encodings that can disagree is the failure #291 was careful
      # to avoid -- so an urgent, overdue, top-priority task with no pair
      # is in no quadrant at all, and the reader must not be tempted.
      urgent = Todotxt.parse_line("(A) Ship the release due:2026-01-01")
      Burl::Ike.of(urgent).should be_nil

      # ...and the converse, which is the same decision from the side
      # people find surprising: `(A) ... ike:drop` is not a
      # contradiction. Priority is ordering, the quadrant is triage, and
      # they are allowed to disagree.
      contradiction = Todotxt.parse_line("(A) Tidy the bench dir ike:drop")
      contradiction.priority.should eq('A')
      Burl::Ike.of(contradiction).should eq("drop")
    end

    it "reads a completed task's quadrant like any other line's" do
      # A finished task is still in the quadrant somebody put it in.
      # Whether the view *draws* it is #296's filter's business, not
      # this module's.
      Burl::Ike.of(Todotxt.parse_line("x 2026-09-01 Ship the release ike:do"))
        .should eq("do")
    end

    it "reads a raw line as well as a parsed one" do
      Burl::Ike.of("(A) Ship the release ike:do").should eq("do")
    end
  end

  describe ".index" do
    it "reports Eisenhower's own order, which is what the grid lays out" do
      Burl::Ike.index(Todotxt.parse_line("a ike:do")).should eq(0)
      Burl::Ike.index(Todotxt.parse_line("a ike:schedule")).should eq(1)
      Burl::Ike.index(Todotxt.parse_line("a ike:delegate")).should eq(2)
      Burl::Ike.index(Todotxt.parse_line("a ike:drop")).should eq(3)
      Burl::Ike.index(Todotxt.parse_line("a")).should be_nil
    end
  end

  describe ".assign" do
    it "puts a line in a quadrant" do
      Burl::Ike.assign(Todotxt.parse_line("Buy milk @errands"), "do").to_line
        .should eq("Buy milk @errands ike:do")
    end

    it "moves a line between quadrants in place" do
      # In place rather than appended: `#with_pair` rewrites the token
      # where it stands, so a drag across the grid does not shuffle the
      # words of somebody's sentence.
      moved = Burl::Ike.assign(
        Todotxt.parse_line("(A) Ship the release ike:do due:2026-09-04"), "schedule")
      moved.to_line.should eq("(A) Ship the release ike:schedule due:2026-09-04")
    end

    it "takes a line out of the matrix entirely when given nil" do
      Burl::Ike.assign(Todotxt.parse_line("Buy milk ike:drop @errands"), nil).to_line
        .should eq("Buy milk @errands")
    end

    it "leaves priority and due alone in both directions" do
      # Nothing may sync the quadrant with either. This is the assertion
      # behind that sentence: the pair goes on and comes off and the two
      # other fields are untouched.
      line = Todotxt.parse_line("(A) Ship the release due:2026-09-04")
      assigned = Burl::Ike.assign(line, "drop")
      assigned.priority.should eq('A')
      assigned.due.should eq("2026-09-04")

      cleared = Burl::Ike.assign(assigned, nil)
      cleared.priority.should eq('A')
      cleared.due.should eq("2026-09-04")
      cleared.to_line.should eq(line.to_line)
    end

    it "refuses a value that is not a quadrant" do
      # `.of` tolerates somebody else's `ike:someday` and this refuses to
      # write one, and the asymmetry is deliberate: reading a value burl
      # does not know and *creating* one are different acts, and only the
      # second is this module's responsibility. Without the refusal,
      # `.of`'s tolerance would become a way to invent a fifth quadrant
      # by accident.
      expect_raises(ArgumentError, /not an Eisenhower quadrant/) do
        Burl::Ike.assign(Todotxt.parse_line("Learn Welsh"), "someday")
      end
    end
  end

  describe "the vocabulary itself" do
    it "spells the fourth quadrant drop, never delete" do
      # Eisenhower's fourth is canonically *Delete*, and burl has real
      # delete verbs -- `burl_note_delete`, `burl_task_delete`,
      # `Notes#delete` -- so a value spelled `delete` beside them would be
      # ambiguous in review and in conversation. This is that decision
      # written where renaming it fails.
      Burl::Ike::QUADRANTS.should_not contain("delete")
      Burl::Ike::QUADRANTS.should contain("drop")
    end

    it "keys on ike:, after I Like Ike" do
      # Dwight Eisenhower's 1952 campaign slogan, and the key is the
      # mnemonic: the slogan tells you what the key is called and the key
      # tells you which matrix this is. Pinned here because the token
      # outlives the feature -- it sits in people's text forever and
      # other todo.txt tools show it raw -- so renaming it must be a
      # decision rather than a refactor.
      Burl::Ike::KEY.should eq("ike")
    end

    it "offers exactly four quadrants, in Eisenhower's order" do
      Burl::Ike::QUADRANTS.should eq(%w[do schedule delegate drop])
    end

    it "labels a quadrant by its own value" do
      # Derived rather than a second list, so the drift is
      # unrepresentable instead of merely detected -- `TODO_PRIORITY_LABELS`'
      # argument one shard up.
      Burl::Ike::QUADRANTS.each do |quadrant|
        Burl::Ike.label(quadrant).should eq(quadrant.upcase)
      end
    end
  end
end
