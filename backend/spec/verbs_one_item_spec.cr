require "./spec_helper"

# Plan 430, RL8 unit 4a: the one-item built-ins a verb's clause for one
# item uses (Paul, REVIEW 2468 item 5: "As written above"):
#
#     Move {t: task} to {n: note}
#     Add a row to {n: note} from {t: task}
#
# Each does for one task what `Move {t: tasks}` and `Add rows to ... from
# {t: tasks}` do for each task of a list, with the same preview and undo.
# Each example's prediction is written beside it.

private def oi_verb(name : String) : Burl::Verbs::VerbForward
  Burl::Verbs.find(name).not_nil!
end

private def oi_task(notes : Burl::Notes, note : Int64, line : Int32) : BurlRecipe::Task
  BurlRecipe::TaskSets.task(note, notes.find(note).not_nil!.body.split('\n')[line]).not_nil!
end

private def oi_args(task : BurlRecipe::Task, to : Int64, day = "2026-12-19") : Burl::Verbs::Args
  Burl::Verbs::Args.new(JSON::Any.new({"t" => task.to_json_any, "n" => JSON::Any.new(to),
                                       "_run_today" => JSON::Any.new(day)} of String => JSON::Any))
end

# Form A's File, written in the recipe's own note: each clause for one
# task moves it and logs it, with burl's one-item steps.
private OI_RECIPE = "Recipe: File the new tasks\n" \
                    "  Open tasks of [[Inbox]] as new\n" \
                    "  File new into [[Today]]\n\n" \
                    "Verb: File {task: task} into {dest: note}\n" \
                    "  Doc: Moves one task and logs it in Filed.\n" \
                    "  task: the task\n" \
                    "  dest: where it goes\n" \
                    "  Move task to dest\n" \
                    "  Add a row to [[Filed]] from task\n\n" \
                    "Verb: File {items: tasks} into {dest: note}\n" \
                    "  Doc: Files the first, then the rest.\n" \
                    "  items: the tasks\n" \
                    "  dest: where they go\n" \
                    "  Decompose items as task and others\n" \
                    "  File task into dest\n" \
                    "  File others into dest\n\n" \
                    "Verb: File {items: no tasks} into {dest: note}\n" \
                    "  Doc: Nothing is left.\n" \
                    "  items: the tasks\n" \
                    "  dest: where they go"

