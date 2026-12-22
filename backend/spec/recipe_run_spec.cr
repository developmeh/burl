require "./spec_helper"
require "../src/burl/mcp"

# Plan 430, slice 3: running a recipe, and accepting it to run. Each
# example's comment says what was predicted before it first ran.

private RUN_DAY = Time.utc(2026, 11, 18)

private def run_of(notes : Burl::Notes, body : String) : Burl::Recipe::Run
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, nil)
  raise "did not plan: #{plan}" if plan.is_a?(String)
  Burl::Recipe::Run.new(notes, plan, vocabulary, RUN_DAY)
end

describe Burl::Recipe::Run do
  # Predicted: a recipe with a lint mark plans nothing and says how many
  # problems (item 8: nothing runs); a verb note waits for slice 4.
  it "refuses to plan a recipe with problems, or a verb note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      Burl::Recipe::Run.plan("Recipe: r\n  Frob\n  Frob", "recipe", vocabulary, nil).should eq("2 problems")
      verb = "Verb: Tidy {folder: note}\n  Doc: d\n  folder: f\n  Archive folder"
      Burl::Recipe::Run.plan(verb, "recipe", vocabulary, nil).should eq("A verb note runs when a recipe calls it.")
    end
  end

  # Predicted: step-through writes one step and pauses (item 10); the
  # bindings after it hold the date words and the bound note; the next
  # step uses the binding and the run is done.
  it "steps a real run, pausing between steps, with the bindings after each" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox")
      run = run_of(notes, %(Recipe: r\n  Rename [[Inbox]] to "Inbox {today}" as box\n  Archive box))
      run.step!.should be_true
      run.status.paused?.should be_true
      notes.find(inbox.id).not_nil!.title.should eq("Inbox 2026-11-18")
      first = run.records[0]
      first.outcome.written?.should be_true
      first.bindings["box"].should eq(inbox.id)
      first.bindings["yesterday"].should eq("2026-11-17")
      run.records[1].outcome.pending?.should be_true
      run.step!.should be_true
      run.status.done?.should be_true
      notes.find(inbox.id).not_nil!.archived?.should be_true
      run.step!.should be_false
    end
  end

  # Predicted: a step whose preview changes nothing is already done, and
  # is not called (run-again's green).
  it "reports a step already done when its preview changes nothing" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Inbox")
      run = run_of(notes, %(Recipe: r\n  Rename [[Inbox]] to "Inbox"))
      run.run!
      run.records[0].outcome.already_done?.should be_true
      run.status.done?.should be_true
    end
  end

  # Predicted: a step that fails stops the run in the state it failed in
  # (item 11); what earlier steps wrote stays written.
  it "stops at a failed step and keeps what was written before it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox")
      notes.create(nil, "Journal")
      run = run_of(notes, %(Recipe: r\n  Rename [[Inbox]] to "Done" as d\n  Archive "Journal > {today}"\n  Rename d to "Again"))
      run.run!
      run.status.failed?.should be_true
      run.records.map(&.outcome).should eq([Burl::Recipe::Run::Outcome::Written, Burl::Recipe::Run::Outcome::Failed,
                                            Burl::Recipe::Run::Outcome::Pending])
      run.records[1].reason.should eq("there is no note Journal > 2026-11-18")
      notes.find(inbox.id).not_nil!.title.should eq("Done")
      run.wrote?.should be_true
    end
  end

  # Predicted: stop leaves the run stopped, the later steps unrun, and
  # nothing more is stepped.
  it "stops between steps" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Inbox")
      run = run_of(notes, %(Recipe: r\n  Rename [[Inbox]] to "A" as a\n  Rename a to "B"))
      run.step!
      run.stop!
      run.status.stopped?.should be_true
      run.step!.should be_false
      run.records[1].outcome.pending?.should be_true
    end
  end

  # Predicted: a quoted path walks titles from the top, ignoring case.
  it "resolves a note path and fails on one that is missing" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      todo = notes.create(nil, "Todo")
      day = notes.create(todo.id, "2026-11-18")
      run = run_of(notes, %(Recipe: r\n  Archive "todo > {today}"))
      run.resolve_path("Todo > 2026-11-18").should eq(day.id)
      expect_raises(Burl::Recipe::Run::PathMissing, "there is no note Todo > nope") { run.resolve_path("Todo > nope") }
      run.run!
      notes.find(day.id).not_nil!.archived?.should be_true
    end
  end
end

describe Burl::Recipe::Acceptance do
  # Predicted: a recipe is not accepted until accepted; an edit to its
  # text un-accepts it; a rename that only rewrites its link keeps it
  # (Paul, 2026-10-15).
  it "accepts a recipe's text on this machine, through link-only renames" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox")
      recipe = notes.create(nil, "R", body: "Recipe: r\n  Archive [[Inbox]]", format: "recipe")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
      acceptance.accepted?(recipe.id).should be_false
      acceptance.accept!(recipe.id)
      acceptance.accepted?(recipe.id).should be_true
      Burl::Recipe::Acceptance.new(db.db, notes, "device-b").accepted?(recipe.id).should be_false
      notes.rename(inbox.id, "Box")
      notes.find(recipe.id).not_nil!.body.should_not eq("Recipe: r\n  Archive [[Inbox]]")
      acceptance.accepted?(recipe.id).should be_true
      notes.set_body(recipe.id, "Recipe: r\n  Archive [[Box]]\n  Archive [[Box]]")
      acceptance.accepted?(recipe.id).should be_false
    end
  end
