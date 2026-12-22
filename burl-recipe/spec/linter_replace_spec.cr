require "./spec_helper"

# Epic RECIPES 2 (note 2883): the two ways to write Replace that mean
# another step, marked with that step (SPEC 4; note 2877).

private def replace_marks(step : String) : Array(String)
  place = {"p" => BurlRecipe::Shape::Place}
  steps = [
    BurlRecipe::Signature.new("Replace {p: text} with {t: text}", "text.replace_place", nil, BurlRecipe::Origin::BuiltIn, shapes: place),
    BurlRecipe::Signature.new("Replace text of {p: text} with {t: text}", "text.replace_text", nil, BurlRecipe::Origin::BuiltIn, shapes: place),
    BurlRecipe::Signature.new("Replace text of {n: note} with {t: text}", "text.replace_note", nil, BurlRecipe::Origin::BuiltIn),
  ]
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { ref.target == "Plan" ? 1_i64 : nil }
  vocabulary = BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, steps, formats: {1_i64 => "markdown"})
  BurlRecipe::Linter.new("Recipe: R\n  #{step}", vocabulary, BurlRecipe::Graph.new(vocabulary), 8_i64, title: "R").run
    .reject(&.info).map(&.message)
end

describe "Replace, marked with the step that is meant" do
  it "says Replace text of for a whole note" do
    replace_marks(%(Replace [[Plan]] with "x"))
      .should eq ["Plan is a note, not a thing in one. To replace its text, write Replace text of [[Plan]] with."]
    replace_marks(%(Replace text of [[Plan]] with "x")).should be_empty
  end

  it "says Replace rows of table for a table's text, in words or a query" do
    mark = ["A table holds rows, not text. Write Replace rows of table named \"...\" in a note, with the rows."]
    replace_marks(%(Replace text of table named "Costs" in [[Plan]] with "x")).should eq mark
    replace_marks(%(Replace text of table in [[Plan]] with "x")).should eq mark
    replace_marks(%(Replace text of "h2 table" in [[Plan]] with "x")).should eq mark
    replace_marks(%(Replace table named "Costs" in [[Plan]] with "x")).should be_empty
    replace_marks(%(Replace text of heading named "Log" in [[Plan]] with "x")).should be_empty
  end
end
