require "./spec_helper"

# A private verb is a level like any other: the run counts every call, so
# the mark does too, whether the private verbs stand in the recipe's own
# note or in a verb note it calls.

private def chain_of(count : Int32, last : String) : String
  (1..count).map do |n|
    step = n == count ? last : "P#{n + 1} to"
    "Verb: P#{n} {to: note}\n  Doc: d\n  to: where\n  #{step}"
  end.join("\n\n")
end

private def names(first : Array(String), count : Int32, last = [] of String) : String
  (first + (1..count).map { |n| "P#{n}" } + last).join(" > ")
end

private def too_deep(chain : String) : String
  "Verbs nest 17 deep from here (#{chain}); the limit is 16."
end

private def marks(body : String, verbs = [] of {Int64, String, String}) : Array({Int32, String})
  resolve = ->(_ref : BurlMd::WikiLinks::Ref) { 1_i64.as(Int64?) }
  built_ins = [BurlRecipe::Signature.new("Add text {s: text} to {n: note}", "text.add", nil, BurlRecipe::Origin::BuiltIn)]
  vocabulary = BurlRecipe::Vocabulary.new(verbs, resolve, built_ins)
  linter = BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 9_i64, title: "R")
  linter.run.reject(&.info).map { |p| {p.line, p.message} }
end

private ADD = "Add text \"deep\" to to"

private def verb_note(title : String, count : Int32, last : String = ADD) : String
  "Verb: #{title} {to: note}\n  Doc: d\n  to: where\n  P1 to\n\n#{chain_of(count, last)}"
end

describe "the depth mark over private verbs" do
  it "marks the recipe's call when 17 private verbs stand under it" do
    marks("Recipe: r\n  P1 [[Log]]\n\n#{chain_of(17, ADD)}").should eq [{2, too_deep(names([] of String, 17))}]
  end

  it "leaves 16 private verbs unmarked" do
    marks("Recipe: r\n  P1 [[Log]]\n\n#{chain_of(16, ADD)}").should be_empty
  end

  it "counts a verb note's private verbs in a call to it" do
    verbs = [{1_i64, "Deep", verb_note("Deep", 16)}]
    marks("Recipe: r\n  Deep [[Log]]", verbs).should eq [{2, too_deep(names(["Deep"], 16))}]
    marks("Recipe: r\n  Deep [[Log]]", [{1_i64, "Deep", verb_note("Deep", 15)}]).should be_empty
  end

  it "goes on from a private verb into a verb note" do
    verbs = [{1_i64, "Tail", "Verb: Tail {to: note}\n  Doc: d\n  to: where\n  #{ADD}"}]
    marks("Recipe: r\n  P1 [[Log]]\n\n#{chain_of(16, "Tail to")}", verbs)
      .should eq [{2, too_deep(names([] of String, 16, ["Tail"]))}]
  end
end
