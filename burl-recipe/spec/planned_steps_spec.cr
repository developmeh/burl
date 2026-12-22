require "./spec_helper"

# Plan 430 (burl-recipenames read it, 2026-12-22): a verb's steps are
# planned at each place it is called, so ten verbs that each call the next
# eight times came to more than a thousand million steps, and planning
# never ended. Planning stops past `PLANNED_STEPS`, and the recipe says so.

# `levels` verbs, V1 calling V2 `calls` times and so on; the last has
# `calls` steps of its own.
private def planned_verbs(levels : Int32, calls : Int32) : Array({Int64, String, String})
  (1..levels).map do |i|
    step = i == levels ? "Note it" : "V#{i + 1}"
    {i.to_i64, "V#{i}", "Verb: V#{i}\n  Doc: One of them.\n" + Array.new(calls) { "  #{step}" }.join('\n')}
  end
end

private def planned_recipe(levels : Int32, calls : Int32) : {Array(BurlRecipe::Run::Step), BurlRecipe::Run::Planning}
  built_ins = [BurlRecipe::Signature.new("Note it", "note.it", nil, BurlRecipe::Origin::BuiltIn)]
  resolve = ->(_ref : BurlMd::WikiLinks::Ref) { nil.as(Int64?) }
  vocabulary = BurlRecipe::Vocabulary.new(planned_verbs(levels, calls), resolve, built_ins)
  body = "Recipe: R\n  V1"
  BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 99_i64, title: "R").run.reject(&.info).map(&.message).should be_empty
  reads = BurlRecipe::Calls.step_reads(body, vocabulary)
  made = BurlRecipe::Run::Planning.new
  {BurlRecipe::Run.planned(reads.select(&.block.== 1), reads, vocabulary, 99_i64, body: body, made: made), made}
end

private def planned_all(steps : Array(BurlRecipe::Run::Step)) : Array(BurlRecipe::Run::Step)
  steps.flat_map { |step| [step] + planned_all(step.inner) }
end

describe "the steps a recipe comes to" do
  # Predicted: 1 + 8 + 64 + 512, eight times as many a level.
  it "are counted at every call" do
    {1 => 9, 2 => 73, 3 => 585}.each do |levels, count|
      steps, made = planned_recipe(levels, 8)
      made.steps.should eq count
      planned_all(steps).size.should eq count
      planned_all(steps).any?(&.cut).should be_false
      made.over?.should be_false
    end
  end

  # Predicted: planning ends a little past the limit, at most the rest of
  # the clauses then open, and the calls it did not plan say why. Six
  # levels come to 299593, so without the limit this fails and ends.
  it "stop at the limit" do
    steps, made = planned_recipe(6, 8)
    made.over?.should be_true
    made.steps.should be <= BurlRecipe::Run::PLANNED_STEPS + 6 * 8
    planned_all(steps).compact_map(&.cut).uniq!.should eq [
      "This comes to more than 10,000 steps, with the steps of every verb it calls, so it cannot run.",
    ]
  end
end
