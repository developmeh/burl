require "./spec_helper"

# ADR-0031's policy, asserted where it is a pure function of its
# arguments. The two callers -- `burl_task_create` and the body editor
# -- have their own specs for *when* they write; this one is about what
# gets written and, more to the point, about the two cases where the
# answer is "nothing".
describe Burl::TaskDates do
  describe ".stamp" do
    it "gives an undated task the date it is handed" do
      line = Burl::TaskDates.stamp(
        Todotxt.parse_line("Buy milk @errands"), "2026-09-02").to_line
      line.should eq("2026-09-02 Buy milk @errands")
    end

    it "puts the date in the format's slot, after a leading priority" do
      # Not at the front of the string: `TodoLine#to_line` owns the
      # order, and a caller that prepended text would produce
      # `2026-09-02 (A) Call Mom`, which every todo.txt tool reads as an
      # undated task whose sentence begins with a parenthesis.
      line = Burl::TaskDates.stamp(
        Todotxt.parse_line("(A) Call Mom"), "2026-09-02").to_line
      line.should eq("(A) 2026-09-02 Call Mom")
    end

    it "leaves a task that already carries a creation date alone" do
      # The caller's date wins over burl's clock. A task keeps the date
      # it was created on, and a line that arrived with one has already
      # answered the question.
      original = "2026-01-05 Renew the passport"
      Burl::TaskDates.stamp(Todotxt.parse_line(original), "2026-09-02")
        .to_line.should eq(original)
    end

    it "declines the stamp when it would read back as a completion date" do
      # `x Buy milk` is a completed task with no completion date, which
      # the format permits and files contain. Its first date slot is the
      # completion one, so writing a creation date into it produces
      # `x 2026-09-02 Buy milk` -- a line that round-trips through
      # `#to_line` and means something different the next time anything
      # parses it. The stamp is refused rather than the line corrupted.
      original = "x Buy milk"
      stamped = Burl::TaskDates.stamp(Todotxt.parse_line(original), "2026-09-02")
      stamped.to_line.should eq(original)
      stamped.creation_date.should be_nil
    end

    it "stamps a completed task that does have a completion date" do
      # The slot after the completion date is unambiguous, so this one
      # is safe and is the shape ADR-0031's rule 1 is about: burl
      # completes a task today and both dates go on together.
      line = Burl::TaskDates.stamp(
        Todotxt.parse_line("x 2026-09-03 Buy milk"), "2026-09-02").to_line
      line.should eq("x 2026-09-03 2026-09-02 Buy milk")
      Todotxt.parse_line(line).creation_date.should eq("2026-09-02")
      Todotxt.parse_line(line).completion_date.should eq("2026-09-03")
    end

    it "will not date a task after its own completion" do
      # Found by a render scenario rather than designed: pasting an old
      # completed task into a note produced `x 2026-08-22 2026-08-23 ...`
      # -- created the day after it was finished. Nothing rejects that
      # downstream; it just reads as nonsense to the next person to open
      # the file. A completed task from before this rule therefore keeps
      # no creation date at all, which is the honest outcome: burl does
      # not know when it was made and today is provably not it.
      original = "x 2026-08-22 pri:A Email the list +burl"
      Burl::TaskDates.stamp(Todotxt.parse_line(original), "2026-08-23")
        .to_line.should eq(original)
      # Equal dates are fine -- completed the same day it was created is
      # the commonest task there is.
      Burl::TaskDates.stamp(Todotxt.parse_line("x 2026-08-23 Email the list"), "2026-08-23")
        .to_line.should eq("x 2026-08-23 2026-08-23 Email the list")
    end

    it "keeps indentation and the rest of the line byte-identical" do
      # #255: indentation is not part of todo.txt's grammar, the shard
      # keeps it in `Layout#indent`, and a stamp that moved it would
      # change what the reading view draws for every nested task.
      line = Burl::TaskDates.stamp(
        Todotxt.parse_line("    Sub-task due:2026-10-01 +burl"), "2026-09-02").to_line
      line.should eq("    2026-09-02 Sub-task due:2026-10-01 +burl")
    end
  end

  describe ".minted_on?" do
    it "reads the day out of a v7 block id" do
      # The first 48 bits of a UUIDv7 are the milliseconds since the
      # epoch at which it was generated, so the id already holds the
      # answer and ADR-0016's no-second-encoding rule is kept.
      #
      # Built by hand because `UUID.v7` takes a `Random` and not a
      # `Time` -- there is no way to ask the stdlib for a v7 that says
      # some other day, and a spec that used the real generator could
      # only ever assert "today", which the next example does on
      # purpose.
      moment = Time.utc(2026, 3, 14, 9, 26, 53)
      id = moment.to_unix_ms.to_s(16).rjust(12, '0') + "7" + "0" * 19
      id.size.should eq(32)
      Burl::TaskDates.minted_on?(id).should eq(moment.to_local.to_s("%Y-%m-%d"))
    end

    it "reads back an id `Blocks` actually mints" do
      # The generator, not a hand-built id: `Blocks.new_stable_id`
      # returns a dashless `hexstring`, and a change there that broke
      # the offsets below would otherwise be invisible until a real
      # task got a date from 1970.
      Burl::TaskDates.minted_on?(Burl::Blocks.new_stable_id)
        .should eq(Time.local.to_s("%Y-%m-%d"))
    end

    it "has no answer for a line burl has never stored" do
      # `TextEditor#line_id`'s nil, which is ADR-0031's rule 2: nothing
      # to infer, so the caller's clock is what is right.
      Burl::TaskDates.minted_on?(nil).should be_nil
    end

    it "has no answer for a derived id" do
      # `LinkIdentity`'s `virtual:1:<hash>` namespace is a hash of a
      # title and carries no time at all. Reading its first twelve
      # characters as a millisecond count would produce a confident date
      # from nothing, which is worse than having none.
      derived = Burl::LinkIdentity.derived_stable_id("Getting started")
      Burl::TaskDates.minted_on?(derived).should be_nil
    end

    it "has no answer for a uuid that is not version 7" do
      Burl::TaskDates.minted_on?(UUID.random.to_s.delete('-')).should be_nil
    end
  end

  describe ".restamp_marker" do
    it "moves a lone date out of the completion slot, where a typed marker put it" do
      # The defect in one line. `2026-08-22` was a creation date until
      # somebody typed two characters; todo.txt puts the first date
      # after a marker in the **completion** slot, so it became a
      # completion date and the task started claiming it was finished on
      # the day it was made and never made at all.
      Burl::TaskDates.restamp_marker("x 2026-08-22 Call Mom", "2026-09-12")
        .should eq("x 2026-09-12 2026-08-22 Call Mom")
    end

    it "is ADR-0031 rule 1's shape, priority and tags carried through" do
      # `#completed` rather than a field assignment, and this is the
      # example that shows why. The priority ends up **after both
      # dates** -- `x <completion> <creation> (A) text` -- which is the
      # spelling every other todo.txt tool reads. Setting the fields by
      # hand at a call site produces `x (A) <date> ...` instead, which
      # burl reads back perfectly and nothing else does; that sentence
      # is `App#toggle_todo!`'s and this is it asserted.
      #
      # The expectation was written the other way round first and the
      # run corrected it. Left recorded rather than quietly fixed,
      # because the shape is not the one it looks like it should be.
      Burl::TaskDates.restamp_marker("x (A) 2026-08-22 Call Mom @phone +family", "2026-09-12")
        .should eq("x 2026-09-12 2026-08-22 (A) Call Mom @phone +family")
    end

    it "refuses every line that is not one date short of the completed form" do
      # Each nil has its own reason and all of them are *leave it
      # alone*, which is the side to fail on.
      #
      # Already both dates: correct, and not this method's business.
      Burl::TaskDates.restamp_marker("x 2026-09-12 2026-08-22 Call Mom", "2026-09-12").should be_nil
      # No date at all behind the marker: there is nothing in the wrong
      # slot, and adoption is what serves that line.
      Burl::TaskDates.restamp_marker("x Call Mom", "2026-09-12").should be_nil
      # Not done: nothing has been marked.
      Burl::TaskDates.restamp_marker("2026-08-22 Call Mom", "2026-09-12").should be_nil
    end

    it "reads the marker slot and not the first letter" do
      # The distinction #522 exists for. A leading `x` is a marker at
      # position zero and a word everywhere else, and the anchored match
      # is what tells `x-ray` from `x `.
      #
      # It is belt and braces over the parse above -- a line the parser
      # calls done with a completion date **has** a marker -- and it is
      # kept because a reader meeting `todo.done` alone would have to go
      # and check that the shard agrees about where a marker can sit.
      Burl::TaskDates.restamp_marker("x-ray 2026-08-22 notes", "2026-09-12").should be_nil
    end
  end
end
