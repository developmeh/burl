require "./spec_helper"
require "../src/burl/mcp"

# Plan 430, slice 4a: a recipe step that calls a verb note, run, stepped
# into and out of, undone and previewed; and acceptance covering the verb
# notes a recipe reaches (REVIEW 1528, items 1-3). Each example's comment
# says what was predicted before it first ran.

private VR_DAY = Time.utc(2026, 11, 18)

# A verb note that archives both of the notes it is given, as two steps.
private VR_VERB = "Verb: Archive both {a: note} and {b: note}\n  Doc: Archives two notes.\n  a: The first.\n  b: The second.\n  Archive a\n  Archive b"

private def vr_run(notes : Burl::Notes, body : String) : Burl::Recipe::Run
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, nil)
  raise "did not plan: #{plan}" if plan.is_a?(String)
  Burl::Recipe::Run.new(notes, plan, vocabulary, VR_DAY)
end

private def vr_fixture(notes : Burl::Notes) : {Burl::Note, Burl::Note, Burl::Note, Burl::Note}
  verb = notes.create(nil, "Both", body: VR_VERB, format: "recipe")
  x = notes.create(nil, "X")
  y = notes.create(nil, "Y")
  z = notes.create(nil, "Z")
  {verb, x, y, z}
end

private VR_RECIPE = "Recipe: r\n  Archive both [[X]] and [[Y]]\n  Rename [[Z]] to \"Z2\""

