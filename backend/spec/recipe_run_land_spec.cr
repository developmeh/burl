require "./spec_helper"

# Note 2897 unit 4: a list call is worked out on a read-only handle, which
# writes nothing, and lands on the window's handle in one write. What
# somebody wrote in between stays. Each example's prediction is beside it.

private LD_DAY = Time.utc(2026, 12, 23)

private LD_MOVE = "Recipe: R\n  Tasks of [[Inbox]] with project \"home\" as home\n  Move home to [[Today]]"

# A person's own verb that goes through the home tasks, with `steps` for each.
private def ld_file(steps : String) : String
  "Recipe: R\n" \
  "  Tasks of [[Inbox]] with project \"home\" as home\n" \
  "  File home\n\n" \
  "Verb: File {task: task}\n  Doc: Files one task.\n  task: the task\n#{steps}\n\n" \
  "Verb: File {items: tasks}\n  Doc: Files the first, then the rest.\n  items: the tasks\n" \
  "  Decompose items as task and others\n  File task\n  File others\n\n" \
  "Verb: File {items: no tasks}\n  Doc: Nothing is left.\n  items: the tasks"
end

private def ld_notes(notes : Burl::Notes) : {Burl::Note, Burl::Note}
  {notes.create(nil, "Inbox", format: "todotxt", body: "Buy stamps +home\n  two sheets\nRead a book +fun\nPay rent +home"),
   notes.create(nil, "Today", format: "todotxt", body: "Walk +health")}
end

private def ld_run(notes : Burl::Notes, body : String) : Burl::Recipe::Run
  recipe = notes.create(nil, "R", body: body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  steps = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id)
  raise "did not plan: #{steps}" if steps.is_a?(String)
  Burl::Recipe::Run.new(notes, steps, vocabulary, LD_DAY)
end

# Runs the step before the list, then works the list out on a second,
# read-only handle, in one snapshot.
private def ld_work(db : Burl::Database, run : Burl::Recipe::Run) : Burl::Verbs::Held
  run.step!
  reader = Burl::Database.open_reader(db.path, read_only: true)
  begin
    held = nil
    reader.snapshot { held = run.hold_step!(Burl::Notes.new(reader.db)) }
    held.not_nil!
  ensure
    reader.close
  end
end

private def ld_body(notes : Burl::Notes, note : Burl::Note) : String
  notes.find(note.id).not_nil!.body
end

private def ld_line(notes : Burl::Notes, note : Burl::Note, starts : String) : String
  notes.blocks.of(note.id).find! { |b| b.text.starts_with?(starts) }.stable_id
end

private def ld_entries(db : Burl::Database) : Int64
  db.db.scalar("SELECT COUNT(*) FROM note_log").as(Int64)
end

describe "a list worked out off the window (note 2897 unit 4)" do
  # Predicted: the step says done, and the file has not changed at all.
  it "writes nothing" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox, today = ld_notes(notes)
      run = ld_run(notes, LD_MOVE)
      before = {ld_body(notes, inbox), ld_body(notes, today), ld_entries(db) + 0}
      ld_work(db, run)
      run.status.to_s.should eq("Done")
      {ld_body(notes, inbox), ld_body(notes, today), ld_entries(db)}.should eq(before)
    end
  end

  # Predicted: the same notes as a run at once, and one new history entry
  # each.
  it "lands as a run at once writes" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox, today = ld_notes(notes)
      run = ld_run(notes, LD_MOVE)
      held = ld_work(db, run)
      since = ld_entries(db)
      held.land(notes)
      ld_body(notes, inbox).should eq("Read a book +fun")
      ld_body(notes, today).should eq("Walk +health\nBuy stamps +home\n  two sheets\nPay rent +home")
      (ld_entries(db) - since).should eq(2)
    end
  end

  # Predicted: the line somebody changed, which the run left alone, keeps
  # the change, and the tasks move.
  it "keeps a line somebody changed meanwhile" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox, today = ld_notes(notes)
      run = ld_run(notes, LD_MOVE)
      held = ld_work(db, run)
      notes.set_body(inbox.id, ld_body(notes, inbox).sub("Read a book", "Read two books"))
      held.land(notes)
      ld_body(notes, inbox).should eq("Read two books +fun")
      ld_body(notes, today).should contain("Pay rent +home")
    end
  end

  # Predicted: undo takes back what the landing changed and leaves the edit
  # that was made before it.
  it "undoes only what the landing changed" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox, today = ld_notes(notes)
      run = ld_run(notes, LD_MOVE)
      held = ld_work(db, run)
      notes.set_body(inbox.id, ld_body(notes, inbox).sub("Read a book", "Read two books"))
      held.land(notes)
      run.undo!
      ld_body(notes, inbox).should eq("Buy stamps +home\n  two sheets\nRead two books +fun\nPay rent +home")
      ld_body(notes, today).should eq("Walk +health")
    end
  end

  # Predicted: a note deleted meanwhile stays deleted, and the note the list
  # only read is as it was.
  it "leaves a note deleted meanwhile deleted" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox, _ = ld_notes(notes)
      filed = notes.create(nil, "Filed", format: "markdown", body: "| Task | Date |\n| --- | --- |")
      run = ld_run(notes, ld_file("  Add a row to [[Filed]] from task"))
      held = ld_work(db, run)
      run.status.to_s.should eq("Done")
      since = ld_body(notes, inbox)
      notes.delete(filed.id)
      held.land(notes)
      notes.find(filed.id).should be_nil
      ld_body(notes, inbox).should eq(since)
    end
  end

  # Predicted: the second step fails for the first task, so the list made
  # nothing, though its first step had moved that task in memory.
  it "holds nothing of a list that failed part way" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox, today = ld_notes(notes)
      notes.create(nil, "Plain", format: "markdown", body: "no table here")
      run = ld_run(notes, ld_file("  Move task to [[Today]]\n  Add a row to [[Plain]] from task"))
      before = {ld_body(notes, inbox), ld_body(notes, today)}
      held = ld_work(db, run)
      run.status.to_s.should eq("Failed")
      held.land(notes)
      {ld_body(notes, inbox), ld_body(notes, today)}.should eq(before)
    end
  end
end
