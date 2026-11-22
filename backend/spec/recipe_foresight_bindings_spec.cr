require "./spec_helper"
require "../src/burl/mcp"

# Plan 430 slice 4c-pre: Foresight carries the binding a step makes (Paul,
# REVIEW 1651 item 2: hold the verb preview until Foresight carries
# bindings; frame vn-verb-preview: "shot = 2026-08-23.png" under the
# rename that binds it). Each example's comment says what was predicted
# before it first ran.

private FB_DAY = Time.utc(2026, 11, 20)

# Line 4 binds `shot` from its own arguments, line 5 binds `t` to a note
# its run would create, line 6 binds nothing.
private FB_VERB = "Verb: File it {n: note}\n  Doc: Renames, copies and archives.\n  n: The note.\n" \
                  "  Rename attachment \"shot.png\" of n to \"{today}.png\" as shot\n" \
                  "  Make note \"Fresh\" under n from template n as t\n" \
                  "  Archive n"

private def fb_sights(notes : Burl::Notes, verb : Burl::Note, n : Burl::Note) : Array(Burl::Recipe::Run::Foresight)
  values = {"n" => n.id} of String => Burl::Recipe::Run::Value
  got = Burl::Recipe::Run.preview_verb(notes, Burl::Recipe::Vocabulary.of(notes), verb.id, values, FB_DAY)
  got.as(Array(Burl::Recipe::Run::Foresight))
end

describe "Burl::Recipe::Run::Foresight bindings" do
  # Predicted: line 4 names its binding and its value, the new filename
  # with {today} filled in by this run's day, because the verb says the
  # `name` slot is its result. Line 5 names its binding and has no value,
  # because the note its run creates does not exist yet. Line 6 binds
  # nothing.
  it "names what a step binds, and its value when its arguments give one" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      n = notes.create(nil, "N")
      Burl::Attachments.new(db.db).add(n.id, "shot.png", Bytes[1, 2, 3], "image/png")
      verb = notes.create(nil, "File it", body: FB_VERB, format: "recipe")
      sights = fb_sights(notes, verb, n)
      sights.map(&.step.line).should eq([4, 5, 6])
      sights.map(&.binds).should eq(["shot", "t", nil])
      sights.map(&.bound).should eq(["2026-11-20.png", nil, nil])
    end
  end

  # Predicted: a binding is for display; a later step that reads a name an
  # earlier step binds still waits on that step, as before.
  it "leaves the wait on a bound name as it was" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      n = notes.create(nil, "N")
      Burl::Attachments.new(db.db).add(n.id, "shot.png", Bytes[1, 2, 3], "image/png")
      body = "Verb: File it {n: note}\n  Doc: x\n  n: The note.\n" \
             "  Rename attachment \"shot.png\" of n to \"b.png\" as shot\n" \
             "  Rename attachment shot of n to \"c.png\""
      verb = notes.create(nil, "File it", body: body, format: "recipe")
      sights = fb_sights(notes, verb, n)
      sights[0].bound.should eq("b.png")
      sights[1].reason.should eq("known once line 4 has run")
    end
  end
end