describe "Burl::Recipe::Run, calling a verb note" do
  # Predicted: the call plans with the verb note's two steps under it,
  # numbered by the verb note's own lines (5 and 6). The call's records
  # are made from its node once the run is compiled (plan 430, RL8), so
  # it has none until then.
  it "plans a call with the verb note's own steps under it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      verb, _, _, _ = vr_fixture(notes)
      run = vr_run(notes, VR_RECIPE)
      call = run.records[0]
      call.call?.should be_true
      call.step.verb_note.should eq(verb.id)
      call.step.verb_title.should eq("Both")
      call.step.inner.map(&.line).should eq([5, 6])
      call.children.should be_empty
      run.preview
      call.children.map(&.step.line).should eq([5, 6])
      run.records[1].call?.should be_false
    end
  end

  # Predicted: step runs the whole call as one step and pauses after it:
  # both notes archived, the call written with both changes, the rename
  # not yet run, and one frame (the recipe's).
  it "steps a call whole, as one step" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      _, x, y, z = vr_fixture(notes)
      run = vr_run(notes, VR_RECIPE)
      run.step!.should be_true
      run.status.paused?.should be_true
      run.frames.size.should eq(1)
      notes.find(x.id).not_nil!.archived?.should be_true
      notes.find(y.id).not_nil!.archived?.should be_true
      call = run.records[0]
      call.outcome.written?.should be_true
      # Each archive previews two changes, its flag and its new parent.
      call.changes.map(&.note_id).uniq.should eq([x.id, y.id])
      call.children.all?(&.outcome.written?).should be_true
      notes.find(z.id).not_nil!.title.should eq("Z")
      run.step!.should be_true
      run.status.done?.should be_true
    end
  end

  # Predicted: step into pauses before the verb's first step, in a frame
  # whose bindings are its slots and the date words and none of the
  # recipe's names; step runs one of its steps; step out runs the rest
  # and pauses after the call, back in the recipe's frame.
  it "steps into a call and out of it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      _, x, y, _ = vr_fixture(notes)
      run = vr_run(notes, VR_RECIPE)
      run.step_into!.should be_true
      run.status.paused?.should be_true
      run.frames.size.should eq(2)
      run.bindings["a"].should eq(x.id)
      run.bindings["b"].should eq(y.id)
      run.bindings["today"].should eq("2026-11-18")
      # The run's context argument is not a name in the verb's frame.
      run.bindings.has_key?("_run_today").should be_false
      run.bindings.keys.sort.should eq(["a", "b", "today", "tomorrow", "yesterday"])
      notes.find(x.id).not_nil!.archived?.should be_false
      run.step!.should be_true
      notes.find(x.id).not_nil!.archived?.should be_true
      notes.find(y.id).not_nil!.archived?.should be_false
      run.frames.size.should eq(2)
      run.step_out!.should be_true
      run.frames.size.should eq(1)
      notes.find(y.id).not_nil!.archived?.should be_true
      run.records[0].outcome.written?.should be_true
      run.next_index.should eq(1)
    end
  end

  # Predicted: step out straight after step into runs every one of the
  # verb's steps, not just the next, and pauses after the call. (The
  # example above steps once first, so one step is all step out has
  # left, and a step out that ran one step would pass it: mutant B8.)
  it "steps out of a call at once, running all its steps" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      _, x, y, _ = vr_fixture(notes)
      run = vr_run(notes, VR_RECIPE)
      run.step_into!.should be_true
      run.frames.size.should eq(2)
      notes.find(x.id).not_nil!.archived?.should be_false
      notes.find(y.id).not_nil!.archived?.should be_false
      run.step_out!.should be_true
      run.frames.size.should eq(1)
      notes.find(x.id).not_nil!.archived?.should be_true
      notes.find(y.id).not_nil!.archived?.should be_true
      run.records[0].outcome.written?.should be_true
      run.next_index.should eq(1)
    end
  end

  # Predicted: with no call entered there is nothing to step out of, so
  # step out is one step: the call runs whole and the run pauses before
  # the rename. Running the recipe's frame to its end instead would
  # rename Z and finish the run.
  it "steps out in the recipe's own frame as one step, not the rest of the recipe" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      _, x, y, z = vr_fixture(notes)
      run = vr_run(notes, VR_RECIPE)
      run.step_out!.should be_true
      run.status.paused?.should be_true
      run.frames.size.should eq(1)
      run.next_index.should eq(1)
      notes.find(x.id).not_nil!.archived?.should be_true
      notes.find(y.id).not_nil!.archived?.should be_true
      notes.find(z.id).not_nil!.title.should eq("Z")
    end
  end

  # Predicted: stepping the verb's last step closes its frame by itself,
  # so the run pauses at the recipe's next line, not inside an empty frame.
  it "leaves a call's frame when its last step runs" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      vr_fixture(notes)
      run = vr_run(notes, VR_RECIPE)
      run.step_into!
      run.step!
      run.step!
      run.frames.size.should eq(1)
      run.records[0].outcome.written?.should be_true
      run.next_index.should eq(1)
    end
  end

  # Predicted: a failure inside the verb fails the call and the run,
  # naming the verb note's line (first predicted as 6, but Lose has one
  # slot line, so it is 5); the step before it keeps what it wrote.
  it "fails a call by its verb note's failing line" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      _, x, _, z = vr_fixture(notes)
      lose = "Verb: Archive then lose {a: note}\n  Doc: d\n  a: the note\n  Archive a\n  Archive \"Nowhere > Gone\""
      notes.create(nil, "Lose", body: lose, format: "recipe")
      run = vr_run(notes, "Recipe: r\n  Archive then lose [[X]]\n  Rename [[Z]] to \"Z2\"")
      run.run!
      run.status.failed?.should be_true
      call = run.records[0]
      call.outcome.failed?.should be_true
      call.reason.should eq("line 5 of Lose: there is no note Nowhere > Gone")
      notes.find(x.id).not_nil!.archived?.should be_true
      notes.find(z.id).not_nil!.title.should eq("Z")
      run.frames.size.should eq(1)
    end
  end

  # Predicted (burl-support2's break pass): undo after that failure takes
  # back the archive the verb's first step made, and only what wrote goes
  # back to not run: the call and its failing step still say they failed,
  # and why, as a failed step did before slice 4a.
  it "keeps a failed call's failure through an undo" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      _, x, _, _ = vr_fixture(notes)
      lose = "Verb: Archive then lose {a: note}\n  Doc: d\n  a: the note\n  Archive a\n  Archive \"Nowhere > Gone\""
      notes.create(nil, "Lose", body: lose, format: "recipe")
      run = vr_run(notes, "Recipe: r\n  Archive then lose [[X]]\n  Rename [[Z]] to \"Z2\"")
      run.run!
      run.status.failed?.should be_true
      run.wrote?.should be_true
      run.undo!
      notes.find(x.id).not_nil!.archived?.should be_false
      call = run.records[0]
      call.outcome.failed?.should be_true
      call.reason.should eq("line 5 of Lose: there is no note Nowhere > Gone")
      call.children[0].outcome.pending?.should be_true
      call.children[1].outcome.failed?.should be_true
      call.children[1].reason.should eq("there is no note Nowhere > Gone")
    end
  end

  # Predicted: undo takes back the verb's steps with the recipe's, as one.
  it "undoes a call's steps with the rest of the run" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      _, x, y, z = vr_fixture(notes)
      run = vr_run(notes, VR_RECIPE)
      run.run!
      run.status.done?.should be_true
      run.wrote?.should be_true
      run.undo!
      notes.find(x.id).not_nil!.archived?.should be_false
      notes.find(y.id).not_nil!.archived?.should be_false
      notes.find(z.id).not_nil!.title.should eq("Z")
      run.records[0].outcome.pending?.should be_true
      run.records[0].children.all?(&.outcome.pending?).should be_true
    end
  end

  # Predicted: undo after a step into, with the run paused inside the
  # verb, takes back the one step it ran there and closes the frame.
  it "undoes a run paused inside a call" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      _, x, _, _ = vr_fixture(notes)
      run = vr_run(notes, VR_RECIPE)
      run.step_into!
      run.step!
      run.stop!
      run.wrote?.should be_true
      run.undo!
      notes.find(x.id).not_nil!.archived?.should be_false
      run.frames.size.should eq(1)
    end
  end

  # Predicted: preview writes nothing, and a call's foresight is both of
  # its steps' archives; a verb step reading a binding its own earlier
  # step makes waits, named by the verb's line.
  it "previews a call as all its verb note's steps would do" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      _, x, y, _ = vr_fixture(notes)
      sights = vr_run(notes, VR_RECIPE).preview
      sights[0].changes.map(&.note_id).uniq.should eq([x.id, y.id])
      sights[0].reason.should be_nil
      notes.find(x.id).not_nil!.archived?.should be_false
      chained = "Verb: Rename twice {n: note}\n  Doc: d\n  n: the note\n  Rename n to \"A\" as m\n  Rename m to \"{m}B\""
      notes.create(nil, "Twice", body: chained, format: "recipe")
      sight = vr_run(notes, "Recipe: r\n  Rename twice [[X]]").preview[0]
      sight.reason.should eq("line 5 of Twice: known once line 4 has run")
    end
  end
