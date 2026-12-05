require "./spec_helper"

# Plan 430 RL6: a scheduled recipe's `Skip if` and `Only if` lines are
# checked before its first step, against this notebook's notes. Each
# example says what was predicted.

private def cr_recipe(notes, title : String, body : String)
  notes.create(nil, title, body: body, format: "recipe")
end

private CR_BODY = "Recipe: r\n  Schedule: every day at 07:00\n  Only if [[Inbox]] has 1 open task\n  Archive [[Inbox]]"

describe "Burl::Recipe::Schedule.run_due with a condition" do
  # Predicted (AC 1, REVIEW 2149 item 4): Inbox has no open task, so the
  # on-time 07:00 occurrence is recorded as skipped with what was found,
  # in the past tense, and writes nothing. It is final: a task added at
  # 07:05 does not bring it back that day. The bar does not say missed.
  it "records an occurrence its condition skipped, once, with what it found" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      recipe = cr_recipe(notes, "Tidy", CR_BODY)
      inbox = notes.create(nil, "Inbox", body: "", format: "todotxt")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
      acceptance.accept!(recipe.id)
      log = Burl::Recipe::Schedule::TableRunLog.new(db.db)
      done = Burl::Recipe::Schedule.run_due(notes, acceptance, log, Time.utc(2099, 1, 5, 7, 1), "device-a")
      done.map { |d| {d.outcome, d.written, d.reason} }.should eq([{"skipped", 0, "Inbox had 0 open tasks, not 1"}])
      notes.find(inbox.id).not_nil!.archived?.should be_false
      notes.set_body(inbox.id, "call the bank")
      Burl::Recipe::Schedule.run_due(notes, acceptance, log, Time.utc(2099, 1, 5, 7, 5), "device-a").should be_empty
      rows = Burl::Recipe::Schedule.history(log, recipe.stable_id, "device-a")
      rows.map { |r| {r.outcome, r.note} }.should eq([{"skipped", "Inbox had 0 open tasks, not 1"}])
      Burl::Recipe::Schedule.history_notes(rows).should eq(["Mon 5 Jan: skipped at 07:00 because Inbox had 0 open tasks, not 1. Not run again that day."])
      rule = Burl::Recipe::Schedule::Rule.parse("every day at 07:00").not_nil!
      Burl::Recipe::Schedule.status(rule, log, recipe.stable_id, "device-a", Time.utc(2099, 1, 5, 7, 6)).should start_with("skipped 07:00")
    end
  end

  # Predicted (AC 2): with one open task the occurrence runs and archives
  # the inbox.
  it "runs an occurrence whose condition is true" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      recipe = cr_recipe(notes, "Tidy", CR_BODY)
      inbox = notes.create(nil, "Inbox", body: "call the bank", format: "todotxt")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
      acceptance.accept!(recipe.id)
      log = Burl::Recipe::Schedule::TableRunLog.new(db.db)
      Burl::Recipe::Schedule.run_due(notes, acceptance, log, Time.utc(2099, 1, 5, 7, 1), "device-a").map(&.outcome).should eq(["ran"])
      notes.find(inbox.id).not_nil!.archived?.should be_true
    end
  end

  # Predicted: `Only if missed` runs only a late occurrence; the
  # scheduler's lateness is what `missed` reads.
  it "runs an Only if missed recipe late, and skips it on time" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      recipe = cr_recipe(notes, "Catch up", "Recipe: r\n  Schedule: every day at 07:00\n  Only if missed\n  Archive [[Inbox]]")
      inbox = notes.create(nil, "Inbox")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
      acceptance.accept!(recipe.id)
      log = Burl::Recipe::Schedule::TableRunLog.new(db.db)
      Burl::Recipe::Schedule.run_due(notes, acceptance, log, Time.utc(2099, 1, 5, 7, 1), "device-a").map { |d| {d.outcome, d.reason} }.should eq([{"skipped", "this run was on time"}])
      Burl::Recipe::Schedule.run_due(notes, acceptance, log, Time.utc(2099, 1, 6, 9, 0), "device-a").map(&.outcome).should eq(["ran"])
      notes.find(inbox.id).not_nil!.archived?.should be_true
    end
  end
end

describe "Burl::Recipe::Run::VerbsHost's condition lookups" do
  # Predicted: open and done tasks are counted as the task lists count
  # them, in todo.txt and in markdown; a plain note has no tasks; the
  # children are counted.
  it "counts tasks and children, and reads a note's text" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      todo = notes.create(nil, "Todo", body: "a\nx 2099-01-01 b\nc", format: "todotxt")
      md = notes.create(nil, "Md", body: "- [ ] one\n- [x] two", format: "markdown")
      plain = notes.create(nil, "Plain", body: "- [ ] not a task", format: "plain")
      notes.create(todo.id, "Child")
      host = Burl::Recipe::Run::VerbsHost.new(notes, Burl::Recipe::Vocabulary.of(notes))
      host.task_counts(todo.id).should eq({2, 1})
      host.task_counts(md.id).should eq({1, 1})
      host.task_counts(plain.id).should be_nil
      host.child_count(todo.id).should eq 1
      host.note_text(md.id).should eq({"markdown", "- [ ] one\n- [x] two"})
      host.note_text(999_999_i64).should be_nil
    end
  end
end
