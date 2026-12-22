require "./spec_helper"

# Epic RECIPES 2, slice 2: `Set due of {t: task} to ...`, with priority and
# status, and `Clear due of {t: task}`, with priority (SPEC 4; note 2877).
# Each example says what was predicted.

private TS_DAY = Time.utc(2026, 12, 21)

private def ts_run(notes : Burl::Notes, steps : String) : Burl::Recipe::Run
  body = "Recipe: R\n#{steps}"
  recipe = notes.create(nil, "R", body: body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  Burl::Recipe.lint(body, "recipe", vocabulary, recipe.id).map(&.message).should be_empty
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  Burl::Recipe::Run.new(notes, plan, vocabulary, TS_DAY)
end

# Line `line` of a new note after verb `name` runs on it. `todo` is what a
# markdown checkbox says as a todo.txt line.
private def ts_set(name : String, line : String, value : String? = nil, todo : String? = nil) : String
  after = ""
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    id = notes.create(nil, "Inbox", format: todo ? "markdown" : "todotxt", body: line).id
    ts_verb(notes, name, id, line, value, todo)
    after = notes.find(id).not_nil!.body
  end
  after
end

private def ts_verb(notes : Burl::Notes, name : String, id : Int64, line : String, value : String?,
                    todo : String? = nil) : Nil
  task = (todo ? BurlRecipe::TaskSets.checkbox(id, line, todo, 0) : BurlRecipe::TaskSets.task(id, line)).not_nil!
  raw = {"t" => task.to_json_any, "_run_today" => JSON::Any.new("2026-12-21")} of String => JSON::Any
  raw["v"] = JSON::Any.new(value) if value
  Burl::Verbs.find(name).not_nil!.run(notes, Burl::Verbs::Args.new(JSON::Any.new(raw)))
end

describe "Set and Clear of a task's field" do
  # Predicted: one key is rewritten where it stands, or added at the end.
  it "sets and clears a due date" do
    ts_set("task.set_due", "Call Ana +home", "2026-12-24").should eq "Call Ana +home due:2026-12-24"
    ts_set("task.set_due", "Call due:2026-01-01 Ana", "2026-12-24").should eq "Call due:2026-12-24 Ana"
    ts_set("task.clear_due", "Call due:2026-01-01 Ana").should eq "Call Ana"
  end

  it "sets and clears a priority, in either case" do
    ts_set("task.set_priority", "Call Ana", "b").should eq "(B) Call Ana"
    ts_set("task.clear_priority", "(B) Call Ana").should eq "Call Ana"
  end

  # Predicted: as a tick does, the line gets both dates, and an open task
  # keeps its creation date. A task that repeats gets no next line.
  it "ticks a task and opens it again" do
    ts_set("task.set_status", "2026-12-01 Call Ana rec:1w", "done").should eq "x 2026-12-21 2026-12-01 Call Ana rec:1w"
    ts_set("task.set_status", "x 2026-12-20 2026-12-01 Call Ana", "open").should eq "2026-12-01 Call Ana"
  end

  # Predicted: the box, the bullet and its indent stay.
  it "works on a markdown checkbox" do
    ts_set("task.set_due", "- [ ] Call Ana", "2026-12-24", todo: "Call Ana")
      .should eq "- [ ] Call Ana due:2026-12-24"
    ts_set("task.set_due", "- [x] Call Ana", "2026-12-24", todo: "x Call Ana")
      .should eq "- [x] Call Ana due:2026-12-24"
    ts_set("task.set_status", "- [ ] 2026-12-01 Call Ana", "done", todo: "2026-12-01 Call Ana")
      .should eq "- [x] 2026-12-21 2026-12-01 Call Ana"
  end

  it "stops at a value the field does not take" do
    expect_raises(Burl::Verbs::Refused, "\"soon\" is no date; write one as 2026-12-31") { ts_set("task.set_due", "Call", "soon") }
    expect_raises(Burl::Verbs::Refused, "\"AB\" is no priority; it is one letter, A to Z") { ts_set("task.set_priority", "Call", "AB") }
    expect_raises(Burl::Verbs::Refused, "\"later\" is no status; a task is \"done\" or \"open\"") { ts_set("task.set_status", "Call", "later") }
  end

  # Predicted (note 2877): the rule `burl_task_edit` has. A list in no
  # order takes any priority.
  it "stops at a priority that would break a list in priority order" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      sorted = notes.create(nil, "Sorted", format: "todotxt", body: "(A) One\n(B) Two\nThree").id
      expect_raises(Burl::Verbs::Refused, "the tasks in Sorted are in priority order, and A on Three would break it") do
        ts_verb(notes, "task.set_priority", sorted, "Three", "A")
      end
      mixed = notes.create(nil, "Mixed", format: "todotxt", body: "(B) One\n(A) Two\nThree").id
      ts_verb(notes, "task.set_priority", mixed, "Three", "A")
      notes.find(mixed).not_nil!.body.should eq "(B) One\n(A) Two\n(A) Three"
    end
  end

  it "stops at a task that changed, and at an archived note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Inbox", format: "todotxt", body: "Call Ben").id
      expect_raises(Burl::Verbs::Refused, "Call Ana is no longer a task in Inbox") do
        ts_verb(notes, "task.set_due", id, "Call Ana", "2026-12-24")
      end
      Burl::Verbs.find("note.archive").not_nil!.run(notes, Burl::Verbs::Args.new(JSON.parse(%({"id":#{id}}))))
      expect_raises(Burl::Verbs::Refused, "Inbox is archived, so it is read-only") do
        ts_verb(notes, "task.set_due", id, "Call Ben", "2026-12-24")
      end
    end
  end

  # Predicted: every task of the list, in one write; preview writes nothing;
  # the lines keep their ids; undo gives the note back.
  it "sets a field on each task of a list, and is undone" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      before = "Call Ana\nBuy milk\nx Old"
      id = notes.create(nil, "Inbox", format: "todotxt", body: before).id
      ids = notes.blocks.of(id).map(&.stable_id)
      run = ts_run(notes, %(  Tasks of [[Inbox]] with status "open" as late\n  Set due of late to "{today}"))
      run.preview
      notes.find(id).not_nil!.body.should eq before
      run.run!
      run.records.compact_map(&.reason).should be_empty
      notes.find(id).not_nil!.body.should eq "Call Ana due:2026-12-21\nBuy milk due:2026-12-21\nx Old"
      notes.blocks.of(id).map(&.stable_id).should eq ids
      run.undo!
      notes.find(id).not_nil!.body.should eq before
    end
  end

  # Predicted: a due date is marked while you write when it is no date, and
  # an empty list changes nothing.
  it "marks text that is no date" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Inbox", format: "todotxt", body: "Call Ana")
      body = %(Recipe: R\n  Tasks of [[Inbox]] as late\n  Set due of late to "soon")
      recipe = notes.create(nil, "R", body: body, format: "recipe")
      Burl::Recipe.lint(body, "recipe", Burl::Recipe::Vocabulary.of(notes), recipe.id).size.should eq 1
      done = ts_run(notes, %(  Tasks of [[Inbox]] with status "done" as none\n  Set priority of none to "A"))
      done.run!
      done.records.compact_map(&.reason).should be_empty
    end
  end

  # Predicted: one row for each word, for one task and for a list.
  it "is offered as one Set and one Clear for a task, and for a list" do
    with_test_db do |db|
      vocabulary = Burl::Recipe::Vocabulary.of(Burl::Notes.new(db.db))
      {"Set", "Clear"}.each do |word|
        offers = Burl::Recipe::Complete.steps("#{word} due of", vocabulary).map(&.signature.pattern)
        offers.count(&.includes?("{t: task}")).should eq 1
        offers.count(&.includes?("{t: tasks}")).should eq 1
      end
    end
  end

  # Predicted: the second step finds the task by its line's id, though the
  # first changed its words.
  it "sets two fields of one task" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Inbox", format: "todotxt", body: "Call Ana").id
      steps = "  Tasks of [[Inbox]] as all\n  Decompose all as call and _\n  Set due of call to \"2026-12-24\"\n  Set priority of call to \"A\""
      run = ts_run(notes, steps)
      run.run!
      run.records.compact_map(&.reason).should be_empty
      notes.find(id).not_nil!.body.should eq "(A) Call Ana due:2026-12-24"
    end
  end
end