end

describe "Burl::Recipe::Acceptance, over the verb notes a recipe reaches" do
  # Predicted: accepting covers the verb; an edit to the verb un-accepts
  # the recipe, and changed_verb names the verb and the recipe's line 2,
  # which calls it; accepting again covers the edit.
  it "un-accepts a recipe when a verb it calls changes, naming it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      verb, _, _, _ = vr_fixture(notes)
      recipe = notes.create(nil, "R", body: VR_RECIPE, format: "recipe")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
      acceptance.accept!(recipe.id)
      acceptance.accepted?(recipe.id).should be_true
      acceptance.changed_verb(recipe.id).should be_nil
      notes.set_body(verb.id, VR_VERB + "\n  Archive a")
      acceptance.accepted?(recipe.id).should be_false
      acceptance.changed_verb(recipe.id).should eq({verb.id, 2})
      acceptance.accept!(recipe.id)
      acceptance.accepted?(recipe.id).should be_true
    end
  end

  # Predicted: a verb two calls deep is covered too, and its edit is
  # named against the recipe line that leads to it.
  it "covers a verb note a verb note calls" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inner, _, _, _ = vr_fixture(notes)
      outer = notes.create(nil, "Outer", body: "Verb: Outer {n: note}\n  Doc: d\n  n: the note\n  Archive both n and n", format: "recipe")
      recipe = notes.create(nil, "R", body: "Recipe: r\n  Rename [[Z]] to \"Z2\"\n  Outer [[X]]", format: "recipe")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
      # Never accepted: the report lists the reach, and marks nothing changed.
      acceptance.reach_report(recipe.id).should eq([{outer.id, 1, false}, {inner.id, 2, false}])
      acceptance.accept!(recipe.id)
      acceptance.accepted?(recipe.id).should be_true
      notes.set_body(inner.id, VR_VERB + "\n  Archive b")
      acceptance.accepted?(recipe.id).should be_false
      acceptance.changed_verb(recipe.id).should eq({inner.id, 3})
      # The report a reader sees: Outer, then Both under it, Both changed.
      acceptance.reach_report(recipe.id).should eq([{outer.id, 1, false}, {inner.id, 2, true}])
      outer.id.should_not eq(inner.id)
    end
  end

  # Predicted: per recipe (REVIEW 1528 item 2): accepting R1 accepts
  # nothing for R2, which calls the same verb.
  it "accepts a verb note for the recipe it was read with only" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      vr_fixture(notes)
      r1 = notes.create(nil, "R1", body: VR_RECIPE, format: "recipe")
      r2 = notes.create(nil, "R2", body: "Recipe: other\n  Archive both [[Y]] and [[X]]", format: "recipe")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
      acceptance.accept!(r1.id)
      acceptance.accepted?(r1.id).should be_true
      acceptance.accepted?(r2.id).should be_false
    end
  end

  # Predicted (burl-coordinator's ask): a reach that cannot be read never
  # accepts. A v34 row's NULL reach is a reach of no verbs: a recipe that
  # calls none stays accepted, one that calls a verb note does not.
  it "never accepts on a malformed reach, and reads a missing one as no verbs" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      vr_fixture(notes)
      plain = notes.create(nil, "P", body: "Recipe: p\n  Archive [[Z]]", format: "recipe")
      calling = notes.create(nil, "C", body: VR_RECIPE, format: "recipe")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
      acceptance.accept!(plain.id)
      acceptance.accept!(calling.id)
      db.db.exec("UPDATE recipe_acceptance SET reach = NULL")
      spec_sign_recipe_accepts!(db, "device-a")
      acceptance.accepted?(plain.id).should be_true
      acceptance.accepted?(calling.id).should be_false
      ["not json", "[1, 2]", %({"x": 3}), ""].each do |bad|
        db.db.exec("UPDATE recipe_acceptance SET reach = ?", bad)
        spec_sign_recipe_accepts!(db, "device-a")
        acceptance.accepted?(plain.id).should be_false
        acceptance.accepted?(calling.id).should be_false
      end
    end
  end

  # Predicted: a rename that only rewrites the verb note's links keeps the
  # acceptance, as it does for the recipe's own text (Paul, 2026-10-15).
  it "keeps the acceptance through a link-only rename inside a verb note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox")
      notes.create(nil, "Tidy", body: "Verb: Tidy {n: note}\n  Doc: d\n  n: the note\n  Archive [[Inbox]]", format: "recipe")
      recipe = notes.create(nil, "R", body: "Recipe: r\n  Tidy [[Inbox]]", format: "recipe")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
      acceptance.accept!(recipe.id)
      notes.rename(inbox.id, "Box")
      acceptance.accepted?(recipe.id).should be_true
    end
  end
