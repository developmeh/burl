require "./spec_helper"

describe Burl::WikiLinks do
  describe ".extract" do
    it "finds a plain link and reports where it is" do
      refs = Burl::WikiLinks.extract("see [[Storage engine]] for why")
      refs.size.should eq(1)
      refs[0].target.should eq("Storage engine")
      refs[0].label.should be_nil
      refs[0].display.should eq("Storage engine")
      # start is the first `[`, size covers both bracket pairs.
      refs[0].start.should eq(4)
      refs[0].size.should eq("[[Storage engine]]".size)
      refs[0].end_index.should eq(22)
    end

    it "splits a labelled link on the first pipe" do
      ref = Burl::WikiLinks.extract("[[Storage engine|the notes on it]]")[0]
      ref.target.should eq("Storage engine")
      ref.label.should eq("the notes on it")
      ref.display.should eq("the notes on it")
    end

    it "trims whitespace around both halves" do
      ref = Burl::WikiLinks.extract("[[  Storage engine  |  label  ]]")[0]
      ref.target.should eq("Storage engine")
      ref.label.should eq("label")
    end

    it "keeps every occurrence, including repeats" do
      refs = Burl::WikiLinks.extract("[[A]] then [[B]] then [[A]] again")
      refs.map(&.target).should eq(["A", "B", "A"])
      refs.map(&.start).should eq([0, 11, 22])
    end

    it "ignores a link with nothing to point at" do
      Burl::WikiLinks.extract("[[]] [[   ]] [[|just a label]]").should be_empty
    end

    it "never lets an unclosed link run past the end of its line" do
      # The case this rule exists for: someone has typed the opening
      # brackets and is still going. Without the newline stop, the
      # "target" would be three paragraphs long and the UI would light
      # all of it up as a link.
      body = "a [[unfinished\nsecond line\nthird [[Real]] line"
      refs = Burl::WikiLinks.extract(body)
      refs.map(&.target).should eq(["Real"])
    end

    it "does not re-enter a link it has already consumed" do
      # `[[a]]]]` -- the trailing `]]` must not be read as the start of
      # anything, and the inner text is taken exactly once.
      Burl::WikiLinks.extract("[[a]]]]").map(&.target).should eq(["a"])
    end

    it "counts characters, not bytes" do
      # `é` is two bytes and one character; a byte-based offset here
      # would put every following link one column to the right of where
      # it is drawn.
      ref = Burl::WikiLinks.extract("café [[Target]]")[0]
      ref.start.should eq(5)
    end

    it "finds nothing in text that has none" do
      Burl::WikiLinks.extract("no links here [ or [x] or ]] alone").should be_empty
      Burl::WikiLinks.extract("").should be_empty
    end
  end

  describe ".targets" do
    it "is the distinct targets in first-appearance order" do
      Burl::WikiLinks.targets("[[B]] [[A]] [[B]] [[C]]").should eq(["B", "A", "C"])
    end
  end

  describe ".at" do
    it "answers which link a caret is inside" do
      body = "see [[Storage engine]] here"
      Burl::WikiLinks.at(body, 0).should be_nil
      Burl::WikiLinks.at(body, 4).not_nil!.target.should eq("Storage engine")
      Burl::WikiLinks.at(body, 10).not_nil!.target.should eq("Storage engine")
      # Immediately after the closing bracket still counts -- the same
      # latitude a caret at the end of a word gets.
      Burl::WikiLinks.at(body, 22).not_nil!.target.should eq("Storage engine")
      Burl::WikiLinks.at(body, 23).should be_nil
    end
  end

  describe ".on" do
    it "answers which link a click landed on, excluding the offset past its end" do
      body = "see [[Storage engine]] here"
      Burl::WikiLinks.on(body, 3).should be_nil
      Burl::WikiLinks.on(body, 4).not_nil!.target.should eq("Storage engine")
      Burl::WikiLinks.on(body, 21).not_nil!.target.should eq("Storage engine")
      # The one offset the two methods disagree about, and the whole
      # reason both exist: a caret there is still on the link
      # (`.at` says so), a click there landed on the space after it.
      Burl::WikiLinks.at(body, 22).should_not be_nil
      Burl::WikiLinks.on(body, 22).should be_nil
    end
  end
end
