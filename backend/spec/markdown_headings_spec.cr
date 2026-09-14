require "./spec_helper"

# `#` INSIDE A FENCE is the example this module exists for, and it is
# the first one here rather than an edge case at the bottom: the #96
# lane met it as *"a `#` inside a crystal fence, a comment and not a
# heading, and only the parser knows which"*, and a regex index over
# this body would label every hit in the code block "Not a heading".
private FENCED = <<-MD
  # Real heading

  Some prose.

  ```crystal
  # not a heading, a comment
  def thing
  end
  ```

  ## Second heading

  More prose.
  MD

describe Burl::MarkdownHeadings do
  describe ".scan" do
    it "finds ATX headings with their level and 0-based line" do
      found = Burl::MarkdownHeadings.scan("# One\n\ntext\n\n### Three\n")
      found.map(&.line).should eq([0, 4])
      found.map(&.level).should eq([1, 3])
      found.map(&.text).should eq(["One", "Three"])
    end

    it "does not read a # inside a fenced code block as a heading" do
      found = Burl::MarkdownHeadings.scan(FENCED)
      found.map(&.text).should eq(["Real heading", "Second heading"])
      # The negative half stated as its own assertion rather than left
      # to the list above: the comment line is in the body and is not
      # in the answer.
      Burl::Blocks.split(FENCED)[5].should eq("# not a heading, a comment")
      found.map(&.line).should_not contain(5)
    end

    it "finds a setext heading, which carries no # at all" do
      found = Burl::MarkdownHeadings.scan("Title\n=====\n\ntext\n\nSub\n---\n")
      found.map(&.text).should eq(["Title", "Sub"])
      found.map(&.level).should eq([1, 2])
      found.map(&.line).should eq([0, 5])
    end

    it "strips the ATX closing sequence as well as the opening one" do
      Burl::MarkdownHeadings.scan("## Middle ##\n").first.text.should eq("Middle")
    end

    it "finds a heading nested inside a block quote" do
      # The recursion is unconditional for this reason: stopping at the
      # top level would miss it silently, and a quoted heading is still
      # the section a line under it belongs to.
      found = Burl::MarkdownHeadings.scan("> ## Quoted\n>\n> text\n")
      found.map(&.text).should eq(["Quoted"])
    end

    it "answers with nothing for a body that has none, and for one that is not markdown" do
      Burl::MarkdownHeadings.scan("just prose\nand more\n").should be_empty
      Burl::MarkdownHeadings.scan("(A) buy milk +home\nx 2026-01-01 done\n").should be_empty
    end
  end

  describe ".enclosing" do
    it "answers the last heading at or above the line" do
      body = "# One\n\nalpha\n\n## Two\n\nbeta\n"
      found = Burl::MarkdownHeadings.scan(body)

      Burl::MarkdownHeadings.enclosing(found, 2).try(&.text).should eq("One")
      Burl::MarkdownHeadings.enclosing(found, 6).try(&.text).should eq("Two")
    end

    it "puts a heading line under itself, which is what a reader means" do
      found = Burl::MarkdownHeadings.scan("# One\n\nalpha\n\n## Two\n")
      # A hit on `## Two` is in the Two section, not in One.
      Burl::MarkdownHeadings.enclosing(found, 4).try(&.text).should eq("Two")
    end

    it "answers nil for a line before the first heading" do
      found = Burl::MarkdownHeadings.scan("preamble\n\n# One\n")
      Burl::MarkdownHeadings.enclosing(found, 0).should be_nil
      # And nil for a note with no headings at all, which is the
      # todotxt case reaching this by the same path.
      Burl::MarkdownHeadings.enclosing([] of Burl::MarkdownHeadings::Heading, 3).should be_nil
    end
  end
end