end

describe "Burl::Recipe lint, over the verb notes a recipe calls" do
  # Predicted (burl-support2's break pass, F1): a verb note with a line no
  # verb reads carries its own mark, and before this the recipe calling
  # it linted clean and planning it raised (`best(...).first` on none).
  # Now the call is marked, naming the verb note, and plan answers with
  # the problem instead of raising.
  it "refuses a call to a verb note whose own lines do not read" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "X")
      broken = "Verb: Frob {a: note}\n  Doc: d\n  a: the note\n  Archive a\n  Frobnicate the widget"
      frob = notes.create(nil, "Frob", body: broken, format: "recipe")
      recipe = "Recipe: r\n  Frob [[X]]"
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      # The fixture fired: the verb note's own lint marks line 5.
      Burl::Recipe.lint(broken, "recipe", vocabulary, frob.id).map(&.line).should eq([5])
      issues = Burl::Recipe.lint(recipe, "recipe", vocabulary, nil)
      issues.map { |i| {i.line, i.message} }.should eq([{2, "Frob has 1 problem, so this step cannot run."}])
      Burl::Recipe::Run.plan(recipe, "recipe", vocabulary, nil).should eq("1 problem")
    end
  end

  # Predicted (F1's second case): a verb note's step that two verb notes
  # read equally is marked in that note, so a recipe calling it is
  # refused too -- before, the step ran whichever came first, and the
  # reach left it out (one match only), so editing it un-accepted nothing.
  it "refuses a call to a verb note whose step two verbs read" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "X")
      notes.create(nil, "Sweep one", body: "Verb: Sweep {a: note}\n  Doc: d\n  a: the note\n  Archive a", format: "recipe")
      notes.create(nil, "Sweep two", body: "Verb: Sweep {b: note}\n  Doc: d\n  b: the note\n  Archive b", format: "recipe")
      notes.create(nil, "Outer", body: "Verb: Tidy up {n: note}\n  Doc: d\n  n: the note\n  Sweep n", format: "recipe")
      recipe = "Recipe: r\n  Tidy up [[X]]"
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      issues = Burl::Recipe.lint(recipe, "recipe", vocabulary, nil)
      issues.map { |i| {i.line, i.message} }.should eq([{2, "Outer has 1 problem, so this step cannot run."}])
      Burl::Recipe::Run.plan(recipe, "recipe", vocabulary, nil).should eq("1 problem")
    end
  end
end
