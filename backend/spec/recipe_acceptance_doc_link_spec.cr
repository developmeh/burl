require "./spec_helper"

# Plan 430 backlog (o), answered by Paul on 2026-12-05 ("A. Read a Doc
# line's links as their words"): a Doc line describes a recipe and does
# nothing, so where its links point does not take back an acceptance.
# Editing the Doc line's words still does.
#
# Predicted before the change: making the note the Doc line names, or
# renaming one to that title, un-accepts the recipe, because its link is
# then hashed as the note's stable id instead of its words.

private DL_BODY = "Recipe: Tidy\n  Doc: Keeps [[Garden plan]] in mind.\n  Rename [[Inbox]] to \"Inbox done\""

private def dl_setup(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Inbox")
    recipe = notes.create(nil, "Tidy", body: DL_BODY, format: "recipe")
    acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
    acceptance.accept!(recipe.id)
    acceptance.accepted?(recipe.id).should be_true
    yield notes, recipe, acceptance
  end
end

describe "a recipe's Doc line and its acceptance" do
  it "stays accepted when a note its Doc line names is made" do
    dl_setup do |notes, recipe, acceptance|
      notes.create(nil, "Garden plan")
      acceptance.accepted?(recipe.id).should be_true
    end
  end

  it "stays accepted when a note is renamed to the title its Doc line names, which binds the link" do
    dl_setup do |notes, recipe, acceptance|
      other = notes.create(nil, "Garden notes")
      notes.rename(other.id, "Garden plan")
      notes.find(recipe.id).not_nil!.body.should contain("[[Garden plan::")
      acceptance.accepted?(recipe.id).should be_true
    end
  end

  it "is taken back when the Doc line's words change" do
    dl_setup do |notes, recipe, acceptance|
      notes.set_body(recipe.id, DL_BODY.sub("Keeps", "Forgets"))
      acceptance.accepted?(recipe.id).should be_false
    end
  end

  it "is taken back when a step's link comes to name another note, as before" do
    dl_setup do |notes, recipe, acceptance|
      notes.set_body(recipe.id, DL_BODY.sub("Rename [[Inbox]]", "Rename [[Garden plan]]"))
      notes.create(nil, "Garden plan")
      acceptance.accepted?(recipe.id).should be_false
    end
  end
end
