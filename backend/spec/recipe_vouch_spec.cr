require "./spec_helper"

# Plan 430, slice OWNRECIPE: what a person's typed save in the window may
# vouch for (security-coordinator's conditions b and f, on note 2979). Every
# `vouch_` name is this file's own.

private VOUCH_RECIPE = "Recipe: Count\n  Add text \"ran\" to [[Log]]"
private VOUCH_VERB   = "Verb: Tidy {n: note}\n  Doc: Tidies.\n  n: The note.\n  Archive n"
private VOUCH_CALLER = "Recipe: Call\n  Tidy [[Log]]"

private class VouchRig
  @db : DB::Database

  getter notes : Burl::Notes
  getter acceptance : Burl::Recipe::Acceptance

  def initialize(db : Burl::Database)
    @db = db.db
    @notes = Burl::Notes.new(db.db)
    @acceptance = Burl::Recipe::Acceptance.new(db.db, @notes, "device-a")
    @notes.create(nil, "Log", "")
  end

  def note(body : String, title : String = "Count") : Burl::Note
    @notes.create(nil, title, body: body, format: "recipe")
  end

  # The window's save of what was typed; `lands` is what the file then has.
  def typed(note : Burl::Note, text : String, lands : String = text) : Nil
    @notes.atomically do
      writing = Burl::Recipe::Acceptance.new(@notes.session, @notes, "device-a")
      writing.vouching(note.id, text) { @notes.set_body(note.id, lands) }
    end
  end

  def accepted?(note : Burl::Note) : Bool
    @acceptance.accepted?(note.id)
  end

  def accepted_at(note : Burl::Note) : String
    @db.query_one("SELECT accepted_at FROM recipe_acceptance WHERE note_stable_id = ? AND device = 'device-a'",
      note.stable_id, as: String)
  end
end

private def with_vouch_rig(&)
  with_test_db { |db| yield VouchRig.new(db) }
end

describe "what a typed save vouches for" do
  it "accepts a recipe typed into an empty note, white space counting as empty" do
    with_vouch_rig do |rig|
      recipe = rig.note("\n  \n")
      rig.typed(recipe, VOUCH_RECIPE)
      rig.accepted?(recipe).should be_true
    end
  end

  # The file can hold a link with the id of its note where the editor shows
  # only the title, so it does not have the typed characters and does have
  # the typed recipe.
  it "accepts though the stored link carries its note's id" do
    with_vouch_rig do |rig|
      log = rig.notes.all.find! { |note| note.title == "Log" }
      recipe = rig.note("")
      rig.typed(recipe, VOUCH_RECIPE, lands: VOUCH_RECIPE.sub("[[Log]]", "[[Log::#{log.stable_id}]]"))
      rig.notes.find(recipe.id).not_nil!.body.should_not eq VOUCH_RECIPE
      rig.accepted?(recipe).should be_true
    end
  end

  it "keeps an accepted recipe accepted over edits, at the time it was first accepted" do
    with_vouch_rig do |rig|
      recipe = rig.note("")
      rig.typed(recipe, VOUCH_RECIPE)
      was = rig.accepted_at(recipe)
      sleep 5.milliseconds
      rig.typed(recipe, VOUCH_RECIPE + "\n  Add text \"two\" to [[Log]]")
      rig.accepted?(recipe).should be_true
      rig.accepted_at(recipe).should eq was
    end
  end

  it "vouches for nothing on a recipe that had text nobody here accepted" do
    with_vouch_rig do |rig|
      recipe = rig.note(VOUCH_RECIPE)
      rig.typed(recipe, VOUCH_RECIPE + " ")
      rig.accepted?(recipe).should be_false
    end
  end

  # Another writer's text is then what the person typed onto.
  it "does not end the asking once another writer has changed the recipe" do
    with_vouch_rig do |rig|
      recipe = rig.note("")
      rig.typed(recipe, VOUCH_RECIPE)
      rig.notes.set_body(recipe.id, VOUCH_RECIPE + "\n  Add text \"theirs\" to [[Log]]")
      rig.typed(recipe, VOUCH_RECIPE + "\n  Add text \"mine\" to [[Log]]")
      rig.accepted?(recipe).should be_false
    end
  end

  it "vouches for nothing when the file does not end up with the typed text" do
    with_vouch_rig do |rig|
      recipe = rig.note("")
      rig.typed(recipe, VOUCH_RECIPE, lands: VOUCH_RECIPE + "\n  Add text \"merged\" to [[Log]]")
      rig.accepted?(recipe).should be_false
    end
  end

  it "vouches for no recipe that calls a verb note nobody here accepted or typed" do
    with_vouch_rig do |rig|
      rig.note(VOUCH_VERB, "Tidy")
      recipe = rig.note("", "Call")
      rig.typed(recipe, VOUCH_CALLER)
      rig.accepted?(recipe).should be_false
    end
  end

  it "vouches for a recipe whose verb note was typed here, and keeps it over an edit of the verb" do
    with_vouch_rig do |rig|
      verb = rig.note("", "Tidy")
      rig.typed(verb, VOUCH_VERB)
      recipe = rig.note("", "Call")
      rig.typed(recipe, VOUCH_CALLER)
      rig.accepted?(recipe).should be_true
      rig.typed(verb, VOUCH_VERB.sub("Tidies.", "Tidies up."))
      rig.accepted?(recipe).should be_true
    end
  end

  it "asks again for a recipe whose verb note another writer changed before it was typed on" do
    with_vouch_rig do |rig|
      verb = rig.note("", "Tidy")
      rig.typed(verb, VOUCH_VERB)
      recipe = rig.note("", "Call")
      rig.typed(recipe, VOUCH_CALLER)
      rig.notes.set_body(verb.id, VOUCH_VERB.sub("Tidies.", "Theirs."))
      rig.typed(verb, VOUCH_VERB.sub("Tidies.", "Mine."))
      rig.accepted?(recipe).should be_false
    end
  end

  it "leaves no record for a note that is no recipe" do
    with_vouch_rig do |rig|
      plain = rig.notes.create(nil, "Plain", "")
      rig.typed(plain, "words")
      rig.acceptance.accepted_ids.should be_empty
    end
  end
end
