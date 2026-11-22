require "./spec_helper"
require "../src/burl/mcp"

# Plan 430 slice 4b: a verb note previewed on its own, with values for
# its slots (REVIEW 1528 item 5, Paul: "(b) Preview it with values you
# give"; frame vn-verb-preview). Each example's comment says what was
# predicted before it first ran.

private VP_DAY = Time.utc(2026, 11, 20)

private VP_VERB = "Verb: Archive both {a: note} and {b: note}\n  Doc: Archives two notes.\n  a: The first.\n  b: The second.\n  Archive a\n  Archive b"

# Its line 5 binds `m`, which its line 6 reads.
private VP_BINDS = "Verb: Rename and file {n: note}\n  Doc: Renames a note, then archives it.\n  n: The note.\n  Rename n to \"N2\" as m\n  Archive m"

private def vp_preview(notes : Burl::Notes, verb : Burl::Note,
                       values : Hash(String, Burl::Recipe::Run::Value)) : Array(Burl::Recipe::Run::Foresight) | String
  Burl::Recipe::Run.preview_verb(notes, Burl::Recipe::Vocabulary.of(notes), verb.id, values, VP_DAY)
end

describe "Burl::Recipe::Run.preview_verb" do
  # Predicted: with both values given, each of the verb's own steps says
  # what it would archive, numbered by the verb note's lines, and nothing
  # is written.
  it "previews a verb note's steps with the values given, writing nothing" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      verb = notes.create(nil, "Archive both", body: VP_VERB, format: "recipe")
      x = notes.create(nil, "X")
      y = notes.create(nil, "Y")
      sights = vp_preview(notes, verb, {"a" => x.id, "b" => y.id} of String => Burl::Recipe::Run::Value)
      sights = sights.as(Array(Burl::Recipe::Run::Foresight))
      sights.map(&.step.line).should eq([5, 6])
      sights.map(&.reason).should eq([nil, nil])
      # Each archive's changes (its parent and its flag) are its own note's
      # (first predicted as one change each; archive makes two).
      sights.map(&.changes.map(&.note_id).uniq).should eq([[x.id], [y.id]])
      notes.find(x.id).not_nil!.archived?.should be_false
      notes.find(y.id).not_nil!.archived?.should be_false
    end
  end

  # Predicted: with no value for b, the step that reads it says it needs
  # one, and the step that reads a is previewed as before.
  it "says which slot a step needs a value for" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      verb = notes.create(nil, "Archive both", body: VP_VERB, format: "recipe")
      x = notes.create(nil, "X")
      sights = vp_preview(notes, verb, {"a" => x.id} of String => Burl::Recipe::Run::Value)
      sights = sights.as(Array(Burl::Recipe::Run::Foresight))
      sights[0].reason.should be_nil
      sights[0].changes.map(&.note_id).uniq.should eq([x.id])
      sights[1].reason.should eq("needs a value for b")
    end
  end

  # Predicted: a value an earlier step of the verb binds still waits on
  # that step's line, as a recipe preview's does (frame vn-verb-preview:
  # "known once line 4 has run").
  it "waits on a value an earlier step binds" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      verb = notes.create(nil, "Rename and file", body: VP_BINDS, format: "recipe")
      n = notes.create(nil, "N")
      sights = vp_preview(notes, verb, {"n" => n.id} of String => Burl::Recipe::Run::Value)
      sights = sights.as(Array(Burl::Recipe::Run::Foresight))
      sights[0].reason.should be_nil
      # The rename is the verb note's line 4 (first predicted as 5: a
      # miscount of the fixture, not the engine).
      sights[1].reason.should eq("known once line 4 has run")
      notes.find(n.id).not_nil!.title.should eq("N")
    end
  end

  # Predicted: a note that is not a verb note, and a verb note with a lint
  # problem, are not previewed, each with its reason.
  it "refuses a note that is not a verb note, and a verb note with problems" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      plain = notes.create(nil, "Plain", body: "Recipe: r\n  Archive [[Plain]]", format: "recipe")
      vp_preview(notes, plain, {} of String => Burl::Recipe::Run::Value).should eq("This note is not a verb note.")
      broken = notes.create(nil, "Broken", body: "Verb: Do the thing {a: note}\n  Doc: x\n  a: y\n  Frobnicate a", format: "recipe")
      vp_preview(notes, broken, {} of String => Burl::Recipe::Run::Value).should eq("1 problem")
    end
  end
end
