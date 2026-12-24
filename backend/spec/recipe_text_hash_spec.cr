require "./spec_helper"

# A recipe, a verb note it reaches and a todo.txt line that runs a recipe are
# each accepted for a text, and each is checked against the text that is used
# now, read from the rows. Here the rows are rewritten with plain SQL, so no
# burl write runs and the accept rows stay as they were. Helpers are prefixed
# `rt_`, since every backend spec shares one binary.

private RT_VERB = "Verb: Tidy {x: note}\n  Doc: Archives a note.\n  x: The note.\n  Archive x"

private RT_RECIPE = "Recipe: Weekly\n  Tidy [[Box]]\n  Rename [[Box]] to \"Done\""

private def rt_world(db) : {Burl::Notes, Burl::Note, Burl::Note, Burl::Recipe::Acceptance}
  notes = Burl::Notes.new(db.db)
  notes.create(nil, "Box")
  verbs = notes.create(nil, "Verbs")
  tidy = notes.create(verbs.id, "Tidy", RT_VERB, format: "recipe")
  recipe = notes.create(nil, "Weekly", RT_RECIPE, format: "recipe")
  acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
  acceptance.accept!(recipe.id).should be_true
  acceptance.accepted?(recipe.id).should be_true
  {notes, recipe, tidy, acceptance}
end

# One line row of `note` rewritten in place.
private def rt_rewrite_row!(db, notes : Burl::Notes, note : Burl::Note, was : String, now : String) : Nil
  before = db.db.query_all("SELECT hex(recipe_hash), reach FROM recipe_acceptance ORDER BY note_stable_id", as: {String, String?})
  db.db.exec("UPDATE blocks SET text = replace(text, ?, ?) WHERE note_id = ?", was, now, note.id)
  notes.find(note.id).not_nil!.body.should contain(now)
  db.db.query_all("SELECT hex(recipe_hash), reach FROM recipe_acceptance ORDER BY note_stable_id", as: {String, String?}).should eq(before)
end

describe "a recipe's accept, checked against the text that is used" do
  it "does not hold for a recipe whose rows were rewritten" do
    with_test_db do |db|
      notes, recipe, _, acceptance = rt_world(db)
      rt_rewrite_row!(db, notes, recipe, "\"Done\"", "\"Filed\"")
      acceptance.accepted?(recipe.id).should be_false
    end
  end

  it "does not hold when the rows of a verb note it reaches were rewritten" do
    with_test_db do |db|
      notes, recipe, tidy, acceptance = rt_world(db)
      rt_rewrite_row!(db, notes, tidy, "Archive x", "Rename x to \"Gone\"")
      acceptance.accepted?(recipe.id).should be_false
    end
  end

  it "does not hold for a todo.txt line whose text is not the one recorded" do
    with_test_db do |db|
      notes, _, _, acceptance = rt_world(db)
      line = "Run [[Weekly]] due:2099-01-05 rec:1d"
      id = "0" * 32
      acceptance.lines.record!(id, line)
      acceptance.lines.yours?(id, line).should be_true
      acceptance.lines.yours?(id, "Run [[Weekly]] due:2099-01-06 rec:1d").should be_false
      other = notes.create(nil, "Other", "Recipe: Other\n  Archive [[Box]]", format: "recipe")
      other.format.should eq("recipe")
      acceptance.lines.yours?(id, "Run [[Other]] due:2099-01-05 rec:1d").should be_false
    end
  end
end
