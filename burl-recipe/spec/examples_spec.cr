require "./spec_helper"

# Plan 430 RL7: what an example starts from (ADR-0064, sections 6 and 8).
# Its samples are the Background's, then its own, and its steps and the
# Background's are read only when that example is run.

private def ex_built_ins : Array(BurlRecipe::Signature)
  [
    BurlRecipe::Signature.new("Archive {id: note}", "note.archive", BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Rename {id: note} to {title: text}", "note.retitle", BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn),
  ]
end

# Only Inbox is a note in this notebook; Box and Today are made by samples.
private def ex_linter(body : String, example : Int32? = nil) : BurlRecipe::Linter
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { ref.target == "Inbox" ? 10_i64 : nil }
  vocabulary = BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, ex_built_ins)
  BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 1_i64, title: "R", example: example)
end

private EX_BODY = <<-RECIPE
  Recipe: R
    Archive [[Inbox]]

  Background:
    Sample [[Inbox]]:
      """todo.txt
      Call the plumber +home
      """
    Sample [[Box]]:
      """
      | task |
      |---|
      """
    Rename [[Box]] to "Shelf" as shelf

  Example: one
    Sample [[inbox]]:
      """todo.txt
      Buy stamps +home
      """
    Sample [[Today]]:
      """plain
      """
    Archive shelf
    Run
  RECIPE

describe BurlRecipe::Examples do
  it "starts an example from the background's samples, then its own, one per title" do
    note = BurlRecipe::Parser.note(EX_BODY)
    example = BurlRecipe::Examples.blocks(note).first
    samples = BurlRecipe::Examples.samples(note, example)
    samples.map { |s| {s.title, s.format, s.body} }.should eq [
      {"Box", "markdown", "| task |\n|---|"},
      {"inbox", "todotxt", "Buy stamps +home"},
      {"Today", "plain", ""},
    ]
  end

  it "reads neither the background's steps nor an example's unless that example runs" do
    linter = ex_linter(EX_BODY)
    linter.run.reject(&.info).should be_empty
    linter.reads.map(&.line).should eq [2]
  end

  it "reads the background's steps and the example's when it runs, the background's names bound" do
    linter = ex_linter(EX_BODY, example: 16)
    linter.run.reject(&.info).map(&.message).should eq ["No note is titled \"Box\"."]
    linter.reads.map { |r| {r.line, r.block} }.should eq [{2, 1}, {14, 4}, {24, 16}]
  end

  it "marks a sample whose text names no note format, run or not" do
    body = "Recipe: R\n  Archive [[Inbox]]\n\nExample: e\n  Sample [[Inbox]]:\n    \"\"\"todo\n    a\n    \"\"\"\n  Run"
    problems = ex_linter(body).run.reject(&.info)
    problems.map { |p| {p.line, p.start, p.message} }.should eq [
      {6, 4, "\"todo\" is not a note format. Name one of: todo.txt, todotxt, markdown, md, plain, text, recipe, code."},
    ]
    BurlRecipe::Examples.samples(BurlRecipe::Parser.note(body), BurlRecipe::Examples.blocks(BurlRecipe::Parser.note(body)).first).should be_empty
  end
end
