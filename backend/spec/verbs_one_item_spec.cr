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
                    "  Tasks of [[Inbox]] with status \"open\" as new\n" \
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
      # Written past the run's steps, so what they left is written first.
      notes.pages.try(&.land)
      lines = notes.find(@inbox).not_nil!.body.split('\n')
      index = lines.index!(&.starts_with?("Pay the rent"))
      lines[index] = "Pay the rent +home due:2026-12-31"
      notes.set_body(@inbox, lines.join('\n'))
    end
    super
  end
end

# Plan 430, RL8 unit 4b1: Make note's step for one row, and burl's own verb
# text (`BurlRecipe::Stdlib`), which runs a recipe's list steps.
describe "burl's own list steps (plan 430, RL8 unit 4b1)" do
  # burl-coordinator, 2026-12-19: the completer never offers a verb recipes
  # refuse. Predicted: typing "Move" offers burl's own Move once, after the
  # built-ins and not among this notebook's verbs, and neither tasks.move
  # nor rows.add; typing "Make" offers no list form of Make note. Since RL8
  # unit 4b2 "Move" offers burl's own Move open tasks of too, after Move by
  # name.
  it "offers burl's own Move among the built-ins in the completer, and no verb recipes refuse" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      sigs = Burl::Recipe::Complete.steps("Move", vocabulary).map(&.signature)
      # Move under takes notes, and stands after the steps that move tasks.
      # Delete of a list of notes answers last, by its Doc line: it moves each to Deleted.
      sigs.select(&.burl_own?).map(&.note_id).should eq([BurlRecipe::Stdlib::MOVE, BurlRecipe::Stdlib::MOVE_OPEN, BurlRecipe::Stdlib::MOVE_FROM,
                                                         BurlRecipe::Stdlib::MOVE_UNDER, BurlRecipe::Stdlib::DELETES[BurlRecipe::Kind::Notes]])
      sigs.find(&.burl_own?).not_nil!.note_id.should eq(BurlRecipe::Stdlib::MOVE)
      sigs.index(&.burl_own?).not_nil!.should be > sigs.rindex(&.origin.built_in?).not_nil!
      sigs.none? { |s| s.name == "tasks.move" || s.name == "rows.add" }.should be_true
      # Move may match "make" too, its letters in order (`rank`), as any verb may.
      Burl::Recipe::Complete.steps("Make", vocabulary).map(&.signature).none?(&.note_id.== BurlRecipe::Stdlib::MAKE_NOTE).should be_true
    end
  end

  # Predicted: one note, titled from the row's name, with the row's due in
  # the template's {due}, and {title} filled with the new title.
  it "makes one note for a row, its fields filling the title and the template" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      people = notes.create(nil, "People")
      person = notes.create(nil, "Person", body: "# {title}\n\nDue: {due}")
      args = Burl::Verbs::Args.new(JSON.parse({"title" => "{name}", "parent" => people.id, "template" => person.id,
                                               "row" => {"name" => "Ana", "due" => "2026-12-01"},
                                               "_run_today" => "2026-12-19"}.to_json))
      Burl::Verbs.find("note.from_template_one").not_nil!.run(notes, args)
      made = notes.children(people.id)
      made.map(&.title).should eq(["Ana"])
      made[0].body.should eq("# Ana\n\nDue: 2026-12-01")
    end
  end

  # RL4's recipe, unchanged. Predicted: it runs burl's own Make note clause
  # for a list, which makes one note per row of the table under the step,
  # Ben's {today} cell being the run's day.
  it "runs a recipe's Make note with a table through burl's own clause, a note per row" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      people = notes.create(nil, "People")
      notes.create(nil, "Person", body: "# {title}\n\nDue: {due}")
      body = "Recipe: Add the team\n" \
             "  Make note \"{name}\" under [[People]] from template [[Person]] with:\n" \
             "    | name | due        |\n" \
             "    | Ana  | 2026-12-01 |\n" \
             "    | Ben  | {today}    |"
      recipe = notes.create(nil, "Add the team", body: body, format: "recipe")
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      Burl::Recipe.lint(body, "recipe", vocabulary, recipe.id).reject(&.info).should be_empty
      steps = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
      steps[0].verb_note.should eq(BurlRecipe::Stdlib::MAKE_NOTE)
      run = Burl::Recipe::Run.new(notes, steps, vocabulary, Time.utc(2026, 12, 19))
      run.run!
      # The failed step's own words, when it fails, so a red run says why.
      failed = run.records.flat_map(&.leaves).find(&.outcome.failed?)
      {run.status.to_s, failed.try(&.reason)}.should eq({"Done", nil})
      made = notes.children(people.id)
      made.map(&.title).should eq(["Ana", "Ben"])
      made.map(&.body).should eq(["# Ana\n\nDue: 2026-12-01", "# Ben\n\nDue: 2026-12-19"])
    end
  end

  # burl-coordinator, 2026-12-19: a reserved id never reaches anything that
  # persists. Predicted: a recipe's Move runs through burl's own Move (id
  # -1001), and still no note has an id below zero, no write's record of what
  # it wrote names one, acceptance reaches none, and the run's record names
  # none, while listing each task it moved as its items, as RL5 did.
  it "keeps burl's own verbs' ids out of everything that persists" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Inbox", format: "todotxt", body: "Buy stamps +home\nCall plumber +home")
      today = notes.create(nil, "Today", format: "todotxt", body: "Walk +health")
      body = "Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as new\n  Move new to [[Today]]"
      recipe = notes.create(nil, "R", body: body, format: "recipe")
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      steps = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
      steps[1].verb_note.should eq(BurlRecipe::Stdlib::MOVE)
      run = Burl::Recipe::Run.new(notes, steps, vocabulary, Time.utc(2026, 12, 19))
      run.run!
      run.status.done?.should be_true
      notes.find(today.id).not_nil!.body.should eq("Walk +health\nBuy stamps +home\nCall plumber +home")
      db.db.scalar("SELECT count(*) FROM notes WHERE id < 0").as(Int64).should eq(0)
      dones = run.records.flat_map(&.leaves).flat_map(&.dones)
      dones.size.should eq(2)
      dones.each do |done|
        done.note.should be > 0
        done.wrote.keys.all?(&.> 0).should be_true
      end
      Burl::Recipe::Acceptance.new(db.db, notes).reach_report(recipe.id).map(&.[0]).none?(&.< 0).should be_true
      detail = JSON.parse(Burl::Recipe::Schedule.detail(run, 2, nil, notes))
      detail["items"].as_a.map(&.as_s).should eq(["Buy stamps +home", "Call plumber +home"])
      detail.to_json.includes?("-100").should be_false
    end
  end
