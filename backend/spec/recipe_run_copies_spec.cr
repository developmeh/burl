require "./spec_helper"

# A list runs its step once for each item (note 2897 unit 8). What one run of
# it copies of a note must not grow with the list: the note's lines, and the
# lines handed back to be kept. Timing showed run to done double at 2,000
# tasks; these count the copies instead of timing. Every `copies_` and
# `Copies` name is this file's own.
module Burl
  class Verbs::Pages
    class_property copies_taken = 0
    class_property copies_given = 0

    def lines(id : Int64) : Array(Line)
      found = previous_def
      Burl::Verbs::Pages.copies_taken += found.size
      found
    end

    def write(note : Int64, books : Array({Int64, Array(Line), Array(Line)})) : Done
      Burl::Verbs::Pages.copies_given += books.sum { |_, _, after| after.size }
      previous_def
    end
  end
end

private COPIES_DAY = Time.utc(2026, 12, 22)

private COPIES_OWN = "Recipe: R\n  Tasks of [[Inbox]] with project \"home\" as home\n  Move home to [[Today]]"

private COPIES_PERSONS = "Recipe: R\n" \
                         "  Tasks of [[Inbox]] with project \"home\" as home\n" \
                         "  File home\n\n" \
                         "Verb: File {task: task}\n  Doc: Files one task.\n  task: the task\n" \
                         "  Move task to [[Today]]\n  Add a row to [[Filed]] from task\n\n" \
                         "Verb: File {items: tasks}\n  Doc: Files each.\n  items: the tasks\n" \
                         "  Decompose items as task and others\n  File task\n  File others\n\n" \
                         "Verb: File {items: no tasks}\n  Doc: Nothing is left.\n  items: the tasks"

# The lines copied by a run of `body` over `count` tasks.
private def copies_of_a_run(count : Int32, body : String) : {Int32, Int32}
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    tasks = (1..count).join('\n') { |i| "Task #{i} +home" }
    notes.create(nil, "Inbox", format: "todotxt", body: tasks)
    notes.create(nil, "Today", format: "todotxt", body: "Walk +health")
    notes.create(nil, "Filed", format: "markdown", body: "| Task | Date |\n| --- | --- |")
    recipe = notes.create(nil, "R", body: body, format: "recipe")
    vocabulary = Burl::Recipe::Vocabulary.of(notes)
    steps = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id)
    raise "did not plan: #{steps}" if steps.is_a?(String)
    run = Burl::Recipe::Run.new(notes, steps, vocabulary, COPIES_DAY)
    Burl::Verbs::Pages.copies_taken = 0
    Burl::Verbs::Pages.copies_given = 0
    run.run!
    run.status.to_s.should eq("Done")
    {Burl::Verbs::Pages.copies_taken, Burl::Verbs::Pages.copies_given}
  end
end

describe "a run of a list copies no note once a task" do
  # Predicted: no line is copied out or handed back, at 10 tasks or at 40.
  {"burl's": COPIES_OWN, "a person's": COPIES_PERSONS}.each do |whose, body|
    it "with #{whose} verb" do
      copies_of_a_run(10, body).should eq({0, 0})
      copies_of_a_run(40, body).should eq({0, 0})
    end
  end
end

private record CopiesCase, inbox : String, today : String, line : String

# What `verb` leaves in both notes, or why it would not run, and what an undo
# then leaves: by itself, or inside a list's pages.
private def copies_run(each : CopiesCase, verb : String, to_format : String, paged : Bool) : Array(String)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    inbox = notes.create(nil, "Inbox", format: "todotxt", body: each.inbox)
    to = notes.create(nil, "Today", format: to_format, body: each.today)
    task = BurlRecipe::TaskSets.task(inbox.id, each.line).not_nil!
    args = Burl::Verbs::Args.new(JSON.parse({"n" => to.id, "t" => task.to_json_any}.to_json))
    forward = Burl::Verbs.find(verb).not_nil!
    bodies = -> { [notes.find(inbox.id).not_nil!.body, notes.find(to.id).not_nil!.body] }
    begin
      done = nil.as(Burl::Verbs::Done?)
      if paged
        notes.atomically do
          notes.paging { done = forward.run(notes, args) }
        end
      else
        done = forward.run(notes, args)
      end
      after = bodies.call
      forward.undo(notes, done.not_nil!.undo)
      after + bodies.call
    rescue ex : Burl::Verbs::Refused
      ["refused: #{ex.message}"] + bodies.call
    end
  end
end

describe "a run on a list's pages writes what it wrote without them" do
  {
    "the only task, to an empty note"  => CopiesCase.new("A +home", "", "A +home"),
    "the last of two"                  => CopiesCase.new("B\nA +home", "Walk", "A +home"),
    "a task with lines under it"       => CopiesCase.new("A +home\n  one\n    two\nB", "Walk", "A +home"),
    "the first of two that read alike" => CopiesCase.new("B\nA +home\nA +home", "Walk", "A +home"),
    "to a note of blank lines"         => CopiesCase.new("A +home\nB", "\n\n", "A +home"),
    "everything, a task and its lines" => CopiesCase.new("A +home\n  one", "Walk", "A +home"),
    "a task already there"             => CopiesCase.new("A +home", "A +home", "A +home"),
    "a line no longer there"           => CopiesCase.new("B", "Walk", "A +home"),
    "a task under one blank line"      => CopiesCase.new("\nA +home", "Walk", "A +home"),
    "a task over one blank line"       => CopiesCase.new("A +home\n", "Walk", "A +home"),
  }.each do |name, each_case|
    it "for a move of #{name}" do
      copies_run(each_case, "tasks.move_one", "todotxt", true)
        .should eq(copies_run(each_case, "tasks.move_one", "todotxt", false))
    end
  end

  {
    "under the heading" => "| Task | Date |\n| --- | --- |",
    "between rows"      => "| Task | Date |\n| --- | --- |\n| Old | |\n\nAfter the table",
    "already in it"     => "| Task | Date |\n| --- | --- |\n| A +home | |",
  }.each do |name, table|
    it "for a row added #{name}" do
      each_case = CopiesCase.new("A +home", table, "A +home")
      copies_run(each_case, "rows.add_one", "markdown", true)
        .should eq(copies_run(each_case, "rows.add_one", "markdown", false))
    end
  end
end
