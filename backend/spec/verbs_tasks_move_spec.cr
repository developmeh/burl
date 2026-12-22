require "./spec_helper"

# Plan 430 RL5: tasks.move, `Move {t: tasks} to {n: note}`, as a set
# step runs it for one task (`_item`), and the host's reading of a todo.txt
# note's tasks. Each example's prediction is written beside it.

private def tm_verb : Burl::Verbs::VerbForward
  Burl::Verbs.find("tasks.move").not_nil!
end

private def tm_task(notes : Burl::Notes, note : Int64, line : Int32) : BurlRecipe::Task
  raw = notes.find(note).not_nil!.body.split('\n')[line]
  BurlRecipe::TaskSets.task(note, raw).not_nil!
end

private def tm_args(task : BurlRecipe::Task, to : Int64) : Burl::Verbs::Args
  Burl::Verbs::Args.new(JSON::Any.new({"_item" => task.to_json_any, "n" => JSON::Any.new(to)} of String => JSON::Any))
end

private def tm_host(notes : Burl::Notes) : Burl::Recipe::Run::VerbsHost
  Burl::Recipe::Run::VerbsHost.new(notes, Burl::Recipe::Vocabulary.of(notes))
end

describe "tasks.move (plan 430, RL5)" do
  it "is a verb with the pattern Paul picked, and no MCP tool" do
    spec = tm_verb.verb_spec
    spec.pattern.should eq("Move {t: tasks} to {n: note}")
    spec.mcp.should be_false
    spec.writes.should be_true
  end

  # Predicted: Call plumber and the line under it leave Inbox, in order,
  # and are appended to Today after its own line; the undo puts both
  # notes back as they were.
  it "moves one task with the lines indented under it to the end of the note, and undoes it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", format: "todotxt",
        body: "Buy stamps +home\n(A) Call plumber +home\n  ask about the boiler\nRead a book +fun")
      today = notes.create(nil, "Today", format: "todotxt", body: "Walk +health")
      task = tm_task(notes, inbox.id, 1)
      preview = tm_verb.preview(notes, tm_args(task, today.id))
      preview.changes.map(&.note_id).should eq([inbox.id, today.id])
      done = tm_verb.run(notes, tm_args(task, today.id))
      notes.find(inbox.id).not_nil!.body.should eq("Buy stamps +home\nRead a book +fun")
      notes.find(today.id).not_nil!.body.should eq("Walk +health\n(A) Call plumber +home\n  ask about the boiler")
      tm_verb.undo(notes, done.undo)
      notes.find(inbox.id).not_nil!.body.should eq("Buy stamps +home\n(A) Call plumber +home\n  ask about the boiler\nRead a book +fun")
      notes.find(today.id).not_nil!.body.should eq("Walk +health")
    end
  end

  # Predicted (ruling 8): Today has the same task, done and dated, so
  # the preview is empty and says it is already there.
  it "leaves a task the target already has, done or dated aside" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", format: "todotxt", body: "Call plumber +home")
      today = notes.create(nil, "Today", format: "todotxt", body: "x 2026-12-04 Call plumber +home")
      preview = tm_verb.preview(notes, tm_args(tm_task(notes, inbox.id, 0), today.id))
      preview.changes.should be_empty
      preview.kept.should eq(["Call plumber +home: already in Today"])
    end
  end

  # Predicted: the task's line was edited after it was read, so the
  # move is refused with REVIEW 2150 item 4's sentence.
  it "refuses a task whose line changed after it was read" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", format: "todotxt", body: "Call plumber +home")
      today = notes.create(nil, "Today", format: "todotxt", body: "")
      task = tm_task(notes, inbox.id, 0)
      notes.set_body(inbox.id, "Call the plumber +home")
      expect_raises(Burl::Verbs::Refused, "Call plumber +home changed in Inbox while the run was going") do
        tm_verb.preview(notes, tm_args(task, today.id))
      end
    end
  end

  it "refuses a target that is not a todo.txt note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", format: "todotxt", body: "Call plumber +home")
      page = notes.create(nil, "Page", format: "markdown", body: "")
      expect_raises(Burl::Verbs::Refused, "Page is not a todo.txt note") do
        tm_verb.preview(notes, tm_args(tm_task(notes, inbox.id, 0), page.id))
      end
    end
  end
end

describe "VerbsHost#collection (plan 430, RL5)" do
  # Predicted: every task line, done and nested ones too, with its depth.
  it "reads a todo.txt note's tasks" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", format: "todotxt", body: "Buy stamps +home\n  sub\n\nx 2026-12-01 Old")
      tasks = tm_host(notes).collection(inbox.id, BurlRecipe::Kind::Tasks).as(BurlRecipe::Tasks)
      tasks.item_labels.should eq(["Buy stamps +home", "sub", "Old"])
      tasks.items.map(&.depth).should eq([0, 2, 0])
      tasks.items.map(&.done).should eq([false, false, true])
    end
  end

  it "refuses a note of another format" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      page = notes.create(nil, "Page", format: "plain", body: "- [ ] a")
      expect_raises(Burl::Verbs::Refused, "Page is not a todo.txt or markdown note, so it has no tasks to read") do
        tm_host(notes).collection(page.id, BurlRecipe::Kind::Tasks)
      end
    end
  end
end
