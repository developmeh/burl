require "./spec_helper"

# A line that holds more than ASCII is read through an array of its
# characters, so that a long one costs no more than its length. These
# pin the columns on such a line.
describe "recipe columns on a line that holds more than ASCII" do
  it "finds the words in braces, outside code spans, and the heading's mark" do
    BurlRecipe::Braces.of("é{a} é{b}").map { |b| {b.start, b.stop, b.word} }.should eq([{1, 4, "a"}, {6, 9, "b"}])
    BurlRecipe::Braces.of_block("é\n# é `{x}` {board}").map { |b| {b.start, b.stop, b.word, b.line, b.mark} }
      .should eq([{10, 17, "board", 1, true}])
    BurlRecipe::Braces.of_block("`é` ``{a}`` {b} `{c}").map(&.word).should eq(["b", "c"])
  end

  it "fills a block, asking from the last word to the first" do
    asked = [] of String
    filled = BurlRecipe::Braces.fill_block("é {a} é {b} {c}\n{d}é") do |word|
      asked << word
      word == "b" ? nil : word.upcase
    end
    filled.should eq("é A é {b} C\nDé")
    asked.should eq(["d", "c", "b", "a"])
  end

  it "reads a line's tokens" do
    BurlRecipe::Lexer.tokens("é [[a]] \"é\" due[é y] {\"a\":1}").map { |t| {t.text, t.start, t.stop} }.should eq([
      {"é", 0, 1}, {"[[a]]", 2, 7}, {"é", 8, 11}, {"due[é y]", 12, 20}, {"{\"a\":1}", 21, 28},
    ])
  end

  it "binds the slots of a verb's signature" do
    resolve = ->(_ref : BurlMd::WikiLinks::Ref) { nil.as(Int64?) }
    words = BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, [] of BurlRecipe::Signature)
    names = BurlRecipe::Names.places("Verb: Éé {a: note} é { b: note}\n  Doc: d\n  a: x\n  b: y\n  Rename a to \"1\"", words, 1_i64)
    names.select(&.binds).map { |n| {n.name, n.start, n.stop} }.should eq([{"a", 10, 11}, {"b", 23, 24}])
  end
end
