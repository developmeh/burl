require "./spec_helper"

describe "BurlMd.answer" do
  describe "under {single}" do
    it "ticks the choice" do
      b = body("## Q {single}", "", "- [ ] A", "- [ ] B")
      q = only_question(b)
      BurlMd.answer(b, q, 1).should eq [BurlMd::Edit.new(3, "- [ ] B", "- [x] B")]
    end

    it "unticks the other choice in the same edits" do
      b = body("## Q {single}", "", "- [x] A", "- [ ] B")
      edits = BurlMd.answer(b, only_question(b), 1)
      edits.should eq [BurlMd::Edit.new(2, "- [x] A", "- [ ] A"), BurlMd::Edit.new(3, "- [ ] B", "- [x] B")]
      only_question(BurlMd.apply(b, edits)).answers.should eq ["B"]
    end

    it "leaves an invalid question with only the chosen tick" do
      b = body("## Q {single}", "", "- [x] A", "- [X] B", "- [ ] C")
      after = BurlMd.apply(b, BurlMd.answer(b, only_question(b), 1))
      after.should eq body("## Q {single}", "", "- [ ] A", "- [X] B", "- [ ] C")
      only_question(after).state.should eq BurlMd::State::Answered
    end

    it "makes no edit choosing what is already chosen alone" do
      b = body("## Q {single}", "", "- [x] A", "- [ ] B")
      BurlMd.answer(b, only_question(b), 0).should be_empty
    end
  end

  describe "under {multi}" do
    it "toggles the choice and touches no other" do
      b = body("## Q {multi}", "", "- [x] A", "- [ ] B")
      q = only_question(b)
      BurlMd.answer(b, q, 1).should eq [BurlMd::Edit.new(3, "- [ ] B", "- [x] B")]
      BurlMd.answer(b, q, 0).should eq [BurlMd::Edit.new(2, "- [x] A", "- [ ] A")]
    end
  end

  # Plan 308, slice 1, spec 3.
  describe "Other: ___" do
    it "round-trips: filled, read back as the answer, every other byte kept" do
      b = body("## Ship it? {single}", "", "- [x] Yes", "- [ ] Other: ___", "", "after")
      q = only_question(b)
      edits = BurlMd.answer(b, q, 1, "  Juniper ")
      after = BurlMd.apply(b, edits)
      after.should eq body("## Ship it? {single}", "", "- [ ] Yes", "- [x] Other: Juniper", "", "after")
      back = only_question(after)
      back.state.should eq BurlMd::State::Answered
      back.answers.should eq ["Other: Juniper"]
      back.items[1].field?.should be_false
    end

    it "fills a bare ___ with the answer alone" do
      b = body("## Name? {single}", "", "- [ ] ___")
      after = BurlMd.apply(b, BurlMd.answer(b, only_question(b), 0, "Paul"))
      after.should eq body("## Name? {single}", "", "- [x] Paul")
    end

    it "fills under {multi} without unticking anything" do
      b = body("## Q {multi}", "", "- [x] A", "- [ ]\tOther: ____")
      BurlMd.answer(b, only_question(b), 1, "B").should eq [BurlMd::Edit.new(3, "- [ ]\tOther: ____", "- [x]\tOther: B")]
    end

    it "keeps a CRLF line ending" do
      b = "## Q {single}\r\n\r\n- [ ] Other: ___\r\n"
      after = BurlMd.apply(b, BurlMd.answer(b, only_question(b), 0, "x"))
      after.should eq "## Q {single}\r\n\r\n- [x] Other: x\r\n"
    end
  end

  describe "refusals" do
    b = body("## Q {single}", "", "- [ ] A", "- [ ] Other: ___")

    it "refuses to choose a field without text" do
      expect_raises(BurlMd::Error, "item 1 is a short-answer field: answer it with text") do
        BurlMd.answer(b, only_question(b), 1)
      end
    end

    it "refuses text for a choice" do
      expect_raises(BurlMd::Error, "item 0 is not an open short-answer field") do
        BurlMd.answer(b, only_question(b), 0, "x")
      end
    end

    it "refuses an empty or multi-line answer" do
      q = only_question(b)
      expect_raises(BurlMd::Error, "an answer cannot be empty") { BurlMd.answer(b, q, 1, "  ") }
      expect_raises(BurlMd::Error, "an answer is one line") { BurlMd.answer(b, q, 1, "a\nb") }
    end

    it "refuses an item the question does not have" do
      expect_raises(BurlMd::Error, "no item 2: the question has 2") { BurlMd.answer(b, only_question(b), 2) }
    end

    it "refuses a body that changed since the question was read" do
      q = only_question(b)
      changed = b.sub("- [ ] A", "- [ ] A, edited")
      expect_raises(BurlMd::Stale, "line 2 has changed since the question was read") { BurlMd.answer(changed, q, 1, "x") }
    end

    it "refuses to apply an edit over a changed line" do
      edits = BurlMd.answer(b, only_question(b), 0)
      expect_raises(BurlMd::Stale, "line 2 has changed since the edit was computed") do
        BurlMd.apply(b.sub("- [ ] A", "- [ ] Z"), edits)
      end
    end
  end
end
