require "./spec_helper"

# Note 2945: a notebook that was never saved has one connection, so accept
# must read through the one its write transaction holds.

private def never_saved(&)
  db = Burl::Database.in_memory(File.tempname("burl-accept-unsaved", ".burl"))
  begin
    yield db, Burl::Notes.new(db.db)
  ensure
    db.close
  end
end

describe "accepting a recipe in a notebook that was never saved" do
  it "accepts a recipe that names a note" do
    never_saved do |db, notes|
      notes.create(nil, "Plan", "## Log\n\nText", format: "markdown")
      recipe = notes.create(nil, "R", "Recipe: R\n  Find heading named \"Log\" in [[Plan]] as got", format: "recipe")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
      acceptance.accept!(recipe.id).should be_true
      acceptance.accepted?(recipe.id).should be_true
    end
  end

  it "accepts a recipe and the verb note it calls, as they were shown" do
    never_saved do |db, notes|
      notes.create(nil, "Plan", "## Log\n\nText", format: "markdown")
      verb = notes.create(nil, "V", "Verb: Read the log\n  Find heading named \"Log\" in [[Plan]] as got", format: "recipe")
      recipe = notes.create(nil, "R", "Recipe: R\n  Read the log", format: "recipe")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
      shown = acceptance.fingerprint(notes.find(recipe.id).not_nil!.body)
      shown[1].keys.should eq [verb.stable_id]
      acceptance.accept!(recipe.id, shown).should be_true
      acceptance.accepted?(recipe.id).should be_true
    end
  end
end
