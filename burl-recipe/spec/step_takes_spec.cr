require "./spec_helper"

# A list given where a step takes rows is told of `Rows from`, and a line
# no verb reads is told the step nearest to it (note 2883;
# burl-coordinator, 2026-12-22 and 2026-12-31). Each example says what was
# predicted.

private STK_BUILT_INS = [
  BurlRecipe::Signature.new("Clear due of {t: task}", "task.clear_due_one", nil, BurlRecipe::Origin::BuiltIn),
  BurlRecipe::Signature.new("Clear all {list: text}", "seen.clear_all", nil, BurlRecipe::Origin::BuiltIn),
  BurlRecipe::Signature.new("Rename {id: note} to {title: text}", "note.retitle", BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn),
  BurlRecipe::Signature.new("Add a row to {n: note} from {t: task}", "rows.add_one", nil, BurlRecipe::Origin::BuiltIn),
]

private def stk_lint(steps : String) : Array(String)
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { ref.target == "Gone" ? nil : 1_i64 }
  vocabulary = BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, STK_BUILT_INS)
  BurlRecipe::Linter.new("Recipe: R\n#{steps}", vocabulary, BurlRecipe::Graph.new(vocabulary), 1_i64, title: "This note").run
    .reject(&.info).map(&.message)
end

private STK_TAKES = "Add rows to takes tasks, rows or notes here;"

describe "a value that no clause of a step takes" do
  # Predicted: 1.87's sentence, and after it the step that makes rows of
  # what the name holds.
  it "names Rows from where rows are taken and a list is given" do
    stk_lint(%(  Find "h2" in [[Plan]] as parts\n  Add rows to [[Log]] from parts))
      .should eq ["#{STK_TAKES} parts is headings (line 2). Rows from makes rows of a list."]
  end

  # Predicted: text is no list, so 1.87's sentence stands alone. Green
  # before the change and after it.
  it "names no other step for a quote" do
    stk_lint(%(  Add rows to [[Log]] from "Plan")).should eq [%(#{STK_TAKES} "Plan" is text.)]
  end

  # Predicted: Add rows takes tasks, so nothing is marked. Green before and
  # after.
  it "marks nothing for tasks" do
    stk_lint("  Tasks of [[Plan]] as todo\n  Add rows to [[Log]] from todo").should be_empty
  end
end

describe "the step a line is nearest" do
  # Predicted: of the steps that start with its first word, the one that
  # shares the most words with it, and the first of those that share as
  # many. Before, always the first: Rows of.
  it "is the one that shares the most words" do
    stk_lint("  Notes of [[Plan]] as pages\n  Rows from pages with .link as found")
      .should eq [%(No verb reads this step. Did you mean "Rows from {x: notes} taking {k: text}"?)]
    stk_lint(%(  Clear everything in [[Plan]] all)).should eq [%(No verb reads this step. Did you mean "Clear all {list: text}"?)]
    stk_lint("  Rename [[Plan]]").should eq [%(No verb reads this step. Did you mean "Rename {id: note} to {title: text}"?)]
    stk_lint("  Frobnicate [[Plan]]").should eq ["No verb reads this step."]
  end
end
