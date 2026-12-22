require "./spec_helper"

# Plan 430: a recipe whose verbs come to more steps than a run may have is
# not planned, so nothing of it runs (`BurlRecipe::Run::PLANNED_STEPS`).
describe "a recipe of more steps than a run may have" do
  # Predicted: the sentence in place of a plan, for the panel and a
  # schedule alike; with two levels, a plan.
  it "says so and has no plan" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Log", "")
      (1..6).each do |i|
        step = i == 6 ? %(Rename [[Log]] to "x") : "V#{i + 1}"
        notes.create(nil, "V#{i}", "Verb: V#{i}\n  Doc: One of them.\n" + Array.new(8) { "  #{step}" }.join('\n'), format: "recipe")
      end
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      Burl::Recipe::Run.plan("Recipe: R\n  V1", "recipe", vocabulary, nil).should eq(
        "This comes to more than 10,000 steps, with the steps of every verb it calls, so it cannot run.")
      Burl::Recipe::Run.plan("Recipe: R\n  V5", "recipe", vocabulary, nil).should be_a(Array(Burl::Recipe::Run::Step))
    end
  end
end
