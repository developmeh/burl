require "./spec_helper"

# #292's second half, asserted where it is a pure function of its
# arguments. Its two callers -- the body editor's leave pass and
# `burl_task_complete` -- have their own specs for *when* they write and
# for which lines they call this about; this one is about what comes
# back, and about the cases where the answer is "nothing at all".
describe Burl::MarkdownFlush do
  describe ".adopted?" do
    it "is the creation date, and reads nothing else" do
      Burl::MarkdownFlush.adopted?("- [ ] 2026-09-02 Call Mom +family").should be_true
      Burl::MarkdownFlush.adopted?("- [ ] Call Mom +family").should be_false
    end

    it "finds the date behind every sentinel cmark accepts" do
      # Indent, ordered markers, a shouted box: `MARKER_SOURCE` is one
      # string shared by the locator and the cut, and this is the shape
      # of line that would notice the two drifting apart.
      Burl::MarkdownFlush.adopted?("    * [ ] 2026-09-02 nested").should be_true
      Burl::MarkdownFlush.adopted?("10. [X] 2026-09-02 shouted").should be_true
      Burl::MarkdownFlush.adopted?("  - [x] 2026-09-02 indented").should be_true
    end

    it "is false for a line with no sentinel at all" do
      # Same answer for the same reason: there is no todo.txt half that
      # could have been stamped.
      Burl::MarkdownFlush.adopted?("2026-09-02 not a checkbox line").should be_false
      Burl::MarkdownFlush.adopted?("").should be_false
    end
  end

  describe ".flush" do
    it "leaves a line burl has never written completely alone" do
      # The whole of the ruling, in the case that decides whether it is
      # safe: a markdown note written before this grammar, opened and
      # read and not edited. Nothing is rewritten, so nothing is
      # reinterpreted, so nothing is un-completed.
      Burl::MarkdownFlush.flush("- [x] read the ticket", true, "2026-09-02").should be_nil
      Burl::MarkdownFlush.flush("- [ ] Call Mom +Family", false, "2026-09-02").should be_nil
      Burl::MarkdownFlush.flush("- [ ] x marks the spot", false, "2026-09-02").should be_nil
    end

    it "adopts a line this session wrote by stamping the creation date" do
      Burl::MarkdownFlush.flush("- [ ] Call Mom +family", false, "2026-09-02", adopt: true)
        .should eq("- [ ] 2026-09-02 Call Mom +family")
    end

    it "writes the x into a legacy ticked box on first contact, and only then" do
      # The one write that runs checkbox to text (ADR-0031's markdown
      # section). Without it the flush below would derive `[ ]` from a
      # line that says nothing about being done, and a finished list
      # would come back unfinished.
      #
      # Both dates are the caller's `on`, because there is nowhere else
      # to get either: for a task ticked and left alone, the block's
      # uuid timestamp is when it was ticked.
      Burl::MarkdownFlush.flush("- [x] read the ticket", true, "2026-08-15", adopt: true)
        .should eq("- [x] 2026-08-15 2026-08-15 read the ticket")
    end

    it "reconciles an adopted line's two marks, without being asked to adopt" do
      # `adopt` gates the *first* write only. A line burl has already
      # written is flushed on every pass. Since #584 (Paul, 2026-09-26)
      # the checked box IS the done mark, so a typed `x` moves into the
      # box, and a box ticked by hand in the editor completes the task --
      # it used to be un-ticked back to the text.
      Burl::MarkdownFlush.flush("- [ ] x 2026-09-03 2026-09-02 Call Mom", false, "2026-09-09")
        .should eq("- [x] 2026-09-03 2026-09-02 Call Mom")
      Burl::MarkdownFlush.flush("- [x] 2026-09-02 Call Mom", true, "2026-09-09")
        .should eq("- [x] 2026-09-09 2026-09-02 Call Mom")
    end

    it "is nil when the box already says what the text says" do
      # So a caller can use the return value as "is there anything to
      # write here", and a note nobody has touched comes out of the
      # editor byte for byte as it went in.
      Burl::MarkdownFlush.flush("- [ ] 2026-09-02 Call Mom", false, "2026-09-09").should be_nil
      Burl::MarkdownFlush.flush("- [x] x 2026-09-03 2026-09-02 Call Mom", true, "2026-09-09")
        .should be_nil
    end

    it "asks the parser before the write, so a prose `x` stays a word" do
      # **This example replaced #284/#292's rule rather than deleting
      # it**, because a retired rule with no successor reads to the next
      # person as an oversight.
      #
      # It used to be called *"never touches the text, whatever the
      # parser makes of it"* and asserted
      # `- [ ] x marks the spot` -> `- [x] x marks the spot`: the parser
      # is the only opinion, `x marks the spot` parses done, the box
      # follows, and the sentence is left alone. Every word of that was
      # true and it produced a **ticked box on a line carrying no
      # dates**, which is the shape Paul's ruling of 2026-09-12 forbids:
      #
      # > *"an x should be smart enough to insert the timestamps
      # > required for the parser ... an x in the note should before
      # > save insert the right date and the same when its clicked be
      # > x <date> <date>"*
      #
      # The parser is **still the only opinion**. It is asked before the
      # write now rather than left to misread what the write produced:
      # the date goes in front first, which moves the `x` out of the
      # marker slot, and the line reads back as an open task whose text
      # begins with the word.
      Burl::MarkdownFlush.flush("- [ ] x marks the spot", false, "2026-09-02", adopt: true)
        .should eq("- [ ] 2026-09-02 x marks the spot")

      # ...and with the box ticked, the completed form the ruling names,
      # with every character of the sentence still in it. Under the
      # retired rule this line was unreachable: `TaskDates.stamp`
      # refuses to date a task the parser already calls done, so it
      # adopted to nothing and the box was all it had.
      Burl::MarkdownFlush.flush("- [x] x marks the spot", true, "2026-09-02", adopt: true)
        .should eq("- [x] 2026-09-02 2026-09-02 x marks the spot")
    end

    it "refuses to date a task after its own completion, and still flushes the box" do
      # ADR-0031's third refusal, met here rather than restated: a line
      # already carrying a completion date earlier than `on` gets no
      # creation date at all, because burl does not know when that task
      # was made and today is provably not the answer. It stays
      # unadopted; the box still catches up with the text, because the
      # person edited the line and the text is what it says.
      Burl::MarkdownFlush.flush("- [ ] x 2026-08-01 Buy milk", false, "2026-09-02", adopt: true)
        .should eq("- [x] x 2026-08-01 Buy milk")
      Burl::MarkdownFlush.adopted?("- [x] x 2026-08-01 Buy milk").should be_false
    end

    it "carries the sentinel through byte for byte" do
      # The cut is not a parse: indent, list marker and the whitespace
      # after the cell come back exactly as they went in, so a nested
      # ordered item keeps its shape and cmark reads the same document
      # afterwards.
      Burl::MarkdownFlush.flush("   10.  [ ] deep +work", false, "2026-09-02", adopt: true)
        .should eq("   10.  [ ] 2026-09-02 deep +work")
    end

    it "is nil for a line that carries no sentinel" do
      Burl::MarkdownFlush.flush("just prose", false, "2026-09-02", adopt: true).should be_nil
    end
  end

  describe ".set_done" do
    it "writes the marker, the date and the box together" do
      Burl::MarkdownFlush.set_done("- [ ] 2026-09-02 Call Mom", true, "2026-09-03")
        .should eq("- [x] 2026-09-03 2026-09-02 Call Mom")
    end

    it "reopening clears the completion date with the marker and keeps the creation date" do
      # ADR-0031's identity: the line that comes back is byte for byte
      # the line that was there before it was completed.
      Burl::MarkdownFlush.set_done("- [x] x 2026-09-03 2026-09-02 Call Mom", false, "2026-09-09")
        .should eq("- [ ] 2026-09-02 Call Mom")
    end

    it "is nil for a task already in the state asked for" do
      # Completing twice must not restamp the date: the date says when
      # the task was completed, and a retry is not a second completion.
      Burl::MarkdownFlush.set_done("- [x] x 2026-09-03 2026-09-02 Call Mom", true, "2026-09-09")
        .should be_nil
      Burl::MarkdownFlush.set_done("- [ ] 2026-09-02 Call Mom", false, "2026-09-09").should be_nil
    end
  end

  # #522, and the half of it that is a pure function. The gesture is the
  # render corpus's to assert (`markdown-task-*`); this is what the
  # gesture writes.
  describe ".toggle" do
    it "adopts an unadopted line and completes it, in one write" do
      # Paul's decision, 2026-09-12: "adopt on click is fine, ship it
      # that way". The cost is visible right here -- three things the
      # person never typed appear in their own sentence from one click
      # on a box: the `x`, today's date, and the creation date.
      #
      # The two dates are different dates and that is the whole of why
      # `.toggle` takes both. `2026-09-02` is the creation date
      # ADR-0031 rule 3 derives from the row's block id; `2026-09-12` is
      # when the click happened.
      Burl::MarkdownFlush.toggle("- [ ] Call Mom +family", false, "2026-09-12", "2026-09-02")
        .should eq("- [x] 2026-09-12 2026-09-02 Call Mom +family")
    end

    it "un-ticks a legacy ticked box, which is what was clicked" do
      # **The control that separates adopt-then-flip from
      # flip-then-adopt**, and nothing else here can. The box says
      # ticked and the text says nothing about being done, so adoption
      # runs `#completed` to bring the text up to the box *first*; only
      # then does `!checked` mean "un-tick this".
      #
      # Flip first and this line comes back `- [x] x 2026-09-12
      # 2026-09-02 read the ticket` -- ticked, when a ticked box was
      # what was pressed. A spec asserting only that the line changed
      # passes on both.
      Burl::MarkdownFlush.toggle("- [x] read the ticket", true, "2026-09-12", "2026-09-02")
        .should eq("- [ ] 2026-09-02 read the ticket")
    end

    it "ticks an adopted line, and its creation date is not the click's to move" do
      # `created` is deliberately a date that appears nowhere in the
      # answer: an adopted line already has one, so the argument is
      # unused and `2026-09-02` has to survive the write.
      #
      # **This is not the control the ticket asked for, and saying so is
      # the point of the sentence.** It reads like one -- "a fix that
      # adopts on every click moves this date" -- and it is not, because
      # `TaskDates.stamp` opens with `return todo if todo.creation_date`
      # and cannot restamp. Measured: deleting `.toggle`'s
      # `if todo.creation_date.nil?` guard leaves every example in this
      # file green. So what this pins is the *outcome*, and the guard it
      # looks like it defends is defended one layer down.
      Burl::MarkdownFlush.toggle("- [ ] 2026-09-02 Call Mom", false, "2026-09-12", "2026-08-01")
        .should eq("- [x] 2026-09-12 2026-09-02 Call Mom")
    end

    it "gives back the line it was, byte for byte, on the click that un-ticks it" do
      # ADR-0031's identity, which is `.set_done`'s and is asserted
      # again here because `.toggle` reaches `#reopened` down a
      # different path.
      line = "- [ ] 2026-09-02 Call Mom"
      ticked = Burl::MarkdownFlush.toggle(line, false, "2026-09-12", "2026-09-12")
      ticked.should eq("- [x] 2026-09-12 2026-09-02 Call Mom")
      Burl::MarkdownFlush.toggle(ticked.not_nil!, true, "2026-09-19", "2026-09-19")
        .should eq(line)
    end

    it "catches the box up to the text when the two disagree, and restamps nothing" do
      # An adopted line written out of process -- `burl-mcp`'s
      # `burl_task_complete` on a note somebody has open -- whose box
      # has not been flushed yet. The box is what is drawn and the box
      # is what was clicked, so the wanted state is `!checked`; the text
      # is already in it, so neither date moves.
      #
      # This is why the state that flips is read off *checked* and not
      # off `todo.done`. Read it off the text and this click leaves the
      # pressed pixel looking exactly as it did.
      Burl::MarkdownFlush.toggle("- [ ] x 2026-09-03 2026-09-02 Call Mom", false,
        "2026-09-12", "2026-09-12")
        .should eq("- [x] 2026-09-03 2026-09-02 Call Mom")
      Burl::MarkdownFlush.toggle("- [x] 2026-09-02 Call Mom", true, "2026-09-12", "2026-09-12")
        .should eq("- [ ] 2026-09-02 Call Mom")
    end

    it "ticks a prose `x` line in both directions, keeping the word" do
      # **The case option A could not serve, and Paul's format ruling is
      # what made it serveable.** This example used to assert `be_nil`
      # under the name *"never writes the text of a line adoption
      # refused, and loses no word"*, and that was the right answer at
      # the time: `TaskDates.stamp` refuses to date a task the parser
      # already calls done, adoption could not happen, and falling
      # through reached `#reopened`, which strips a done marker --
      # measured on the branch as `- [ ] marks the spot`, one word of
      # somebody's sentence gone from one press on a box. The guard that
      # stopped it stands and is now reached by a narrower case.
      #
      # Adoption puts the date in front of the raw text now, so the `x`
      # is no longer in the marker slot and the line has somewhere to be
      # both **done** and **a sentence beginning with "x"**. The box
      # answers the click in both directions and the word is in every
      # answer.
      Burl::MarkdownFlush.toggle("- [x] x marks the spot", true, "2026-09-12", "2026-09-02")
        .should eq("- [ ] 2026-09-02 x marks the spot")
      Burl::MarkdownFlush.toggle("- [ ] x marks the spot", false, "2026-09-12", "2026-09-02")
        .should eq("- [x] 2026-09-12 2026-09-02 x marks the spot")
    end

    it "writes not one character of a line already past the repair's reach" do
      # **`.toggle` on its own never repairs, and that separation is
      # deliberate.** `- [ ] x 2026-08-22 Call Mom` parses done with
      # `2026-08-22` in the *completion* slot and no creation date, so
      # adoption's reparse arm does not apply and `TaskDates.stamp`
      # refuses -- correctly, since it would be dating a task after its
      # own completion. What is left is the box following the text,
      # which is `#flush`'s write and cannot lose a character.
      #
      # `.restamp` is the method that repairs this shape and both app
      # callers run it **first**, so a click in the app fixes the line
      # rather than reaching here. The second assertion is the one that
      # says where the repair stops: with the box already ticked the
      # contradiction is gone, the corruption has been through a leave
      # pass and is in the file, and neither method touches it.
      #
      # Asserted rather than left implicit, because "the repair did not
      # fire" and "the repair is broken" produce the same silence.
      Burl::MarkdownFlush.toggle("- [ ] x 2026-08-22 Call Mom", false, "2026-09-12", "2026-09-12")
        .should eq("- [x] x 2026-08-22 Call Mom")
      Burl::MarkdownFlush.toggle("- [x] x 2026-08-22 Call Mom", true, "2026-09-12", "2026-09-12")
        .should be_nil
      Burl::MarkdownFlush.restamp("- [x] x 2026-08-22 Call Mom", true, "2026-09-12").should be_nil
    end

    it "repairs a marker a person typed onto a line burl had dated" do
      # #522's second defect, and the one Paul's sentence is about. The
      # rule and its costs are `TaskDates.restamp_marker`'s; what this
      # pins is that the markdown side finds it, puts the sentinel back
      # and ticks the box in one write.
      #
      #     - [ ] 2026-08-22 Call Mom      adopted, open, created 2026-08-22
      #       type "x "
      #     - [ ] x 2026-08-22 Call Mom    creation date now reads as a completion date
      #
      Burl::MarkdownFlush.restamp("- [ ] x 2026-08-22 Call Mom", false, "2026-09-12")
        .should eq("- [x] 2026-09-12 2026-08-22 Call Mom")
    end

    it "takes the open box as its whole evidence, and refuses without it" do
      # **The one line this method adds over the rule it delegates to.**
      # A ticked box on a done line is burl's own writing -- `#flush`
      # leaves every line that way -- so there is no contradiction to
      # read and nothing to repair. The identical text with the box
      # ticked is left alone.
      Burl::MarkdownFlush.restamp("- [x] x 2026-08-22 Call Mom", true, "2026-09-12").should be_nil
      # And a line that is not a checkbox line at all has no sentinel to
      # put back.
      Burl::MarkdownFlush.restamp("just prose", false, "2026-09-12").should be_nil
    end

    it "leaves every line with its box agreeing with its text, which is what the repair reads" do
      # **A positive control for `.restamp`'s premise rather than for
      # `.restamp`.** Its evidence is that burl never writes a line
      # whose box disagrees with its own text -- a property of `#flush`,
      # asserted here so that the day `#flush` stops holding it is the
      # day this goes red, rather than the day `.restamp` quietly starts
      # repairing lines burl did write.
      #
      # Every shape in this file that `#flush` can be handed, run
      # through it and read back with cmark: the box the line ends up
      # with and the done-ness the line reads as must be the same answer,
      # always -- and an OPEN box never sits over a text that parses done,
      # which is exactly the shape `.restamp` takes for a typed marker.
      # Since #584 a ticked box needs no `x` behind it (the box is the
      # mark), so the reading is `MarkdownTasks.meaning`, not the bare
      # todo.txt parse #292 compared.
      [
        {"- [ ] 2026-09-02 Call Mom", false},
        {"- [x] 2026-09-02 Call Mom", true},
        {"- [ ] x 2026-09-03 2026-09-02 Call Mom", false},
        {"- [x] x 2026-09-03 2026-09-02 Call Mom", true},
        {"- [ ] Call Mom +family", false},
        {"- [x] read the ticket", true},
        {"- [ ] x marks the spot", false},
        {"- [x] x marks the spot", true},
      ].each do |(raw, checked)|
        written = Burl::MarkdownFlush.flush(raw, checked, "2026-09-09", adopt: true) || raw
        item = Burl::MarkdownTasks.scan(written).first
        item.raw.should eq(written)
        Burl::MarkdownTasks.meaning(item.checked, item.after_sentinel).done.should eq(item.checked)
        Todotxt.parse_line(item.after_sentinel).done.should be_false unless item.checked
      end
    end

    it "comes back a tasklist item whose second half is a todo.txt line" do
      # The shape rather than the string, because every example above
      # asserts one spelling and none of them asserts that the spelling
      # is still *a markdown checkbox carrying a todo.txt task*. A
      # rewrite that dropped the sentinel, or one that wrote a todo.txt
      # line where the markdown goes, satisfies every `eq` above that it
      # happened to match and fails here.
      [
        {"- [ ] Call Mom +family", false},
        {"- [x] read the ticket", true},
        {"- [ ] 2026-09-02 Call Mom", false},
        {"   10.  [ ] deep +work", false},
      ].each do |(raw, checked)|
        out = Burl::MarkdownFlush.toggle(raw, checked, "2026-09-12", "2026-09-02")
        line = out.should_not be_nil
        items = Burl::MarkdownTasks.scan(line)
        items.size.should eq(1)
        items[0].raw.should eq(line)
        # The box and the task agree, which is the invariant `#flush`
        # spends every leave restoring and which a toggle must not be
        # able to break in the first place -- read with the box as the
        # done mark (#584).
        items[0].checked.should eq(!checked)
        Burl::MarkdownTasks.meaning(items[0].checked, items[0].after_sentinel).done.should eq(!checked)
      end
    end

    it "is nil for a line that carries no sentinel" do
      Burl::MarkdownFlush.toggle("just prose", false, "2026-09-12", "2026-09-02").should be_nil
    end
  end

  # #584 (Paul, 2026-09-26): a ticked markdown line holds
  # `- [x] <completed> <created> text` -- the todo.txt date order, WITHOUT
  # the todo.txt `x`, because the checked box is the done mark. Lines stored
  # in the old `- [x] x <completed> <created> text` form read the same and
  # are not rewritten until something writes that line.
  describe "the ticked form (#584)" do
    it "writes no todo.txt `x` behind a ticked box, and no date twice from one tick" do
      Burl::MarkdownFlush.toggle("- [ ] 2026-08-23 write the ADR", false, "2026-08-23", "2026-08-23")
        .should eq("- [x] 2026-08-23 2026-08-23 write the ADR")
      Burl::MarkdownFlush.toggle("- [ ] write the ADR", false, "2026-08-23", "2026-08-23")
        .should eq("- [x] 2026-08-23 2026-08-23 write the ADR")
    end

    it "unticks the ruled form back to the open form, keeping the creation date" do
      Burl::MarkdownFlush.toggle("- [x] 2026-09-12 2026-09-02 Call Mom", true, "2026-09-19", "2026-09-19")
        .should eq("- [ ] 2026-09-02 Call Mom")
      Burl::MarkdownFlush.set_done("- [x] 2026-09-12 2026-09-02 Call Mom", false, "2026-09-19")
        .should eq("- [ ] 2026-09-02 Call Mom")
    end

    it "leaves a line stored in the old form alone on a flush, and reads it the same" do
      # Read either way, rewritten only when something writes that line:
      # a flush runs over every line of a note on every save, and turning
      # it into a migration would rewrite stored notes wholesale.
      Burl::MarkdownFlush.flush("- [x] x 2026-09-03 2026-09-02 Call Mom", true, "2026-09-09").should be_nil
      Burl::MarkdownFlush.flush("- [x] 2026-09-03 2026-09-02 Call Mom", true, "2026-09-09").should be_nil
      Burl::MarkdownFlush.adopted?("- [x] 2026-09-03 2026-09-02 Call Mom").should be_true
    end

    it "writes the old form over to the new one when that line is ticked or unticked" do
      Burl::MarkdownFlush.set_done("- [x] x 2026-09-03 2026-09-02 Call Mom", true, "2026-09-09").should be_nil
      Burl::MarkdownFlush.toggle("- [x] x 2026-09-03 2026-09-02 Call Mom", true, "2026-09-09", "2026-09-09")
        .should eq("- [ ] 2026-09-02 Call Mom")
    end

    it "keeps a prose line's `x` as a word: only an adopted line's marker moves into the box" do
      Burl::MarkdownFlush.flush("- [ ] x 2026-08-01 Buy milk", false, "2026-09-02", adopt: true)
        .should eq("- [x] x 2026-08-01 Buy milk")
    end
  end
end
