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

# The same, of the open ones only.
private LD_OPEN = "Recipe: R\n  Tasks of [[Inbox]] with status \"open\" and project \"home\" as home\n" \
                  "  Move home to [[Today]]"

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
# read-only handle.
private def ld_work(db : Burl::Database, run : Burl::Recipe::Run) : Burl::Verbs::Held
  run.step!
  reader = Burl::Database.open_reader(db.path, read_only: true)
  begin
    recipe, body = db.db.query_one("SELECT id, body FROM notes WHERE title = 'R'", as: {Int64, String})
    run.hold_step!(Burl::Notes.new(reader.db), recipe, body)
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

# Somebody else's edit of the one line starting `starts`, the other lines
# keeping their ids; nil deletes it.
private def ld_edit(notes : Burl::Notes, note : Burl::Note, starts : String, to : String?) : Nil
  lines = notes.blocks.of(note.id).compact_map do |b|
    next {b.stable_id.as(String?), b.text} unless b.text.starts_with?(starts)
    to.try { |text| {b.stable_id.as(String?), text} }
  end
  notes.set_body_lines(note.id, lines)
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
      there = -> { {notes.find(inbox.id).try(&.body), notes.find(today.id).try(&.body), ld_entries(db)} }
      before = there.call
      ld_work(db, run)
      run.status.to_s.should eq("Done")
      there.call.should eq(before)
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
      ld_edit(notes, inbox, "Read a book", "Read two books +fun")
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
      ld_edit(notes, inbox, "Read a book", "Read two books +fun")
      held.land(notes)
      run.undo!
      ld_body(notes, inbox).should eq("Buy stamps +home\n  two sheets\nRead two books +fun\nPay rent +home")
      ld_body(notes, today).should eq("Walk +health")
    end
  end

  # Predicted: a note deleted meanwhile stays deleted, and the note the list
  # only read is as it was.
  it "writes nothing once a note it writes was deleted" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox, _ = ld_notes(notes)
      filed = notes.create(nil, "Filed", format: "markdown", body: "| Task | Date |\n| --- | --- |")
      run = ld_run(notes, ld_file("  Add a row to [[Filed]] from task"))
      held = ld_work(db, run)
      run.status.to_s.should eq("Done")
      since = ld_body(notes, inbox)
      notes.delete(filed.id)
      expect_raises(Burl::Verbs::Refused, "Filed was deleted") { held.land(notes) }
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

