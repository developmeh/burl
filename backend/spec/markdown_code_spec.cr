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

  # Plan 1509: positions come from a byte-to-character table made once now,
  # not from `byte_index_to_char_index` per node (a 101 KB note spent 54 ms
  # of every save here). These pin the cases where a table could drift
  # from the per-call answer: later lines, fences, indented blocks, 4-byte
  # characters and an invalid byte.
  it "counts characters on a later line after non-ASCII lines above it" do
    covered("é ツ\nñ 🙂 `one`\nü\n`two` and `three` ツ").should eq(["one", "two", "three"])
  end

  it "finds a fence after multi-byte lines, fences included" do
    covered("ツツ\n🙂\n\n```\nñ é\n```\nafter").should eq(["```\nñ é\n```"])
  end

  it "ends an indented block after non-ASCII text at the newline above" do
    covered("ü\n\n    é code ツ\n\nafter").first.should contain("é code ツ")
  end

  it "counts an invalid byte as one character, as String#[] does" do
    source = String.new(Bytes[0xFF, 0x20, 0x60, 0x78, 0x60, 0x20, 0xC3, 0xA9, 0x20, 0x60, 0x79, 0x60])
    covered(source).should eq(["x", "y"])
  end

  it "finds every span in a long non-ASCII body" do
    body = (1..300).map { |i| "línea #{i} ツ `c#{i}` 🙂 [[Note #{i}]]" }.join("\n")
    covered(body).should eq((1..300).map { |i| "c#{i}" })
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
