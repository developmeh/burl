require "./spec_helper"

# Epic RECIPES 2, the shared unit: the words in braces a text block or a
# quote holds (SPEC 2, *Tables, text blocks and code fences under a step*;
# REVIEW 2859 Q5), and a value that never changes what a step means.

private def block_words(text : String) : Array({Int32, String})
  BurlRecipe::Braces.of_block(text).map { |b| {b.line, b.word} }
end

describe BurlRecipe::Braces do
  it "finds each word in braces of a quote, with its columns" do
    BurlRecipe::Braces.of("Due {task.due} {today}").map { |b| {b.start, b.stop, b.word} }
      .should eq [{4, 14, "task.due"}, {15, 22, "today"}]
  end

  # Predicted: backticks and an inner fence hold no braces to fill; a
  # fence left open runs to the end; an unclosed backtick is text.
  it "leaves out backticks and a fence inside the block" do
    block_words("a {x}\n`{no}` {y}\n```crystal\n{no}\n```\n{z}").should eq [{0, "x"}, {1, "y"}, {5, "z"}]
    block_words("~~~\n{no}\n```\n{no}").should be_empty
    block_words("a ` {x}").should eq [{0, "x"}]
    block_words("``a ` {no}`` {x}").should eq [{0, "x"}]
  end

  # Predicted: only the last braces of a heading line are a mark.
  it "says which braces end a heading line" do
    BurlRecipe::Braces.of_block("## {day} plan {board}\ntext {board}\n#tag {x}").map(&.mark).should eq [false, true, false, false]
  end

  it "fills each word the block gives a value for, and leaves the rest" do
    BurlRecipe::Braces.fill_block("## Plan {board}\n`{day}` {day}") { |word| word == "day" ? "{board}" : nil }
      .should eq "## Plan {board}\n`{day}` {board}"
  end
end

describe BurlRecipe::Filled do
  # Predicted: a value's own signs mean nothing, whatever they are.
  it "matches a value's *, ?, ] and > as themselves in a glob" do
    glob = BurlRecipe::Filled.new([{"Notes on ", false}, {"a*b? ]>", true}, {"*", false}])
    glob.glob.matches?("notes on a*b? ]> and more").should be_true
    glob.glob.matches?("notes on axxb? ]>").should be_false
  end

  it "matches a value's signs as themselves in a regular expression" do
    BurlRecipe::Filled.new([{"Week [0-9]+ ", false}, {"(a|b)", true}]).regex.matches?("Week 51 (a|b)").should be_true
    BurlRecipe::Filled.new([{"Week [0-9]+ ", false}, {"(a|b)", true}]).regex.matches?("Week 51 a").should be_false
  end

  # Predicted: a word that starts with a value is words to look for; one
  # that starts with a typed sign is that filter, and a value of two words
  # there is refused, since the second would read as a word of its own.
  it "splits a task query into what was typed and what a value says" do
    split = BurlRecipe::Filled.new([{"+home ", false}, {"-due:2026-01-01 +fun", true}, {" due:", false}, {"2026-12-21", true}])
    split.query.should eq({"+home due:2026-12-21", ["-due:2026-01-01", "+fun"]})
    expect_raises(BurlRecipe::Refused, %(+ takes one word here, and "a b" is not one.)) do
      BurlRecipe::Filled.new([{"+", false}, {"a b", true}]).query
    end
  end
end
