require "./spec_helper"

# A plan previews a list's step once for each item (note 2897 unit 5). What
# one preview reads of a note must not grow with the list: the note's row,
# which carries its whole body, and a copy of its lines. Timing showed 3.5 s
# for a plan over 10,000 tasks; these count instead of timing.

module Burl
  # A subclass, as a `previous_def` of a method of `Notes` does not compile.
  class PlanreadNotes < Notes
    class_property planread_note = 0_i64
    class_property planread_rows = 0

    def find(id : Int64, on : Burl::Merkle::Session = @db) : Burl::Note?
      PlanreadNotes.planread_rows += 1 if id == PlanreadNotes.planread_note
      super
    end
  end

  class Verbs::Pages
    class_property planread_copies = 0

    def lines(id : Int64) : Array(Line)
      Burl::Verbs::Pages.planread_copies += 1 if id == Burl::PlanreadNotes.planread_note
      previous_def
    end
  end
end

private PLANREAD_DAY = Time.utc(2026, 12, 22)

private PLANREAD_OWN = "Recipe: R\n  Tasks of [[Inbox]] with project \"home\" as home\n  Move home to [[Today]]"

private PLANREAD_PERSONS = "Recipe: R\n" \
                           "  Tasks of [[Inbox]] with project \"home\" as home\n" \
                           "  File home\n\n" \
                           "Verb: File {task: task}\n  Doc: Files one task.\n  task: the task\n" \
                           "  Move task to [[Today]]\n  Add a row to [[Filed]] from task\n\n" \
                           "Verb: File {items: tasks}\n  Doc: Files each.\n  items: the tasks\n" \
                           "  Decompose items as task and others\n  File task\n  File others\n\n" \
                           "Verb: File {items: no tasks}\n  Doc: Nothing is left.\n  items: the tasks"

# How often a plan over `count` tasks loads `watched`'s row and copies its
# lines.
private def planread_counts(count : Int32, body : String, watched : String) : {Int32, Int32}
  with_test_db do |db|
    notes = Burl::PlanreadNotes.new(db.db)
    made = {
      "Inbox" => notes.create(nil, "Inbox", format: "todotxt", body: (1..count).join('\n') { |i| "Task #{i} +home" }),
      "Today" => notes.create(nil, "Today", format: "todotxt", body: "Walk +health"),
      "Filed" => notes.create(nil, "Filed", format: "markdown", body: "| Task | Date |\n| --- | --- |"),
    }
    recipe = notes.create(nil, "R", body: body, format: "recipe")
    vocabulary = Burl::Recipe::Vocabulary.of(notes)
    steps = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id)
    raise "did not plan: #{steps}" if steps.is_a?(String)
    run = Burl::Recipe::Run.new(notes, steps, vocabulary, PLANREAD_DAY)
    Burl::PlanreadNotes.planread_note = made[watched].id
    Burl::PlanreadNotes.planread_rows = 0
    Burl::Verbs::Pages.planread_copies = 0
    run.preview.size.should eq(2)
    {Burl::PlanreadNotes.planread_rows, Burl::Verbs::Pages.planread_copies}
  ensure
    Burl::PlanreadNotes.planread_note = 0_i64
  end
end

describe "a plan of a list reads the Inbox once, not once a task" do
  # Predicted: as many row loads and line copies for 40 tasks as for 10.
  {"burl's": PLANREAD_OWN, "a person's": PLANREAD_PERSONS}.each do |whose, body|
    it "with #{whose} verb" do
      few = planread_counts(10, body, "Inbox")
      few[0].should be > 0
      planread_counts(40, body, "Inbox").should eq(few)
    end
  end

  it "and the note a row is added to" do
    few = planread_counts(10, PLANREAD_PERSONS, "Filed")
    few[0].should be > 0
    planread_counts(40, PLANREAD_PERSONS, "Filed").should eq(few)
  end
end

private record PlanreadCase, inbox : String, today : String, line : String

# The preview of moving `line` from a note reading `inbox` to one reading
# `today`, by itself and inside a plan's pages: a preview's changes and
# notes, or the refusal.
private def planread_both(each : PlanreadCase, verb : String, to_format : String) : {String, String}
  with_test_db do |db|
    notes = Burl::PlanreadNotes.new(db.db)
    inbox = notes.create(nil, "Inbox", format: "todotxt", body: each.inbox)
    to = notes.create(nil, "Today", format: to_format, body: each.today)
    task = BurlRecipe::TaskSets.task(inbox.id, each.line).not_nil!
    args = Burl::Verbs::Args.new(JSON.parse({"n" => to.id, "t" => task.to_json_any}.to_json))
    forward = Burl::Verbs.find(verb).not_nil!
    say = -> do
      begin
        forward.preview(notes, args).inspect
      rescue ex : Burl::Verbs::Refused
        "refused: #{ex.message}"
      end
    end
    alone = say.call
    paged = ""
    notes.paging do
      paged = say.call
      # Asked again, when the pages have been read.
      say.call.should eq(paged)
    end
    {alone, paged}
  end
end

describe "a preview from a plan's pages says what it said without them" do
  {
    "the only task, to an empty note"  => PlanreadCase.new("A +home", "", "A +home"),
    "the last of two"                  => PlanreadCase.new("B\nA +home", "Walk", "A +home"),
    "a task with lines under it"       => PlanreadCase.new("A +home\n  one\n    two\nB", "Walk", "A +home"),
    "the first of two that read alike" => PlanreadCase.new("B\nA +home\nA +home", "Walk", "A +home"),
    "to a note of blank lines"         => PlanreadCase.new("A +home\nB", "\n\n", "A +home"),
    "everything, a task and its lines" => PlanreadCase.new("A +home\n  one", "Walk", "A +home"),
    "a task already there"             => PlanreadCase.new("A +home", "A +home", "A +home"),
    "a line no longer there"           => PlanreadCase.new("B", "Walk", "A +home"),
    "a task under one blank line"      => PlanreadCase.new("\nA +home", "Walk", "A +home"),
    "a task over one blank line"       => PlanreadCase.new("A +home\n", "Walk", "A +home"),
  }.each do |name, each_case|
    it "for a move of #{name}" do
      alone, paged = planread_both(each_case, "tasks.move_one", "todotxt")
      paged.should eq(alone)
    end
  end

  {
    "under the heading" => "| Task | Date |\n| --- | --- |",
    "between rows"      => "| Task | Date |\n| --- | --- |\n| Old | |\n\nAfter the table",
    "already in it"     => "| Task | Date |\n| --- | --- |\n| A +home | |",
  }.each do |name, table|
    it "for a row added #{name}" do
      alone, paged = planread_both(PlanreadCase.new("A +home", table, "A +home"), "rows.add_one", "markdown")
      paged.should eq(alone)
    end
  end
end
