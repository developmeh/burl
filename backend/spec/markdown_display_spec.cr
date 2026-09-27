require "./spec_helper"

# #309's decision, asserted where it is a pure function of one line.
#
# The module's header carries the argument for suppressing rather than
# accepting; this file is the arithmetic -- what comes back, and above
# all the four cases where the answer is "nothing at all". Those are the
# ones that keep a rendering change from becoming a reinterpretation of
# somebody's prose, and every one of them is a line a real markdown note
# can contain.
describe Burl::MarkdownDisplay do
  describe ".hidden" do
    it "hides the marker and both dates of a completed adopted line" do
      hidden = Burl::MarkdownDisplay.hidden(
        "- [x] x 2026-09-03 2026-09-02 Call Mom @phone +family").not_nil!
      hidden.at.should eq 0
      hidden.run.should eq "x 2026-09-03 2026-09-02 "
      hidden.size.should eq 24
    end

    it "hides both dates of a completed line in #584's form, with no marker to hide" do
      # Paul, 2026-09-26: `- [x] <completed> <created> text`, the box being
      # the done mark. Read as the old form reads, both dates are hidden.
      hidden = Burl::MarkdownDisplay.hidden(
        "- [x] 2026-09-03 2026-09-02 Call Mom @phone +family").not_nil!
      hidden.at.should eq 0
      hidden.run.should eq "2026-09-03 2026-09-02 "
    end

    it "hides the creation date of an open adopted line" do
      hidden = Burl::MarkdownDisplay.hidden("- [ ] 2026-09-02 record the goldens").not_nil!
      hidden.at.should eq 0
      hidden.run.should eq "2026-09-02 "
    end

    it "leaves the priority where the person wrote it" do
      # `#todotxt_lines` draws `(A) ` as a span of its own, so the two
      # views agree about the priority being visible; what differs is
      # only that this one leaves it inside the sentence. The run is
      # therefore *not* at column 0, which is the whole reason `Hidden`
      # carries an offset rather than a length.
      hidden = Burl::MarkdownDisplay.hidden("- [ ] (A) 2026-09-02 Call Mom").not_nil!
      hidden.at.should eq 4
      hidden.run.should eq "2026-09-02 "
    end

    it "does not delete a pri: token out of the middle of the sentence" do
      # The reason `.hidden` builds its answer with `#copy_with` rather
      # than `#reopened`: reopening a `pri:A` line is a *write* that
      # moves the priority back to a leading `(A)` and removes the pair
      # from the text. Right for un-ticking a task, wrong for looking at
      # one -- a view must not take away a word somebody typed.
      hidden = Burl::MarkdownDisplay.hidden(
        "- [x] x 2026-08-22 2026-08-21 pri:A Email the list").not_nil!
      hidden.at.should eq 0
      hidden.run.should eq "x 2026-08-22 2026-08-21 "
    end

    it "reads every sentinel cmark accepts" do
      # `MARKER_SOURCE` is one string shared by the locator, the cut and
      # this; a drift between them would show up here first.
      Burl::MarkdownDisplay.hidden("    * [ ] 2026-09-02 nested").not_nil!.run
        .should eq "2026-09-02 "
      Burl::MarkdownDisplay.hidden("10. [X] 2026-09-02 shouted").not_nil!.run
        .should eq "2026-09-02 "
    end

    it "hides nothing on a line burl has never written" do
      # #292's ruling, and the case that makes suppression safe at all.
      # `x marks the spot` is a sentence: no creation date behind the
      # sentinel means burl did not write this line, so every character
      # of it is somebody's own words and the leading `x` is a word.
      Burl::MarkdownDisplay.hidden("- [x] x marks the spot").should be_nil
      Burl::MarkdownDisplay.hidden("- [ ] Call Mom +family").should be_nil
      Burl::MarkdownDisplay.hidden("- [x] read the ticket").should be_nil
    end

    it "hides nothing on a line that is not a checkbox item" do
      Burl::MarkdownDisplay.hidden("2026-09-02 an ordinary paragraph").should be_nil
      Burl::MarkdownDisplay.hidden("- an ordinary bullet").should be_nil
      Burl::MarkdownDisplay.hidden("").should be_nil
    end

    it "hides nothing when a date is not a date to the parser" do
      # There is one opinion in this codebase about what a date token is
      # and it is the shard's. A line the parser does not read as dated
      # is a line this cannot touch, which is what keeps `2026-13-45`
      # and a bolded date out of trouble by construction rather than by
      # a rule somebody has to remember.
      Burl::MarkdownDisplay.hidden("- [ ] **2026-09-02** Call Mom").should be_nil
      Burl::MarkdownDisplay.hidden("- [ ] on 2026-09-02, call Mom").should be_nil
    end

    it "round-trips: the run put back is the line that was there" do
      # The contract the renderer leans on. `Hidden` is a deletion of
      # one contiguous run and nothing else, so a caller can always
      # reconstruct what it hid -- and a caller holding a string that
      # does not carry `run` at `at` knows to draw the line untouched
      # instead of cutting the wrong characters out of it.
      {
        "- [x] x 2026-09-03 2026-09-02 Call Mom @phone +family",
        "- [ ] (A) 2026-09-02 Call Mom",
        "  - [x] x 2026-08-22 2026-08-21 pri:A Email the list",
      }.each do |raw|
        parts = Burl::MarkdownTasks.split_sentinel(raw).not_nil!
        text = parts[1]
        hidden = Burl::MarkdownDisplay.hidden(raw).not_nil!
        text[hidden.at, hidden.size].should eq hidden.run
        shown = text[0, hidden.at] + text[(hidden.at + hidden.size)..]
        # ...and what is left is still exactly the words, in order.
        shown.should_not contain "2026-0"
        (text[0, hidden.at] + hidden.run + shown[hidden.at..]).should eq text
      end
    end

    it "hides the whole todo.txt half of a line that is only dates" do
      # Degenerate but reachable: the checkbox stays, and there is
      # nothing else to draw. Refusing here would leave the odd line in
      # the file drawing its dates while its neighbours do not, which is
      # a worse frame than an item with only a box on it.
      hidden = Burl::MarkdownDisplay.hidden("- [x] x 2026-09-03 2026-09-02").not_nil!
      hidden.at.should eq 0
      hidden.run.should eq "x 2026-09-03 2026-09-02"
    end
  end
end
