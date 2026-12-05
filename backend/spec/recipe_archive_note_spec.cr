require "./spec_helper"

# Plan 430 backlog (h), REVIEW 2194, redrawn and answered A (Paul,
# 2026-12-05; "preview is a tool not a gate"): an Archive step gets a gray
# note, and so does a step that calls a verb note which archives. A note is
# information: the recipe still plans and runs, as today.
#
# Predicted before the change: no marks at all.

private AN_WORDS = "Archive cannot be fully undone: its version history is not kept."

private def an_marks(notes : Burl::Notes, body : String) : Array({Int32, Int32, Int32, String, Bool})
  Burl::Recipe.marks(body, "recipe", Burl::Recipe::Vocabulary.of(notes)).map { |i| {i.line, i.start, i.stop, i.message, i.info} }
end

private def an_plans?(notes : Burl::Notes, body : String) : Bool
  !Burl::Recipe::Run.plan(body, "recipe", Burl::Recipe::Vocabulary.of(notes), nil).is_a?(String)
end

describe "a gray note on a step that archives" do
  it "notes an Archive step, and the recipe still plans" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Old")
      body = "Recipe: r\n  Archive [[Old]]"
      an_marks(notes, body).should eq([{2, 2, 17, AN_WORDS, true}])
      an_plans?(notes, body).should be_true
    end
  end

  it "notes a step calling a verb note that archives, at any depth, and the call still runs" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Old")
      notes.create(nil, "Tidy", body: "Verb: Tidy {x: note}\n  Doc: d\n  x: it\n  Archive x", format: "recipe")
      notes.create(nil, "Sweep", body: "Verb: Sweep {y: note}\n  Doc: d\n  y: it\n  Tidy y", format: "recipe")
      an_marks(notes, "Recipe: r\n  Tidy [[Old]]").should eq(
        [{2, 2, 14, "Tidy archives a note, which cannot be fully undone: its version history is not kept.", true}])
      an_marks(notes, "Recipe: r\n  Sweep [[Old]]").map(&.[3]).should eq(
        ["Sweep archives a note, which cannot be fully undone: its version history is not kept."])
      an_plans?(notes, "Recipe: r\n  Sweep [[Old]]").should be_true
    end
  end

  it "notes nothing on a recipe that does not archive" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Inbox")
      notes.create(nil, "Name", body: "Verb: Name {x: note}\n  Doc: d\n  x: it\n  Rename x to \"Named\"", format: "recipe")
      an_marks(notes, "Recipe: r\n  Rename [[Inbox]] to \"Done\"\n  Name [[Inbox]]").should be_empty
    end
  end
end