end

# Plan 430, RL8 unit 4b2: a recipe's `Move open tasks of` is burl's own verb
# text (`BurlRecipe::Stdlib::MOVE_OPEN`), which reads the tasks and calls
# Move; task.move stays for the MCP tool.
describe "burl's own Move open tasks of (plan 430, RL8 unit 4b2)" do
  # Predicted: typing "Move open" offers burl's own Move open tasks of once,
  # after the built-ins, and task.move not at all. Since the rest of RL8
  # unit 6 it also offers burl's own Move tasks from: "move" and "open" are
  # both in its Doc line, "Moves every task, open and done" (rank 3).
  # Move under has the letters of "move open" in order in its form (rank 2).
  it "offers burl's own Move open tasks of in the completer, not task.move" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      sigs = Burl::Recipe::Complete.steps("Move open", vocabulary).map(&.signature)
      sigs.select(&.burl_own?).map(&.note_id).should eq([BurlRecipe::Stdlib::MOVE_OPEN, BurlRecipe::Stdlib::MOVE_UNDER, BurlRecipe::Stdlib::MOVE_FROM])
      sigs.none?(&.name.== "task.move").should be_true
      sigs.find(&.burl_own?).not_nil!.label.should eq("Move open tasks of")
    end
  end

  # Predicted (RL8 unit 6, burl-coordinator 2026-12-21): burl's own Move
  # tasks from, with and without matching, is one row, a family as Make
  # note's five are, showing the form the typed words match: the one
  # without matching when both do, the one with it when only it does.
  it "offers Move tasks from as one row, showing the form the words match" do
    with_test_db do |db|
      vocabulary = Burl::Recipe::Vocabulary.of(Burl::Notes.new(db.db))
      family = ->(q : String) do
        Burl::Recipe::Complete.steps(q, vocabulary).map(&.signature)
          .select { |s| {BurlRecipe::Stdlib::MOVE_FROM, BurlRecipe::Stdlib::MOVE_MATCHING}.includes?(s.note_id) }
          .map(&.pattern)
      end
      family.call("Move tasks").should eq(["Move tasks from {from: note} to {to: note}"])
      family.call("Move tasks from matching").should eq(["Move tasks from {from: note} matching {q: text} to {to: note}"])
      family.call("Arch").should eq(["Move tasks from {from: note} matching {q: text} to {to: note}"])
      family.call("Frob").should be_empty
    end
  end

  # Predicted: the recipe's words run burl's own steps: the open +home task
  # moves with the line indented under it to the end of Today; the +garden
  # task and the done +home task stay. No note, write or acceptance carries
  # its id below zero.
  it "moves a project's open tasks, each with the lines under it, through burl's own steps" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", format: "todotxt",
        body: "Buy stamps +home\n  ask for the big ones\nWater plants +garden\nx 2026-12-19 Call plumber +home")
      today = notes.create(nil, "Today", format: "todotxt", body: "Walk +health")
      body = "Recipe: R\n  Move open tasks of \"home\" from [[Inbox]] to [[Today]]"
      recipe = notes.create(nil, "R", body: body, format: "recipe")
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      Burl::Recipe.lint(body, "recipe", vocabulary, recipe.id).reject(&.info).should be_empty
      steps = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
      steps[0].verb_note.should eq(BurlRecipe::Stdlib::MOVE_OPEN)
      run = Burl::Recipe::Run.new(notes, steps, vocabulary, Time.utc(2026, 12, 20))
      run.run!
      failed = run.records.flat_map(&.leaves).find(&.outcome.failed?)
      {run.status.to_s, failed.try(&.reason)}.should eq({"Done", nil})
      notes.find(today.id).not_nil!.body.should eq("Walk +health\nBuy stamps +home\n  ask for the big ones")
      notes.find(inbox.id).not_nil!.body.should eq("Water plants +garden\nx 2026-12-19 Call plumber +home")
      db.db.scalar("SELECT count(*) FROM notes WHERE id < 0").as(Int64).should eq(0)
      run.records.flat_map(&.leaves).flat_map(&.dones).each do |done|
        done.note.should be > 0
        done.wrote.keys.all?(&.> 0).should be_true
      end
      Burl::Recipe::Acceptance.new(db.db, notes).reach_report(recipe.id).map(&.[0]).none?(&.< 0).should be_true
    end
  end

  # Paul, REVIEW 2749 Q1 and Q2 (all as recommended): what changed from
  # task.move's own plan when the restated text runs Move one task at a
  # time. Q2's two refusals come back in a later unit that lets verb text
  # refuse.

  # (a) Predicted: a task whose text the target already has stays in the
  # source, as Move one leaves it ("already in Today"); the other moves.
  it "leaves a task the target already has where it is (REVIEW 2749, (a))" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", format: "todotxt", body: "Buy stamps +home\nCall plumber +home")
      today = notes.create(nil, "Today", format: "todotxt", body: "Walk +health\nBuy stamps +home")
      run = own_open_run(notes, "Move open tasks of \"home\" from [[Inbox]] to [[Today]]")
      run.records[0].outcome.written?.should be_true
      notes.find(today.id).not_nil!.body.should eq("Walk +health\nBuy stamps +home\nCall plumber +home")
      notes.find(inbox.id).not_nil!.body.should eq("Buy stamps +home")
    end
  end

  # (d) Predicted: a task's lines stop at a blank line, as Move one's do:
  # the indented line after the blank stays in the source.
  it "stops a task's lines at a blank line (REVIEW 2749, (d))" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", format: "todotxt",
        body: "Buy stamps +home\n  the big ones\n\n  ask at the counter\nFile taxes +work")
      today = notes.create(nil, "Today", format: "todotxt", body: "Walk +health")
      own_open_run(notes, "Move open tasks of \"home\" from [[Inbox]] to [[Today]]")
      notes.find(today.id).not_nil!.body.should eq("Walk +health\nBuy stamps +home\n  the big ones")
      notes.find(inbox.id).not_nil!.body.should eq("\n  ask at the counter\nFile taxes +work")
    end
  end

  # (b) Predicted: the same note as source and target moves nothing and is
  # already done, not refused.
  it "moves nothing, already done, from a note to itself (REVIEW 2749, (b))" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", format: "todotxt", body: "Buy stamps +home")
      run = own_open_run(notes, "Move open tasks of \"home\" from [[Inbox]] to [[Inbox]]")
      run.records[0].outcome.already_done?.should be_true
      notes.find(inbox.id).not_nil!.body.should eq("Buy stamps +home")
    end
  end

  # (c) Predicted: a target that is no todo.txt note runs nothing when no
  # task matches, so nothing refuses; with a task to move, Move refuses it
  # with its own reason and writes nothing (the control).
  it "runs nothing on a bad target when nothing matches, and refuses when something does (REVIEW 2749, (c))" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", format: "todotxt", body: "File taxes +work")
      notes.create(nil, "Journal", format: "markdown", body: "")
      run = own_open_run(notes, "Move open tasks of \"home\" from [[Inbox]] to [[Journal]]")
      run.records[0].outcome.already_done?.should be_true
      notes.find(inbox.id).not_nil!.body.should eq("File taxes +work")
      failed = own_open_run(notes, "Move open tasks of \"work\" from [[Inbox]] to [[Journal]]", "R2")
      failed.status.failed?.should be_true
      failed.records[0].reason.should eq("Journal is not a todo.txt note")
      notes.find(inbox.id).not_nil!.body.should eq("File taxes +work")
    end
  end
end

# Runs a one-step recipe, in a recipe note titled `title`, through the
# backend's own run, and gives the run back as it ended.
private def own_open_run(notes : Burl::Notes, step : String, title = "R") : Burl::Recipe::Run
  body = "Recipe: #{title}\n  #{step}"
  recipe = notes.create(nil, title, body: body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  steps = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  run = Burl::Recipe::Run.new(notes, steps, vocabulary, Time.utc(2026, 12, 20))
  run.run!
  run
end