describe "the one-item built-ins (plan 430, RL8 unit 4a)" do
  it "names them with the words Paul approved, as recipe steps and no MCP tools" do
    move = oi_verb("tasks.move_one").verb_spec
    move.pattern.should eq("Move {t: task} to {n: note}")
    move.mcp.should be_false
    row = oi_verb("rows.add_one").verb_spec
    row.pattern.should eq("Add a row to {n: note} from {t: task}")
    row.mcp.should be_false
  end

  # Predicted: Call plumber and the line under it leave Inbox and are
  # appended to Today; the preview names both notes, and the undo puts
  # both back as they were.
  it "moves one task with the lines indented under it, and undoes it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", format: "todotxt",
        body: "Buy stamps +home\nCall plumber +home\n  ask about the boiler")
      today = notes.create(nil, "Today", format: "todotxt", body: "Walk +health")
      move = oi_verb("tasks.move_one")
      args = oi_args(oi_task(notes, inbox.id, 1), today.id)
      move.preview(notes, args).changes.map(&.note_id).should eq([inbox.id, today.id])
      done = move.run(notes, args)
      notes.find(inbox.id).not_nil!.body.should eq("Buy stamps +home")
      notes.find(today.id).not_nil!.body.should eq("Walk +health\nCall plumber +home\n  ask about the boiler")
      move.undo(notes, done.undo)
      notes.find(inbox.id).not_nil!.body.should eq("Buy stamps +home\nCall plumber +home\n  ask about the boiler")
      notes.find(today.id).not_nil!.body.should eq("Walk +health")
    end
  end

  # Predicted: Today has the task already, so nothing would change.
  it "leaves a task the target already has" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", format: "todotxt", body: "Call plumber +home")
      today = notes.create(nil, "Today", format: "todotxt", body: "x 2026-12-04 Call plumber +home")
      preview = oi_verb("tasks.move_one").preview(notes, oi_args(oi_task(notes, inbox.id, 0), today.id))
      preview.changes.should be_empty
      preview.kept.should eq(["Call plumber +home: already in Today"])
    end
  end

  # Predicted: the task's line was edited after it was read, so the move
  # is refused with REVIEW 2150 item 4's sentence, as the list form's is,
  # and neither note changes.
  it "refuses a task whose line changed after it was read" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", format: "todotxt", body: "Call plumber +home")
      today = notes.create(nil, "Today", format: "todotxt", body: "Walk +health")
      task = oi_task(notes, inbox.id, 0)
      notes.set_body(inbox.id, "Call the plumber +home")
      expect_raises(Burl::Verbs::Refused, "Call plumber +home changed in Inbox while the run was going") do
        oi_verb("tasks.move_one").run(notes, oi_args(task, today.id))
      end
      notes.find(inbox.id).not_nil!.body.should eq("Call the plumber +home")
      notes.find(today.id).not_nil!.body.should eq("Walk +health")
    end
  end

  # Predicted: one row, the task's text then the run's day, and the undo
  # takes it out.
  it "adds one row for a task, and undoes it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", format: "todotxt", body: "Call plumber +home")
      filed = notes.create(nil, "Filed", format: "markdown", body: "| Task | Date |\n| --- | --- |")
      row = oi_verb("rows.add_one")
      done = row.run(notes, oi_args(oi_task(notes, inbox.id, 0), filed.id))
      notes.find(filed.id).not_nil!.body.should eq("| Task | Date |\n| --- | --- |\n| Call plumber +home | 2026-12-19 |")
      row.undo(notes, done.undo)
      notes.find(filed.id).not_nil!.body.should eq("| Task | Date |\n| --- | --- |")
    end
  end

  # SLICE RL8 AC 1, with burl's own steps: three tasks moved into Today
  # in order, and three rows added to Filed in order.
  it "files three tasks with form A's File, written with the one-item steps" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", format: "todotxt", body: "Buy stamps +home\nCall plumber +home\nRead a book +fun")
      today = notes.create(nil, "Today", format: "todotxt", body: "Walk +health")
      filed = notes.create(nil, "Filed", format: "markdown", body: "| Task | Date |\n| --- | --- |")
      recipe = notes.create(nil, "File the new tasks", body: OI_RECIPE, format: "recipe")
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      Burl::Recipe.lint(OI_RECIPE, "recipe", vocabulary, recipe.id).should be_empty
      steps = Burl::Recipe::Run.plan(OI_RECIPE, "recipe", vocabulary, recipe.id)
      run = Burl::Recipe::Run.new(notes, steps.as(Array(Burl::Recipe::Run::Step)), vocabulary, Time.utc(2026, 12, 19))
      run.run!
      run.status.done?.should be_true
      notes.find(inbox.id).not_nil!.body.should eq("")
      notes.find(today.id).not_nil!.body.should eq("Walk +health\nBuy stamps +home\nCall plumber +home\nRead a book +fun")
      notes.find(filed.id).not_nil!.body.split('\n')[2..].should eq(["| Buy stamps +home | 2026-12-19 |",
                                                                     "| Call plumber +home | 2026-12-19 |",
                                                                     "| Read a book +fun | 2026-12-19 |"])
    end
  end

  # Frame rl8-15 in run mode (RL8 unit 3b2): the Inbox's 37th task is
  # rewritten while the run is going, just before its move, as a write
  # landing mid-run would be. This host is the spec's own, not a product
  # hook (burl-coordinator, 2026-12-19); the render scenario reaches the
  # same failure by stepping, with an `external-sql:` step between.
  #
  # Predicted: the move refuses at task 37 with its own words, the call
  # keeps nothing (36 moves and 36 rows read not kept), Today and Filed are
  # as they were, and the 37th is the item the panel names, counted by the
  # calls on the rest down to the failure. The rewrite itself is inside
  # the call's one write window, so it is taken back with the rest and
  # the Inbox reads as before.
  it "refuses at task 37 when its line changed mid-run, and keeps none of the call" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      body = (1..40).map { |k| k == 37 ? "Pay the rent +home" : "Task #{k} +home" }.join('\n')
      inbox = notes.create(nil, "Inbox", format: "todotxt", body: body)
      today = notes.create(nil, "Today", format: "todotxt", body: "Walk +health")
      filed = notes.create(nil, "Filed", format: "markdown", body: "| Task | Date |\n| --- | --- |")
      recipe = notes.create(nil, "File the new tasks", body: OI_RECIPE, format: "recipe")
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      steps = Burl::Recipe::Run.plan(OI_RECIPE, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
      host = OiChangingHost.new(notes, vocabulary, inbox.id, 37)
      run = BurlRecipe::Run.new(host, steps, Time.utc(2026, 12, 19))
      run.run!
      run.status.failed?.should be_true
      call = run.records[1]
      call.leaves.find(&.outcome.failed?).not_nil!.reason
        .should eq("Pay the rent +home changed in Inbox while the run was going")
      call.leaves.count(&.outcome.not_kept?).should eq(72)
      run.wrote?.should be_false
      notes.find(today.id).not_nil!.body.should eq("Walk +health")
      notes.find(filed.id).not_nil!.body.should eq("| Task | Date |\n| --- | --- |")
      notes.find(inbox.id).not_nil!.body.should eq(body)
      at = 1
      current = call
      while (child = current.children.find(&.outcome.failed?)) && child.step.rest
        at += 1
        current = child
      end
      at.should eq(37)
    end
  end
end

# The host a run asks, which rewrites the Inbox's "Pay the rent" line just
# before the `at`th one-item move: what another writer landing mid-run
# would do. Spec-local (see the example above).
private class OiChangingHost < Burl::Recipe::Run::VerbsHost
  @moves = 0

  def initialize(notes : Burl::Notes, vocabulary : Burl::Recipe::Vocabulary, @inbox : Int64, @at : Int32)
    super(notes, vocabulary)
  end

  def run(verb : String, args : JSON::Any) : BurlRecipe::Done
    if verb == "tasks.move_one" && (@moves += 1) == @at
      lines = notes.find(@inbox).not_nil!.body.split('\n')
      index = lines.index!(&.starts_with?("Pay the rent"))
      lines[index] = "Pay the rent +home due:2026-12-31"
      notes.set_body(@inbox, lines.join('\n'))
    end
    super
  end
end
