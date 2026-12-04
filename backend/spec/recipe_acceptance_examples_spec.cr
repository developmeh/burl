require "./spec_helper"

# Plan 430 RL3b, AC 2 (ADR-0064, ruling 11): accepting a recipe covers
# what runs -- the recipe, its own verbs and the public verb notes they
# reach -- and not its examples. Each example's comment says what was
# predicted before it first ran.

private AE_PUBLIC = "Verb: Tidy {x: note}\n  Doc: Archives a note.\n  x: The note.\n  Archive x"

private AE_RECIPE = "Recipe: Weekly\n  Tidy [[Box]]\n  Mine [[Box]]\n\n" \
                    "Verb: Mine {x: note}\n  Doc: Renames it.\n  x: The note.\n  Rename x to \"Done\"\n\n" \
                    "Example: it tidies the box\n  Run Tidy [[Box]]"

private def ae_world(db) : {Burl::Notes, Int64, Int64, Burl::Recipe::Acceptance}
  notes = Burl::Notes.new(db.db)
  notes.create(nil, "Box")
  verbs = notes.create(nil, "Verbs")
  tidy = notes.create(verbs.id, "Tidy", AE_PUBLIC, format: "recipe")
  recipe = notes.create(nil, "Weekly", AE_RECIPE, format: "recipe")
  acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
  acceptance.accept!(recipe.id).should be_true
  acceptance.accepted?(recipe.id).should be_true
  {notes, recipe.id, tidy.id, acceptance}
end

describe "RL3b: what accepting a recipe covers" do
  # Predicted: still accepted. The example is not part of what runs.
  it "stays accepted when its Example: block is edited" do
    with_test_db do |db|
      notes, recipe, _, acceptance = ae_world(db)
      notes.set_body(recipe, AE_RECIPE.sub("Run Tidy [[Box]]", "Run Tidy [[Box]]\n  Expect [[Box]] archived"))
      acceptance.accepted?(recipe).should be_true
    end
  end

  # Predicted: still accepted. A second example adds nothing that runs.
  it "stays accepted when an Example: block is added" do
    with_test_db do |db|
      notes, recipe, _, acceptance = ae_world(db)
      notes.set_body(recipe, AE_RECIPE + "\n\nExample: again\n  Run Mine [[Box]]")
      acceptance.accepted?(recipe).should be_true
    end
  end

  # Predicted: un-accepted. A private verb is part of what runs.
  it "is un-accepted when one of its own verbs is edited" do
    with_test_db do |db|
      notes, recipe, _, acceptance = ae_world(db)
      notes.set_body(recipe, AE_RECIPE.sub("Rename x to \"Done\"", "Rename x to \"Filed\""))
      acceptance.accepted?(recipe).should be_false
    end
  end

  # Predicted: un-accepted, and changed_verb names Tidy and line 2.
  it "is un-accepted when a public verb note it calls is edited" do
    with_test_db do |db|
      notes, recipe, tidy, acceptance = ae_world(db)
      notes.set_body(tidy, AE_PUBLIC + "\n  Archive x")
      acceptance.accepted?(recipe).should be_false
      acceptance.changed_verb(recipe).should eq({tidy, 2})
    end
  end

  # Predicted: still accepted. A verb note's own example is not what runs
  # either, so it is left out of the verb's hash in the reach as well.
  it "stays accepted when a public verb note's Example: block is edited" do
    with_test_db do |db|
      notes, recipe, tidy, acceptance = ae_world(db)
      notes.set_body(tidy, AE_PUBLIC + "\n\nExample: one\n  Run Tidy [[Box]]")
      acceptance.accepted?(recipe).should be_true
    end
  end
end
