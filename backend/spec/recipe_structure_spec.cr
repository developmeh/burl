require "./spec_helper"

# Plan 430, slice RL1: the lint marks that come from the shape of a
# recipe note, read by burl-recipe's parser (ADR-0064, sections 1 to 3).
# They join the marks the step reader makes, so the editor, the run bar
# and `burl_recipe_lint` all show them.

private def structure_vocab : Burl::Recipe::Vocabulary
  verbs = [] of {Int64, String, String}
  resolve = ->(_ref : Burl::WikiLinks::Ref) { 1_i64.as(Int64?) }
  Burl::Recipe::Vocabulary.new(verbs, resolve)
end

private def structure_marks(body : String, format = "recipe") : Array({Int32, Int32, Int32, String})
  Burl::Recipe.lint(body, format, structure_vocab).map { |i| {i.line, i.start, i.stop, i.message} }
end

describe "a recipe note's shape" do
  it "marks a meta line after the first step, with the reason" do
    body = "Recipe: R\n  Archive [[Old]]\n  Schedule: a day starts"
    structure_marks(body).should contain({3, 2, 12, "Move this Schedule line up, under Recipe: and above the first step"})
  end

  it "marks a step that is not indented under its header" do
    body = "Recipe: R\nArchive [[Old]]"
    structure_marks(body).should eq [
      {2, 0, 1, "Indent this line under its header, like the other lines of its block"},
    ]
  end

  it "leaves a recipe whose lines sit under their header unmarked" do
    structure_marks("Recipe: R\n  Doc: d\n  Archive [[Old]]").should be_empty
  end

  it "marks a recipe fence's shape at the fence's own note lines" do
    body = "Notes\n\n```recipe\nArchive [[Old]]\nUse {\"a\": }\n```\n"
    marks = structure_marks(body, "markdown").select { |m| m[3].includes?("JSON") }
    marks.map(&.[0]).should eq [5]
  end

  it "makes a recipe with a misplaced line refuse to run, as any mark does" do
    plan = Burl::Recipe::Run.plan("Recipe: R\nArchive [[Old]]", "recipe", structure_vocab, nil)
    plan.should be_a(String)
  end
end