end

describe "Burl::Recipe::Run#preview" do
  # Predicted: a preview writes nothing; a step reading a binding an
  # earlier step makes waits on that line; a missing path says it would
  # fail; a step changing nothing has no changes.
  it "previews each step without writing" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox")
      notes.create(nil, "Journal")
      run = run_of(notes, %(Recipe: r\n  Rename [[Inbox]] to "Box {today}" as b\n  Archive b\n  Archive "Journal > {today}"\n  Rename [[Inbox]] to "Inbox"))
      sight = run.preview
      sight[0].changes.map { |c| {c.field, c.after} }.should eq([{"title", "Box 2026-11-18"}])
      sight[1].reason.should eq("known once line 2 has run")
      sight[2].reason.should eq("would fail: there is no note Journal > 2026-11-18")
      sight[3].changes.should be_empty
      notes.find(inbox.id).not_nil!.title.should eq("Inbox")
      run.records.all?(&.outcome.pending?).should be_true
    end
  end
end

describe "Burl::Recipe::Run#undo!" do
  # Predicted: one undo takes a whole run back, last step first, to the
  # notes as they were (item 11); two steps writing one note fold to the
  # last one's hash, so the up-front check passes.
  it "takes a whole run back, two steps on one note included" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox")
      run = run_of(notes, %(Recipe: r\n  Rename [[Inbox]] to "A" as a\n  Rename a to "B" as b\n  Archive b))
      run.run!
      notes.find(inbox.id).not_nil!.archived?.should be_true
      run.undo!
      note = notes.find(inbox.id).not_nil!
      {note.title, note.archived?, note.parent_id}.should eq({"Inbox", false, nil})
      run.status.stopped?.should be_true
      run.wrote?.should be_false
    end
  end

  # Predicted: a note changed since the run wrote it refuses the whole
  # undo, naming it, and nothing is undone.
  it "refuses the whole undo when a note it wrote has changed since" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox")
      other = notes.create(nil, "Other")
      run = run_of(notes, %(Recipe: r\n  Rename [[Inbox]] to "A"\n  Rename [[Other]] to "O"))
      run.run!
      notes.rename(inbox.id, "Mine now")
      expect_raises(Burl::Verbs::Refused, /changed since the run wrote it/) { run.undo! }
      notes.find(other.id).not_nil!.title.should eq("O")
      notes.find(inbox.id).not_nil!.title.should eq("Mine now")
    end
  end
end

describe "Burl::Recipe::Run (slice 3 break pass)" do
  # Predicted (F2): a step already done binds the note its own slot
  # named, so the step reading it runs.
  it "binds an already-done step's note for the next step" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a = notes.create(nil, "A")
      run = run_of(notes, %(Recipe: r\n  Rename [[A]] to "A" as a\n  Archive a))
      run.run!
      run.records.map(&.outcome).should eq([Burl::Recipe::Run::Outcome::AlreadyDone, Burl::Recipe::Run::Outcome::Written])
      run.records[0].bindings["a"].should eq(a.id)
      notes.find(a.id).not_nil!.archived?.should be_true
    end
  end

  # Predicted (F3): a verb's undo refusing after a later step's undo has
  # run rolls that one back too, so nothing is undone.
  it "undoes nothing when one step's undo refuses" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      p = notes.create(nil, "P")
      b = notes.create(p.id, "B")
      a = notes.create(nil, "A")
      run = run_of(notes, %(Recipe: r\n  Archive [[B]]\n  Rename [[A]] to "A2"))
      run.run!
      notes.delete(p.id)
      expect_raises(Burl::Verbs::Refused, /could not be undone, so nothing was/) { run.undo! }
      notes.find(a.id).not_nil!.title.should eq("A2")
      run.wrote?.should be_true
    end
  end

  # Predicted (P1): a quoted value naming a binding an earlier step makes
  # waits on that line in a preview.
  it "previews a quoted {name} from an earlier step as waiting" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Inbox")
      run = run_of(notes, %(Recipe: r\n  Rename [[Inbox]] to "Box" as b\n  Archive "{b}"))
      run.preview[1].reason.should eq("known once line 2 has run")
    end
  end

  # Plan 430 backlog (r): one run fills one day. Predicted: the clock
  # answers 2026-11-18 once and 2026-11-19 after (midnight passes between
  # the two steps), but the runner hands every verb the run's own day as
  # `_run_today`, so both template copies say the 18th. Red before the
  # runner passed it: the second copy read the 19th off the clock.
  it "fills one day across a run that spans midnight, the run's own" do
    calls = 0
    was = Burl::Verbs::NoteFromTemplate.clock
    Burl::Verbs::NoteFromTemplate.clock = -> {
      day = calls == 0 ? "2026-11-18" : "2026-11-19"
      calls += 1
      Time.parse(day, "%Y-%m-%d", Time::Location.local)
    }
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        template = notes.create(nil, "T", body: "Day {today}, after {yesterday}")
        run = run_of(notes, %(Recipe: r\n  Make note "A" under [[T]] from template [[T]]\n  Make note "B" under [[T]] from template [[T]]))
        run.step!.should be_true
        run.step!.should be_true
        run.status.done?.should be_true
        made = notes.children(template.id).map { |n| {n.title, n.body} }.sort
        made.should eq([{"A", "Day 2026-11-18, after 2026-11-17"}, {"B", "Day 2026-11-18, after 2026-11-17"}])
      end
    ensure
      Burl::Verbs::NoteFromTemplate.clock = was
    end
  end
end
