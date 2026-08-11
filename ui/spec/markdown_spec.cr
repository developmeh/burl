require "./spec_helper"
require "../src/burl_ui/markdown"

# One fixture exercised from several angles, rather than a fresh string per
# example: what a real note body looks like -- a heading, a paragraph with
# both kinds of emphasis, a bulleted list, and a fenced code block -- is
# exactly the mix a renderer has to get right in one pass.
private FIXTURE = <<-MD
  # Shopping

  A **bold** claim and an *italic* one.

  - milk
  - eggs

  ```crystal
  puts "hello"
  ```
  MD

# Yields the fixture's top-level blocks *while the document node is still
# on this method's stack*. Not a bare `blocks` getter returning the array:
# `Cmark::Node`s are thin wrappers over pointers the document owns and
# frees when it is collected, so a helper that let the document go out of
# scope and handed back only its children would be handing back dangling
# pointers -- a use-after-free that would show up as an occasional
# segfault, not a failing assertion.
private def with_blocks(&)
  document = Burl::UI::Markdown.parse(FIXTURE)
  yield Burl::UI::Markdown.blocks(document)
end

describe Burl::UI::Markdown do
  it "parses a document into its top-level blocks, in source order" do
    document = Burl::UI::Markdown.parse(FIXTURE)
    Burl::UI::Markdown.document?(document).should be_true

    kinds = Burl::UI::Markdown.blocks(document).map do |node|
      case
      when Burl::UI::Markdown.heading?(node)    then :heading
      when Burl::UI::Markdown.paragraph?(node)  then :paragraph
      when Burl::UI::Markdown.list?(node)       then :list
      when Burl::UI::Markdown.code_block?(node) then :code_block
      else                                           :other
      end
    end
    kinds.should eq([:heading, :paragraph, :list, :code_block])
  end

  it "identifies a heading and its level" do
    with_blocks do |blocks|
      heading = blocks[0]
      Burl::UI::Markdown.heading?(heading).should be_true
      Burl::UI::Markdown.heading_level(heading).should eq(1)
      Burl::UI::Markdown.text(heading).should eq("Shopping")
    end
  end

  it "returns nil rather than cmark's 0 for a non-heading's level" do
    with_blocks { |blocks| Burl::UI::Markdown.heading_level(blocks[1]).should be_nil }
  end

  it "distinguishes bold (strong) from italic (emphasis) inline" do
    with_blocks do |blocks|
      inlines = Burl::UI::Markdown.blocks(blocks[1])

      strong = inlines.select { |n| Burl::UI::Markdown.strong?(n) }
      emphasis = inlines.select { |n| Burl::UI::Markdown.emphasis?(n) }
      strong.size.should eq(1)
      emphasis.size.should eq(1)
      Burl::UI::Markdown.text(strong.first).should eq("bold")
      Burl::UI::Markdown.text(emphasis.first).should eq("italic")

      # ...and neither predicate claims the other's node.
      Burl::UI::Markdown.emphasis?(strong.first).should be_false
      Burl::UI::Markdown.strong?(emphasis.first).should be_false
    end
  end

  it "flattens a whole paragraph to its plain text, markup stripped" do
    with_blocks do |blocks|
      Burl::UI::Markdown.text(blocks[1]).should eq("A bold claim and an italic one.")
    end
  end

  it "identifies a bulleted list and its items" do
    with_blocks do |blocks|
      list = blocks[2]
      Burl::UI::Markdown.list?(list).should be_true
      Burl::UI::Markdown.bullet_list?(list).should be_true
      Burl::UI::Markdown.ordered_list?(list).should be_false

      items = Burl::UI::Markdown.blocks(list)
      items.size.should eq(2)
      items.all? { |item| Burl::UI::Markdown.list_item?(item) }.should be_true
      items.map { |item| Burl::UI::Markdown.text(item) }.should eq(["milk", "eggs"])
    end
  end

  it "tells an ordered list apart from a bulleted one" do
    document = Burl::UI::Markdown.parse("1. one\n2. two\n")
    list = Burl::UI::Markdown.blocks(document).first
    Burl::UI::Markdown.ordered_list?(list).should be_true
    Burl::UI::Markdown.bullet_list?(list).should be_false
  end

  it "identifies a fenced code block, its language, and its literal text" do
    with_blocks do |blocks|
      code = blocks[3]
      Burl::UI::Markdown.code_block?(code).should be_true
      Burl::UI::Markdown.code_language(code).should eq("crystal")
      # The body is kept verbatim, quotes and trailing newline included --
      # a code block is the one place markup must *not* be interpreted.
      Burl::UI::Markdown.text(code).should eq(%(puts "hello"\n))
    end
  end

  it "reports no language for a bare fence, and nil for a non-code-block" do
    document = Burl::UI::Markdown.parse("```\nplain\n```\n")
    bare = Burl::UI::Markdown.blocks(document).first
    Burl::UI::Markdown.code_block?(bare).should be_true
    Burl::UI::Markdown.code_language(bare).should be_nil

    with_blocks { |blocks| Burl::UI::Markdown.code_language(blocks[0]).should be_nil }
  end

  it "keeps inline code as text but marks it as code, not a code block" do
    document = Burl::UI::Markdown.parse("Run `crystal spec` now.")
    paragraph = Burl::UI::Markdown.blocks(document).first
    inline = Burl::UI::Markdown.blocks(paragraph).find! { |n| Burl::UI::Markdown.inline_code?(n) }
    Burl::UI::Markdown.code_block?(inline).should be_false
    Burl::UI::Markdown.text(paragraph).should eq("Run crystal spec now.")
  end

  it "joins a soft-wrapped paragraph's lines with a space" do
    document = Burl::UI::Markdown.parse("one\ntwo\n")
    paragraph = Burl::UI::Markdown.blocks(document).first
    Burl::UI::Markdown.text(paragraph).should eq("one two")
  end

  it "parses GFM extensions, not just CommonMark" do
    # A table is GFM-only: with extensions off this would come back as a
    # single paragraph, which is what makes it a real assertion that
    # `EXTENSIONS` actually reaches the parser.
    document = Burl::UI::Markdown.parse("| a | b |\n| - | - |\n| 1 | 2 |\n")
    table = Burl::UI::Markdown.blocks(document).first
    table.type.table?.should be_true
  end

  it "returns an empty block list for empty source" do
    document = Burl::UI::Markdown.parse("")
    Burl::UI::Markdown.blocks(document).should be_empty
  end
end
