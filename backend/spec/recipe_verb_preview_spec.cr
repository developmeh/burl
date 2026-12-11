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

# Two clauses of one verb, told apart by the kind of `x` (ADR-0064, ruling
# 3): a note is archived, a text names what Y is renamed to.
private VP_CLAUSES = "Verb: Tidy {x: note}\n  Doc: Archives a note.\n  x: The note.\n  Archive x\n\n" \
                     "Verb: Tidy {x: text}\n  Doc: Renames Y.\n  x: The new title.\n  Rename [[Y]] to x"

# Plan 430, backlog from RL3; ruled by Paul 2026-12-11 (REVIEW 2468 item 9,
# "The clause picker as drawn in 01-06"): a verb note previewed on its own
# previews the clause the person picks, not always the first.
describe "Burl::Recipe::Run.preview_verb, a verb with several clauses" do
  # Predicted: clause 2 (index 1) asks for a text x and previews its own
  # step, line 9, a rename of Y; nothing is written.
  it "previews the clause picked, with its own slots and steps" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      y = notes.create(nil, "Y")
      verb = notes.create(nil, "Tidy", body: VP_CLAUSES, format: "recipe")
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      vocabulary.verb_notes[verb.id].clauses.map(&.slots.map(&.kind.to_s)).should eq([["Note"], ["Text"]])
      values = {"x" => "Fresh"} of String => Burl::Recipe::Run::Value
      sights = Burl::Recipe::Run.preview_verb(notes, vocabulary, verb.id, values, VP_DAY, clause: 1)
      sights = sights.as(Array(Burl::Recipe::Run::Foresight))
      sights.map(&.step.line).should eq([9])
      sights[0].reason.should be_nil
      # Y's title, and the verb note's own [[Y]] link, which a rename binds
      # to Y's id (first predicted as Y alone: a miss about rename, not the
      # picker).
      sights[0].changes.map(&.note_id).uniq.sort.should eq([y.id, verb.id].sort)
      notes.find(y.id).not_nil!.title.should eq("Y")
    end
  end

  # Predicted: clause 1, the default, previews line 4 only: the steps of
  # the other clause are not run in its place.
  it "previews only the first clause's steps when the first is picked" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Y")
      x = notes.create(nil, "X")
      verb = notes.create(nil, "Tidy", body: VP_CLAUSES, format: "recipe")
      sights = vp_preview(notes, verb, {"x" => x.id} of String => Burl::Recipe::Run::Value)
      sights = sights.as(Array(Burl::Recipe::Run::Foresight))
      sights.map(&.step.line).should eq([4])
    end
  end

  # Predicted: a clause the verb does not have is refused by name.
  it "refuses a clause the verb does not have" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Y")
      verb = notes.create(nil, "Tidy", body: VP_CLAUSES, format: "recipe")
      none = {} of String => Burl::Recipe::Run::Value
      Burl::Recipe::Run.preview_verb(notes, Burl::Recipe::Vocabulary.of(notes), verb.id, none, VP_DAY, clause: 2).should eq("This verb has no clause 3.")
    end
  end
end
