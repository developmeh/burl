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
  # `built_on` is what the buffer was loaded from: the note as it stands,
  # unless another writer changed it since.
  def typed(note : Burl::Note, text : String, lands : String = text, built_on : String? = nil) : Nil
    @notes.atomically do
      writing = Burl::Recipe::Acceptance.new(@notes.session, @notes, "device-a")
      was = built_on || @notes.find(note.id).not_nil!.body
      writing.vouching(note.id, text, was) { @notes.set_body(note.id, lands) }
    end
  end

  # The row as another computer's file brings it: no signature of this one.
  def unsign(note : Burl::Note) : Nil
    @db.exec("UPDATE recipe_acceptance SET signature = NULL WHERE note_stable_id = ?", note.stable_id)
  end

  def arrived(note : Burl::Note, at : String) : Nil
    @db.exec("INSERT INTO recipe_acceptance (note_stable_id, device, recipe_hash, reach, accepted_at) " \
             "VALUES (?, 'device-a', x'00', '{}', ?)", note.stable_id, at)
  end

  def accepted?(note : Burl::Note) : Bool
    @acceptance.accepted?(note.id)
  end

  # Whether this computer holds a row for the note itself.
  def row?(note : Burl::Note) : Bool
    @db.query_one("SELECT count(*) FROM recipe_acceptance WHERE note_stable_id = ? AND device = 'device-a'",
      note.stable_id, as: Int64) > 0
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

  # Note 3044, ruled with 2979: what a person types is accepted, the reading
  # of the whole notebook included, a verb note's too.
  it "keeps a recipe accepted when the verb note it calls is typed into a find across the notebook" do
    with_vouch_rig do |rig|
      verb = rig.note("", "Tidy")
      rig.typed(verb, VOUCH_VERB)
      caller = rig.note("", "Call")
      rig.typed(caller, VOUCH_CALLER)
      rig.accepted?(caller).should be_true
      rig.typed(verb, VOUCH_VERB + "\n  Find note linking to [[Log]] as pages")
      Burl::Recipe::Acceptance.reads_notebook?(rig.acceptance.reach_of(VOUCH_CALLER)).should be_true
      rig.accepted?(caller).should be_true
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

  # Condition b: a save that merges anything vouches for nothing, whoever's
  # lines win.
  it "vouches for nothing when the note is not what the buffer was built on" do
    with_vouch_rig do |rig|
      blanked = rig.note("")
      rig.typed(blanked, VOUCH_RECIPE, built_on: VOUCH_RECIPE + " ")
      rig.accepted?(blanked).should be_false
      back = rig.note("", title: "Back")
      rig.typed(back, VOUCH_RECIPE)
      rig.typed(back, VOUCH_RECIPE + " ", built_on: VOUCH_RECIPE + "\n  Add text \"theirs\" to [[Log]]")
      rig.accepted?(back).should be_false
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

  # REVIEW 3101: a verb note accepted only as part of a recipe has no row of
  # its own. A typed edit of it, built on the exact text that recipe
  # reaches, keeps the recipe accepted and renews no other.
  it "keeps a recipe accepted over a typed edit of a verb note that was accepted only through it" do
    with_vouch_rig do |rig|
      verb = rig.note(VOUCH_VERB, "Tidy")
      recipe = rig.note(VOUCH_CALLER, "Call")
      other = rig.note(VOUCH_CALLER, "Call too")
      rig.acceptance.accept!(recipe.id).should be_true
      at = rig.accepted_at(recipe)
      rig.row?(verb).should be_false
      rig.typed(verb, VOUCH_VERB.sub("Tidies.", "Tidies up."))
      rig.accepted?(recipe).should be_true
      rig.accepted_at(recipe).should eq(at)
      rig.row?(verb).should be_false
      rig.accepted?(other).should be_false
      rig.row?(other).should be_false
    end
  end

  it "keeps a recipe accepted over a typed edit of a verb note it reaches through another" do
    with_vouch_rig do |rig|
      inner = rig.note("Verb: Sweep {n: note}\n  Doc: Sweeps.\n  n: The note.\n  Archive n", "Sweep")
      rig.note(VOUCH_VERB.sub("Archive n", "Sweep n"), "Tidy")
      recipe = rig.note(VOUCH_CALLER, "Call")
      rig.acceptance.accept!(recipe.id).should be_true
      rig.acceptance.reach_of(VOUCH_CALLER).size.should eq(2)
      rig.typed(inner, "Verb: Sweep {n: note}\n  Doc: Sweeps up.\n  n: The note.\n  Archive n")
      rig.accepted?(recipe).should be_true
      rig.row?(inner).should be_false
    end
  end

  it "renews, of two recipes that reach the verb note, only the one that stood accepted" do
    with_vouch_rig do |rig|
      verb = rig.note(VOUCH_VERB, "Tidy")
      other = rig.note("Verb: Sweep {n: note}\n  Doc: Sweeps.\n  n: The note.\n  Archive n", "Sweep")
      both = rig.note("Recipe: Both\n  Tidy [[Log]]\n  Sweep [[Log]]", "Both")
      one = rig.note(VOUCH_CALLER, "Call")
      rig.acceptance.accept!(both.id).should be_true
      rig.acceptance.accept!(one.id).should be_true
      rig.notes.set_body(other.id, "Verb: Sweep {n: note}\n  Doc: Theirs.\n  n: The note.\n  Archive n")
      rig.accepted?(both).should be_false
      rig.typed(verb, VOUCH_VERB.sub("Tidies.", "Tidies up."))
      rig.accepted?(one).should be_true
      rig.accepted?(both).should be_false
    end
  end

  it "asks again for that recipe when the verb note is changed by a write that is not typed here" do
    with_vouch_rig do |rig|
      verb = rig.note(VOUCH_VERB, "Tidy")
      recipe = rig.note(VOUCH_CALLER, "Call")
      rig.acceptance.accept!(recipe.id).should be_true
      rig.notes.set_body(verb.id, VOUCH_VERB.sub("Tidies.", "Tidies up."))
      rig.accepted?(recipe).should be_false
    end
  end

  it "asks again when the typed edit of the verb note was built on a text another writer changed" do
    with_vouch_rig do |rig|
      verb = rig.note(VOUCH_VERB, "Tidy")
      recipe = rig.note(VOUCH_CALLER, "Call")
      rig.acceptance.accept!(recipe.id).should be_true
      rig.notes.set_body(verb.id, VOUCH_VERB.sub("Tidies.", "Theirs."))
      rig.typed(verb, VOUCH_VERB.sub("Tidies.", "Mine."))
      rig.accepted?(recipe).should be_false
      rig.typed(verb, VOUCH_VERB.sub("Tidies.", "Mine."), built_on: VOUCH_VERB)
      rig.accepted?(recipe).should be_false
    end
  end

  it "asks again when the typed edit makes the verb note call one nobody here accepted or typed" do
    with_vouch_rig do |rig|
      verb = rig.note(VOUCH_VERB, "Tidy")
      rig.note("Verb: Sweep {n: note}\n  Doc: Sweeps.\n  n: The note.\n  Archive n", "Sweep")
      recipe = rig.note(VOUCH_CALLER, "Call")
      rig.acceptance.accept!(recipe.id).should be_true
      rig.typed(verb, VOUCH_VERB.sub("Archive n", "Sweep n"))
      rig.accepted?(recipe).should be_false
    end
  end

  # A row that arrived in a notebook file is nobody's accept here: it covers
  # no verb, and its time is not taken.
  it "counts no row this computer did not sign" do
    with_vouch_rig do |rig|
      verb = rig.note("", "Tidy")
      rig.typed(verb, VOUCH_VERB)
      rig.unsign(verb)
      recipe = rig.note("", "Call")
      rig.typed(recipe, VOUCH_CALLER)
      rig.accepted?(recipe).should be_false
    end
  end

  it "takes no time from a row this computer did not sign" do
    with_vouch_rig do |rig|
      recipe = rig.note("")
      rig.arrived(recipe, "2001-01-01T00:00:00.000Z")
      rig.typed(recipe, VOUCH_RECIPE)
      rig.accepted?(recipe).should be_true
      rig.accepted_at(recipe).should_not start_with "2001"
    end
  end

  it "keeps the save and accepts nothing when this computer has no key to sign with" do
    with_vouch_rig do |rig|
      recipe = rig.note("")
      with_scratch_path(".file") do |blocker|
        File.write(blocker, "")
        saved = Burl::AcceptSignature.keys
        Burl::AcceptSignature.keys = Burl::AcceptSignature::FileKeys.new(File.join(blocker, "serve_host_key_ed25519"))
        begin
          rig.typed(recipe, VOUCH_RECIPE)
          rig.notes.find(recipe.id).not_nil!.body.should_not be_empty
          rig.accepted?(recipe).should be_false
        ensure
          Burl::AcceptSignature.keys = saved
        end
      end
    end
  end

  # The signed statement names the way, so an audit can tell the two apart
  # with no column for it (security-coordinator's condition e on note 2979).
  it "says how each accept was made: by typing here, or by read and accept" do
    with_vouch_rig do |rig|
      recipe = rig.note("")
      rig.typed(recipe, VOUCH_RECIPE)
      rig.acceptance.accepted_how(recipe.id).should eq(Burl::AcceptSignature::Kind::Typed)
      rig.acceptance.accept!(recipe.id).should be_true
      rig.acceptance.accepted_how(recipe.id).should eq(Burl::AcceptSignature::Kind::Recipe)
      rig.typed(recipe, VOUCH_RECIPE + "\n  Add text \"two\" to [[Log]]")
      rig.acceptance.accepted_how(recipe.id).should eq(Burl::AcceptSignature::Kind::Typed)
    end
  end

  it "keeps the way when burl carries the accept over its own rewrite" do
    with_vouch_rig do |rig|
      recipe = rig.note("")
      rig.typed(recipe, VOUCH_RECIPE)
      rig.acceptance.carrying([recipe.id]) { }
      rig.acceptance.accepted_how(recipe.id).should eq(Burl::AcceptSignature::Kind::Typed)
      rig.accepted?(recipe).should be_true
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
