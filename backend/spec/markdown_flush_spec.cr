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
        .should eq("- [x] x 2026-08-15 2026-08-15 read the ticket")
    end

    it "sets the box from the text on an adopted line, without being asked to adopt" do
      # `adopt` gates the *first* write only. A line burl has already
      # written is flushed on every pass, which is what corrects a box
      # ticked by hand in the editor -- known, accepted, and the reason
      # the reading view is the place to tick.
      Burl::MarkdownFlush.flush("- [ ] x 2026-09-03 2026-09-02 Call Mom", false, "2026-09-09")
        .should eq("- [x] x 2026-09-03 2026-09-02 Call Mom")
      Burl::MarkdownFlush.flush("- [x] 2026-09-02 Call Mom", true, "2026-09-09")
        .should eq("- [ ] 2026-09-02 Call Mom")
    end

    it "is nil when the box already says what the text says" do
      # So a caller can use the return value as "is there anything to
      # write here", and a note nobody has touched comes out of the
      # editor byte for byte as it went in.
      Burl::MarkdownFlush.flush("- [ ] 2026-09-02 Call Mom", false, "2026-09-09").should be_nil
      Burl::MarkdownFlush.flush("- [x] x 2026-09-03 2026-09-02 Call Mom", true, "2026-09-09")
        .should be_nil
    end

    it "never touches the text, whatever the parser makes of it" do
      # #284's rule and #292's restatement: the parser is the only
      # opinion, and there is no guard on the `x`. `x marks the spot`
      # parses done, so an edited line flushes to a ticked box -- and
      # the sentence is left exactly as it was written, so nothing is
      # lost and the odd reading is on screen to be fixed.
      Burl::MarkdownFlush.flush("- [ ] x marks the spot", false, "2026-09-02", adopt: true)
        .should eq("- [x] x marks the spot")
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
        .should eq("- [x] x 2026-09-03 2026-09-02 Call Mom")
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
end
