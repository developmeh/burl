require "./spec_helper"

# Where the code is in a markdown body, in characters (#583): what the
# HTML export asks before it decides how to write a link.
private def covered(source : String) : Array(String)
  Burl::MarkdownCode.ranges(source).map { |(a, b)| source[a...b] }
end

describe Burl::MarkdownCode do
  it "finds a fenced block, fences included" do
    covered("Above.\n\n```c\nint x;\n```\n\nBelow.").should eq(["```c\nint x;\n```"])
  end

  it "finds an indented block" do
    covered("Above.\n\n    code here\n\nBelow.").first.should contain("code here")
  end

  it "finds a code span without its backticks" do
    covered("a `span` b").should eq(["span"])
  end

  it "finds a fence inside a list item" do
    covered("- item\n\n  ```\n  [[x]]\n  ```\n").first.should contain("[[x]]")
  end

  it "counts characters, not bytes, after non-ASCII text" do
    # `é` and `ツ` are two and three bytes; a byte offset would land the
    # span three characters late.
    covered("é ツ `span` after").should eq(["span"])
  end

  it "finds nothing in prose, including [[links]] and a lone backtick" do
    Burl::MarkdownCode.ranges("See [[Target]] and a ` alone.").should be_empty
  end

  it "answers inside? by half-open range" do
    ranges = [{2, 5}]
    Burl::MarkdownCode.inside?(ranges, 2).should be_true
    Burl::MarkdownCode.inside?(ranges, 4).should be_true
    Burl::MarkdownCode.inside?(ranges, 5).should be_false
  end
end
