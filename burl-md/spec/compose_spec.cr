require "./spec_helper"

describe "BurlMd.compose" do
  it "writes an ## heading with the marker, a blank line, then one box per option" do
    BurlMd.compose("Ship it?", BurlMd::Kind::Single, ["Yes", "No"], other: false)
      .should eq body("## Ship it? {single}", "", "- [ ] Yes", "- [ ] No")
  end

  it "adds Other: ___ when other is asked for" do
    BurlMd.compose("Which?", BurlMd::Kind::Multi, ["Linux"], other: true)
      .should eq body("## Which? {multi}", "", "- [ ] Linux", "- [ ] Other: ___")
  end

  it "writes a bare ___ for a short-answer-only question" do
    block = BurlMd.compose("Name?", BurlMd::Kind::Single, [] of String, other: true)
    block.should eq body("## Name? {single}", "", "- [ ] ___")
    only_question(block).items.first.label.should eq ""
  end

  it "reads back as what was asked, and answers like any question" do
    block = BurlMd.compose("Ship it?", BurlMd::Kind::Single, ["Yes", "No"], other: true)
    q = only_question(block)
    q.title.should eq "Ship it?"
    q.items.map(&.text).should eq ["Yes", "No", "Other: ___"]
    BurlMd.apply(block, BurlMd.answer(block, q, 2, "Later")).should end_with "- [x] Other: Later"
  end

  it "strips the title and options" do
    BurlMd.compose("  Ship it?  ", BurlMd::Kind::Single, [" Yes "], other: false)
      .should eq body("## Ship it? {single}", "", "- [ ] Yes")
  end

  describe "refusals" do
    it "refuses an empty title" do
      expect_raises(BurlMd::Error, "a question needs a title") do
        BurlMd.compose("  ", BurlMd::Kind::Single, ["Yes"], other: false)
      end
    end

    it "refuses a title or an option over more than one line" do
      expect_raises(BurlMd::Error, "the title is more than one line") do
        BurlMd.compose("Ship\nit?", BurlMd::Kind::Single, ["Yes"], other: false)
      end
      expect_raises(BurlMd::Error, "option 1 is more than one line") do
        BurlMd.compose("Ship it?", BurlMd::Kind::Single, ["Yes", "No\r\nreally"], other: false)
      end
    end

    it "refuses an empty option" do
      expect_raises(BurlMd::Error, "option 0 is empty") do
        BurlMd.compose("Ship it?", BurlMd::Kind::Single, [""], other: false)
      end
    end

    it "refuses an option that would be a field" do
      expect_raises(BurlMd::Error, "option 0 ends in ___, which makes it a field: ask for other instead") do
        BurlMd.compose("Ship it?", BurlMd::Kind::Single, ["Name: ___"], other: false)
      end
    end

    it "refuses a question with no options and no other" do
      expect_raises(BurlMd::Error, "a question needs at least one option, or other") do
        BurlMd.compose("Ship it?", BurlMd::Kind::Multi, [] of String, other: false)
      end
    end
  end

  # An option is paragraph text after its `[ ]`, and a title is read as
  # written, so markdown in either reads back unchanged (2026-10-05).
  it "keeps markdown in options and the title as written" do
    options = ["# A heading", "- a nested bullet", "> quoted", "[a]: http://x", "**bold**", "1. ordered"]
    block = BurlMd.compose("Use `burl-md`, **really**?", BurlMd::Kind::Multi, options, other: false)
    q = only_question(block)
    q.title.should eq "Use `burl-md`, **really**?"
    q.items.map(&.text).should eq options
  end
end
