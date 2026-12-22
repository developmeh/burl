require "./spec_helper"

# Plan 430 RL5: tasks as a set. The kinds task and tasks, what tells one
# task from another (ADR-0064, ruling 7), the three steps that read tasks
# (REVIEW 2150 item 1), and the marks for one task where several belong
# and several where one belongs (AC 5).

# Notes of todo.txt lines, by id. It reads them as tasks and has no verbs.
private class TaskHost < BurlRecipe::Run::Host
  getter notes = {} of Int64 => {String, Array(String)}
  getter refuse = Set(Int64).new

  def initialize(notes : Hash(String, {Int64, Array(String)}))
    notes.each { |title, (id, lines)| @notes[id] = {title, lines} }
  end

  def collection(note : Int64, kind : BurlRecipe::Kind) : BurlRecipe::Run::Value
    _, lines = @notes[note]? || raise BurlRecipe::Refused.new("no note #{note}")
    raise BurlRecipe::Refused.new("#{title(note)} is not a todo.txt note") if @refuse.includes?(note)
    BurlRecipe::Tasks.new(lines.compact_map { |raw| BurlRecipe::TaskSets.task(note, raw) })
  end

  def verb?(verb : String) : Bool
    false
  end

  def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
    raise BurlRecipe::Refused.new("no verbs")
  end

  def run(verb : String, args : JSON::Any) : BurlRecipe::Done
    raise BurlRecipe::Refused.new("no verbs")
  end

  def undo(verb : String, undo : JSON::Any) : Nil
  end

  def check!(wrote : JSON::Any) : Nil
  end

  def atomically(& : ->) : Nil
    yield
  end

  def result_slot(verb : String) : String?
    nil
  end

  def resolve(ref : BurlMd::WikiLinks::Ref) : Int64?
    @notes.find { |_, (title, _)| title == ref.target }.try(&.[0])
  end

  def title(note : Int64) : String?
    @notes[note]?.try(&.[0])
  end

  def child(parent : Int64?, title : String) : Int64?
    nil
  end

  def attachment_slots(verb : String) : {String, String}?
    nil
  end

  def scratch(name : String, samples : Array(BurlRecipe::SampleNote)) : BurlRecipe::Run::Host
    raise "no throwaway notebook here"
  end
end

private INBOX = [
  "Buy stamps +home",
  "(A) 2026-12-01 Call plumber +home",
  "  ask about the boiler +home",
  "Read a book +fun",
  "x 2026-12-02 Water plants +home",
]

private def tasks_host : TaskHost
  TaskHost.new({
    "Inbox" => {1_i64, INBOX},
    "Moved" => {2_i64, ["x 2026-12-03 2026-12-01 Buy stamps +home"]},
    "Notes" => {3_i64, [] of String},
  })
end

private def tasks_vocab(host : TaskHost) : BurlRecipe::Vocabulary
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { host.resolve(ref) }
  BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, [] of BurlRecipe::Signature)
end

private def tasks_plan(body : String, vocabulary : BurlRecipe::Vocabulary) : Array(BurlRecipe::Run::Step)
  reads = BurlRecipe::Calls.step_reads(body, vocabulary)
  top = BurlRecipe::Parser.note(body).export.not_nil!.line
  BurlRecipe::Run.planned(reads.select(&.block.== top), reads, vocabulary, nil)
end

private def tasks_lint(body : String) : Array({Int32, String})
  host = tasks_host
  vocabulary = tasks_vocab(host)
  BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 9_i64, title: "R").run
    .reject(&.info).map { |p| {p.line, p.message} }
end

private READ_BODY = "Recipe: R\n" \
                    "  Tasks of [[Inbox]] with status \"open\" as inbox\n" \
                    "  Tasks of inbox with project \"home\" as home\n" \
                    "  Tasks of home not in [[Moved]] as new"