# Works the Move out, lets `meanwhile` write, and lands it.
private def ld_moved(meanwhile : Proc(Burl::Notes, Burl::Note, Burl::Note, Nil), body : String = LD_MOVE, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    inbox, today = ld_notes(notes)
    run = ld_run(notes, body)
    held = ld_work(db, run)
    meanwhile.call(notes, inbox, today)
    held.land(notes)
    yield run, ld_body(notes, inbox), ld_body(notes, today), -> { ld_body(notes, inbox) }
  end
end

describe "a task the list moves, changed meanwhile (note 2897 unit 4)" do
  # Predicted: it moves with its new text, and Inbox does not keep a copy.
  # Undo then gives Inbox the new text back.
  it "moves with its new text" do
    edit = ->(n : Burl::Notes, inbox : Burl::Note, _t : Burl::Note) { ld_edit(n, inbox, "Pay rent", "Pay the rent +home") }
    ld_moved(edit) do |run, inbox, today, reread|
      inbox.should eq("Read a book +fun")
      today.should eq("Walk +health\nBuy stamps +home\n  two sheets\nPay the rent +home")
      run.undo!
      reread.call.should contain("Pay the rent +home")
    end
  end

  # Predicted: a deleted task is not put into Today.
  it "stays deleted" do
    edit = ->(n : Burl::Notes, inbox : Burl::Note, _t : Burl::Note) { ld_edit(n, inbox, "Pay rent", nil) }
    ld_moved(edit) do |_, inbox, today|
      inbox.should eq("Read a book +fun")
      today.should eq("Walk +health\nBuy stamps +home\n  two sheets")
    end
  end

  # Predicted: a task ticked meanwhile is no longer picked, so it stays.
  it "stays when it was ticked" do
    edit = ->(n : Burl::Notes, inbox : Burl::Note, _t : Burl::Note) { ld_edit(n, inbox, "Pay rent", "x Pay rent +home") }
    ld_moved(edit, LD_OPEN) do |_, inbox, today|
      inbox.should eq("Read a book +fun\nx Pay rent +home")
      today.should_not contain("Pay rent")
    end
  end

  # Predicted: a task that lost the word the recipe picks by stays, as it
  # reads now.
  it "stays when the recipe no longer picks it" do
    edit = ->(n : Burl::Notes, inbox : Burl::Note, _t : Burl::Note) { ld_edit(n, inbox, "Pay rent", "Pay rent +work") }
    ld_moved(edit) do |_, inbox, today|
      inbox.should eq("Read a book +fun\nPay rent +work")
      today.should_not contain("Pay rent")
    end
  end

  # Predicted: a task that stays keeps the lines under it, which the list was
  # moving too.
  it "keeps the lines under a task that stays" do
    edit = ->(n : Burl::Notes, inbox : Burl::Note, _t : Burl::Note) { ld_edit(n, inbox, "Buy stamps", "Buy stamps +work") }
    ld_moved(edit) do |_, inbox, today|
      inbox.should eq("Buy stamps +work\n  two sheets\nRead a book +fun")
      today.should eq("Walk +health\nPay rent +home")
    end
  end

  # Predicted: a line the list left where it was, deleted meanwhile, stays
  # deleted.
  it "keeps a line it did not move deleted" do
    edit = ->(n : Burl::Notes, inbox : Burl::Note, _t : Burl::Note) { ld_edit(n, inbox, "Read a book", nil) }
    ld_moved(edit) do |_, inbox, _today|
      inbox.should_not contain("Read a book")
    end
  end

  # Predicted: Today has that task by now, so it stays where it was, and
  # Today has it once.
  it "stays when the target has it by now" do
    edit = ->(n : Burl::Notes, _i : Burl::Note, today : Burl::Note) do
      n.set_body_lines(today.id, n.blocks.of(today.id).map { |b| {b.stable_id.as(String?), b.text} } + [{nil.as(String?), "Pay rent +home"}])
    end
    ld_moved(edit) do |_, inbox, today|
      inbox.should eq("Read a book +fun\nPay rent +home")
      today.lines.count("Pay rent +home").should eq(1)
    end
  end

  # Predicted: a line written under the task meanwhile goes with it.
  it "takes a line put under it meanwhile" do
    edit = ->(n : Burl::Notes, inbox : Burl::Note, _t : Burl::Note) do
      n.set_body_lines(inbox.id, n.blocks.of(inbox.id).map { |b| {b.stable_id.as(String?), b.text} } + [{nil.as(String?), "  by friday"}])
    end
    ld_moved(edit) do |_, inbox, today|
      inbox.should eq("Read a book +fun")
      today.should end_with("Pay rent +home\n  by friday")
    end
  end
end

# Works the Move out, lets `meanwhile` write, and expects the landing to be
# refused with `reason` and to write nothing.
private def ld_refused(reason : String, meanwhile : Proc(Burl::Notes, Burl::Note, Burl::Note, Nil))
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    inbox, today = ld_notes(notes)
    run = ld_run(notes, LD_MOVE)
    held = ld_work(db, run)
    meanwhile.call(notes, inbox, today)
    there = -> { {notes.find(inbox.id).try(&.body), notes.find(today.id).try(&.body), ld_entries(db)} }
    before = there.call
    expect_raises(Burl::Verbs::Refused, reason) { held.land(notes) }
    there.call.should eq(before)
  end
end

# Runs a recipe that moves through a verb note, edits the verb note before or
# after the list is worked out, and expects the landing to write nothing.
private def ld_verb_edit(*, before_work : Bool)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    inbox, today = ld_notes(notes)
    verb = notes.create(nil, "Send", format: "recipe",
      body: "Verb: Send {items: tasks}\n  Doc: Sends them.\n  items: the tasks\n  Move items to [[Today]]")
    run = ld_run(notes, "Recipe: R\n  Tasks of [[Inbox]] with project \"home\" as home\n  Send home")
    edit = -> { notes.set_body(verb.id, verb.body + "\n  Add text \"sent\" to [[Today]]") }
    edit.call if before_work
    held = ld_work(db, run)
    run.status.to_s.should eq("Done")
    edit.call unless before_work
    there = {ld_body(notes, inbox), ld_body(notes, today), ld_entries(db)}
    expect_raises(Burl::Verbs::Refused, "changed while it ran") { held.land(notes) }
    {ld_body(notes, inbox), ld_body(notes, today), ld_entries(db)}.should eq(there)
  end
end

describe "a landing that is refused (note 2897 unit 4)" do
  # Predicted: the recipe reads otherwise than when the run began.
  it "writes nothing once the recipe was edited" do
    edit = ->(n : Burl::Notes, _i : Burl::Note, _t : Burl::Note) do
      recipe = n.all.find! { |note| note.title == "R" }
      n.set_body(recipe.id, recipe.body + "\n  Add text \"more\" to [[Today]]")
    end
    ld_refused("changed while it ran", edit)
  end

  # Predicted: a verb note the recipe calls was edited, so what was accepted
  # is not what ran.
  it "writes nothing once a verb note it calls was edited" do
    ld_verb_edit(before_work: false)
  end

  # Predicted: the run reads its verb notes when it is made, so one edited
  # after that and before the list is worked out refuses too: the old text ran.
  it "writes nothing once a verb note was edited before the list was worked out" do
    ld_verb_edit(before_work: true)
  end

  # Predicted: the target is gone, so the tasks stay where they are.
  it "writes nothing once the note it moves to was deleted" do
    ld_refused("Today was deleted", ->(n : Burl::Notes, _i : Burl::Note, today : Burl::Note) { n.delete(today.id) })
  end

  # Predicted: a note the run writes is archived by now, so neither is
  # written.
  it "writes nothing once a note it writes was archived" do
    ld_refused("Today was archived", ->(n : Burl::Notes, _i : Burl::Note, today : Burl::Note) { n.set_archived(today.id, true) })
  end
end

describe "a list worked out off the window that cannot all be (note 2897 unit 4)" do
  # Predicted: a task moved on twice by one list is followed to where it
  # ended, with what was typed meanwhile.
  it "follows a task it moved twice" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox, _ = ld_notes(notes)
      later = notes.create(nil, "Later", format: "todotxt", body: "Sleep +health")
      run = ld_run(notes, ld_file("  Move task to [[Today]]\n  Tasks of [[Today]] with project \"home\" as there\n" \
                                  "  Move there to [[Later]]"))
      held = ld_work(db, run)
      run.status.to_s.should eq("Done")
      ld_edit(notes, inbox, "Pay rent", "Pay the rent +home")
      held.land(notes)
      ld_body(notes, later).should contain("Pay the rent +home")
      ld_body(notes, later).should_not contain("Pay rent")
    end
  end

  # Predicted: a step that changes more than lines cannot be worked out off
  # the window, and says so.
  it "fails a step that changes more than lines" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox, today = ld_notes(notes)
      run = ld_run(notes, ld_file("  Move task to [[Today]]\n  Archive [[Today]]"))
      there = {ld_body(notes, inbox), ld_body(notes, today)}
      held = ld_work(db, run)
      run.records.compact_map(&.reason).join(" ").should contain("runs on the window")
      held.land(notes)
      {ld_body(notes, inbox), ld_body(notes, today)}.should eq(there)
    end
  end

  # Predicted: accepted when the run began and not when it lands, so nothing
  # is written.
  it "writes nothing once the recipe is no longer accepted" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox, today = ld_notes(notes)
      run = ld_run(notes, LD_MOVE)
      recipe = notes.all.find! { |note| note.title == "R" }
      Burl::Recipe::Acceptance.new(db.db, notes).accept!(recipe.id).should be_true
      held = ld_work(db, run)
      db.db.exec("DELETE FROM recipe_acceptance")
      there = {ld_body(notes, inbox), ld_body(notes, today)}
      expect_raises(Burl::Verbs::Refused, "changed while it ran") { held.land(notes) }
      {ld_body(notes, inbox), ld_body(notes, today)}.should eq(there)
    end
  end
end

# Works out a list that rewrites each home task, lets `meanwhile` write to
# "Pay rent", and yields Inbox as it is after the landing.
private def ld_rewritten(meanwhile : String?, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    inbox, _ = ld_notes(notes)
    run = ld_run(notes, ld_file("  Replace text of task with \"Settled +home\""))
    held = ld_work(db, run)
    run.status.to_s.should eq("Done")
    ld_edit(notes, inbox, "Pay rent", meanwhile)
    held.land(notes)
    yield ld_body(notes, inbox)
  end
end

describe "a line the list rewrote, changed meanwhile (note 2897 unit 4)" do
  # Predicted: deleted stays deleted, though the list had new text for it.
  it "stays deleted" do
    ld_rewritten(nil) do |inbox|
      inbox.lines.count("Settled +home").should eq(1)
      inbox.should_not contain("Pay rent")
    end
  end

  # Predicted: what somebody typed stays, and the recipe's text gives way.
  it "keeps what was typed" do
    ld_rewritten("Pay the rent +home") do |inbox|
      inbox.should contain("Pay the rent +home")
      inbox.lines.count("Settled +home").should eq(1)
    end
  end
end

describe "a list being worked out (note 2897 unit 4)" do
  # Predicted: asked after each of the two home tasks, with how many are done.
  it "says how many items are done" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      ld_notes(notes)
      run = ld_run(notes, ld_file("  Move task to [[Today]]"))
      done = [] of Int32
      run.between = ->(n : Int32) { done << n; true }
      ld_work(db, run)
      done.should eq([1, 2])
    end
  end

  # Predicted: told to stop after the first task, the list makes nothing, and
  # its step is still to run.
  it "stops between two items and writes nothing" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox, today = ld_notes(notes)
      run = ld_run(notes, ld_file("  Move task to [[Today]]"))
      run.between = ->(_n : Int32) { false }
      there = {ld_body(notes, inbox), ld_body(notes, today)}
      held = ld_work(db, run)
      run.status.to_s.should eq("Paused")
      held.land(notes)
      {ld_body(notes, inbox), ld_body(notes, today)}.should eq(there)
    end
  end
end
