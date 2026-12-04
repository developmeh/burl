require "./spec_helper"

# The completer's three questions about the text (plan 430, RL2): whether
# a typed step already reads as a verb, whether the caret's line is a step
# line, and which names are bound above it. burl-recipe answers all three.

private def complete_vocab : Burl::Recipe::Vocabulary
  verbs = [] of {Int64, String, String}
  resolve = ->(_ref : Burl::WikiLinks::Ref) { 1_i64.as(Int64?) }
  Burl::Recipe::Vocabulary.new(verbs, resolve)
end

describe Burl::Recipe::Complete do
  it "says a typed step reads once it reads as a verb, and not before" do
    Burl::Recipe::Complete.reads_as_step?("Archive [[Inbox]]", complete_vocab).should be_true
    Burl::Recipe::Complete.reads_as_step?("Then Archive [[Inbox]]", complete_vocab).should be_true
    Burl::Recipe::Complete.reads_as_step?("Arch", complete_vocab).should be_false
    Burl::Recipe::Complete.reads_as_step?("Frob [[Inbox]]", complete_vocab).should be_false
  end

  it "takes a recipe's step lines, and not its headers or meta lines" do
    body = "Recipe: R\n  Doc: d\n  Archive [[A]]\n\nVerb: V {x: note}\n  Doc: d\n  x: it\n  Archive x"
    rows = (0..7).map { |row| Burl::Recipe::Complete.step_line?(body, "recipe", row) }
    rows.should eq [false, false, true, true, false, false, false, true]
  end

  it "takes a fence's lines in a markdown note, and nothing outside it" do
    body = "Notes\n\n```recipe\nArchive [[A]]\n```\n"
    (0..4).map { |row| Burl::Recipe::Complete.step_line?(body, "markdown", row) }.should eq [false, false, false, true, false]
  end

  it "offers the names bound above the caret, with their kinds and lines" do
    body = "Recipe: R\n  Rename [[A]] to \"B\" as box\n  Archive box"
    bound = Burl::Recipe::Complete.bindings(body, "recipe", 2, complete_vocab)
    bound.map { |name, b| {name, b.kind, b.line} }.should eq [{"box", Burl::Verbs::Kind::Note, 2}]
  end
end