describe BurlRecipe::TaskSets do
  # Predicted from ruling 7: the completion mark, the priority and the
  # leading dates go, and spaces collapse; the rest is the task.
  it "tells a task by its text, with completion, priority and dates taken off" do
    BurlRecipe::TaskSets.text("x 2026-12-04 2026-12-01 Buy stamps +home").should eq "Buy stamps +home"
    BurlRecipe::TaskSets.text("(A) 2026-12-01 Buy  stamps +home").should eq "Buy stamps +home"
    BurlRecipe::TaskSets.text("x (B) 2026-12-04 Buy stamps +home").should eq "Buy stamps +home"
    BurlRecipe::TaskSets.text("Buy stamps +home due:2026-12-09").should eq "Buy stamps +home due:2026-12-09"
  end

  it "reads a line as a task with its depth and whether it is done" do
    task = BurlRecipe::TaskSets.task(1_i64, "  x 2026-12-02 ask about the boiler +home").not_nil!
    task.depth.should eq 2
    task.done.should be_true
    task.text.should eq "ask about the boiler +home"
    BurlRecipe::TaskSets.task(1_i64, "   ").should be_nil
  end

  it "says its count and its first labels, as every set does" do
    tasks = BurlRecipe::Tasks.new([BurlRecipe::TaskSets.task(1_i64, "Buy stamps +home").not_nil!])
    tasks.noun.should eq "1 task"
    tasks.labels(3).should eq ["Buy stamps +home"]
    BurlRecipe::Tasks.new([] of BurlRecipe::Task).noun.should eq "0 tasks"
  end

  it "parses the set and item kinds" do
    slots = BurlRecipe::Pattern.slots("Move {t: tasks} to {n: note} and pin {one: task}")
    slots.map(&.kind).should eq [BurlRecipe::Kind::Tasks, BurlRecipe::Kind::Note, BurlRecipe::Kind::Task]
    BurlRecipe::Kind::Tasks.set?.should be_true
    BurlRecipe::Kind::Task.pair.should eq BurlRecipe::Kind::Tasks
  end
end

describe "BurlRecipe::Run, reading tasks" do
  # Predicted: Inbox's top-level open tasks are Buy stamps, Call plumber
  # and Read a book (the boiler line is under Call plumber; Water plants
  # is done). Two carry +home. Moved has Buy stamps, done and dated, which
  # is the same task, so one is new. Nothing is written.
  it "binds the open tasks of a note, those with a project, and those a note has not got" do
    host = tasks_host
    run = BurlRecipe::Run.new(host, tasks_plan(READ_BODY, tasks_vocab(host)), Time.utc(2026, 12, 4))
    run.run!
    run.status.done?.should be_true
    run.records.map(&.outcome).should eq [BurlRecipe::Run::Outcome::Read] * 3
    run.wrote?.should be_false
    inbox = run.bindings["inbox"].as(BurlRecipe::Tasks)
    inbox.item_labels.should eq ["Buy stamps +home", "Call plumber +home", "Read a book +fun"]
    inbox.items[1].line.should eq "(A) 2026-12-01 Call plumber +home"
    run.bindings["home"].as(BurlRecipe::Tasks).noun.should eq "2 tasks"
    run.bindings["new"].as(BurlRecipe::Tasks).item_labels.should eq ["Call plumber +home"]
  end

  # Predicted: a step that writes nothing previews by reading, so its
  # foresight carries what it binds, and the next step previews with it.
  it "previews a reading step with what it would bind" do
    host = tasks_host
    sights = BurlRecipe::Run.new(host, tasks_plan(READ_BODY, tasks_vocab(host)), Time.utc(2026, 12, 4)).preview
    sights.map(&.reason).should eq [nil, nil, nil]
    sights[2].binds.should eq "new"
    sights[2].bound.as(BurlRecipe::Tasks).noun.should eq "1 task"
  end

  it "fails a step that reads a note with no tasks to read, saying why" do
    host = tasks_host
    host.refuse << 1_i64
    run = BurlRecipe::Run.new(host, tasks_plan(READ_BODY, tasks_vocab(host)), Time.utc(2026, 12, 4))
    run.run!
    run.status.failed?.should be_true
    run.records[0].reason.should eq "Inbox is not a todo.txt note"
    run.records[1].outcome.pending?.should be_true
  end
end

describe "BurlRecipe::Linter, one task or several" do
  it "passes the three reading steps" do
    tasks_lint(READ_BODY).should be_empty
  end

  # REVIEW 2150 item 4's two marks, frame rl5-05 v2.
  it "marks several tasks passed where one belongs, naming the line that bound them" do
    body = "Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as inbox\n  Tasks of inbox with project \"home\" as new\n  Pin new\n\n" \
           "Verb: Pin {t: task}\n  Doc: Pins a task.\n  t: the task\n  Tasks of t with project \"home\" as x"
    marks = tasks_lint(body)
    marks.should contain({4, "Pin takes one task, but new is several (line 3)"})
    marks.should contain({9, "Tasks of takes several tasks, but t is one"})
  end
end
