require "./spec_helper"

# Epic RECIPES 2 (note 2883), the shared unit: the fields a notebook
# answers for, a note's among them (SPEC 1, *The fields of each type*).
# Each example says what was predicted.

# The text `quote` fills to with `n` bound to a note under Work.
private def field_text(quote : String) : String
  said = ""
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    work = notes.create(nil, "Work", body: "x")
    notes.create(work.id, "Plan", body: "x")
    recipe = notes.create(nil, "R", body: "Recipe: R\n  Notes of [[Work]] as all\n  Decompose all as n and rest", format: "recipe")
    vocabulary = Burl::Recipe::Vocabulary.of(notes)
    steps = Burl::Recipe::Run.plan(recipe.body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
    run = Burl::Recipe::Run.new(notes, steps, vocabulary, Time.utc(2026, 12, 21))
    run.run!
    said = run.expand(quote)
  end
  said
end

describe "A note's fields in a recipe" do
  # Predicted: the note's own, its parent by its title, and a field with
  # nothing in it empty.
  it "reads each field of a note" do
    field_text("{n.title}, {n.path}, {n.format}, {n.status}, {n.parent}, [{n.icon}]")
      .should eq "Plan, Work > Plan, markdown, live, Work, []"
    field_text("{n.link}").should match(/\A\[\[Plan::[0-9a-f]{32}\]\]\z/)
    field_text("{n.created}").should eq Time.local.to_s("%Y-%m-%d")
  end

  # Predicted: a list has no fields, so the run says so.
  it "refuses a field of a list" do
    expect_raises(BurlRecipe::Refused, "all has no title") { field_text("{all.title}") }
  end
end
