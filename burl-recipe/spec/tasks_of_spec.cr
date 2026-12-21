require "./spec_helper"

# Plan 430, RL8 unit 5c (plan 2767; Paul, 2026-12-20): one `Tasks of` for
# a note or a list, chosen by kind, with filters joined by `and`: with
# status "open" or "done", with project, not in a note, and not in a note
# by a column. `Open tasks of` is gone (Q1, "just delete it"). With no
# status, every top-level task counts, open and done, each standing for
# the lines indented under it. Each example says what was predicted.

# Notes of todo.txt lines, and one table note, by id. It reads them as
# tasks and rows and has no verbs.
private class TasksOfHost < BurlRecipe::Run::Host
  getter notes = {} of Int64 => {String, Array(String)}

  def initialize(notes : Hash(String, {Int64, Array(String)}))
    notes.each { |title, (id, lines)| @notes[id] = {title, lines} }
  end

  def collection(note : Int64, kind : BurlRecipe::Kind) : BurlRecipe::Run::Value
    title, lines = @notes[note]? || raise BurlRecipe::Refused.new("no note #{note}")
    if kind.rows?
      raise BurlRecipe::Refused.new("#{title} has no table") unless title == "Filed"
      return BurlRecipe::Rows.new(["Task", "Date"], lines.map { |l| BurlRecipe::Row.new({"Task" => l, "Date" => "2026-12-01"}) })
    end
    raise BurlRecipe::Refused.new("#{title} is not a todo.txt note") if title == "Filed"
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

private def tasks_of_host : TasksOfHost
  TasksOfHost.new({
    "Inbox" => {1_i64, [
      "Buy stamps +home",
      "(A) 2026-12-01 Call plumber +home",
      "  ask about the boiler +home",
      "Read a book +fun",
      "x 2026-12-02 Water plants +home",
    ]},
    "Moved" => {2_i64, ["x 2026-12-03 2026-12-01 Buy stamps +home"]},
    "Filed" => {3_i64, ["Read a book +fun"]},
  })
end

private def tasks_of_vocab(host : TasksOfHost) : BurlRecipe::Vocabulary
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { host.resolve(ref) }
  BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, [] of BurlRecipe::Signature)
end

private def tasks_of_lint(body : String) : Array({Int32, String})
  vocabulary = tasks_of_vocab(tasks_of_host)
  BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 9_i64, title: "R").run
    .reject(&.info).map { |p| {p.line, p.message} }
end

# The run of `body` on a fresh host, done.
private def tasks_of_run(body : String) : BurlRecipe::Run
  host = tasks_of_host
  vocabulary = tasks_of_vocab(host)
  reads = BurlRecipe::Calls.step_reads(body, vocabulary)
  top = BurlRecipe::Parser.note(body).export.not_nil!.line
  run = BurlRecipe::Run.new(host, BurlRecipe::Run.planned(reads.select(&.block.== top), reads, vocabulary, nil), Time.utc(2026, 12, 4))
  run.run!
  run
end

# The labels `step` (a recipe's last line) binds as `got`.
private def tasks_of_labels(steps : String) : Array(String)
  run = tasks_of_run("Recipe: R\n#{steps}")
  failed = run.records.find(&.outcome.failed?)
  raise "failed: #{failed.reason}" if failed
  run.bindings["got"].as(BurlRecipe::Tasks).item_labels
end

describe "Tasks of, for a note or a list (RL8 unit 5c)" do
  # Predicted (Q2, and Q1 of the scope as mechanics): with no status,
  # every top-level task, open and done; the boiler line is under Call
  # plumber, so it is no task of its own here.
  it "gives every top-level task of a note, open and done" do
    tasks_of_labels("  Tasks of [[Inbox]] as got")
      .should eq ["Buy stamps +home", "Call plumber +home", "Read a book +fun", "Water plants +home"]
  end

  # Predicted: what Open tasks of gave, and the done one alone.
  it "keeps the open or the done tasks of a note with status" do
    tasks_of_labels(%(  Tasks of [[Inbox]] with status "open" as got))
      .should eq ["Buy stamps +home", "Call plumber +home", "Read a book +fun"]
    tasks_of_labels(%(  Tasks of [[Inbox]] with status "done" as got)).should eq ["Water plants +home"]
  end

  # Predicted (Paul: "Tasks of {note} with status "open" and Tasks of
  # {tasks} with status "open" do the same thing").
  it "filters a list the same way it filters a note" do
    tasks_of_labels(%(  Tasks of [[Inbox]] as all\n  Tasks of all with status "open" as got))
      .should eq tasks_of_labels(%(  Tasks of [[Inbox]] with status "open" as got))
  end

  # Predicted: each filter works on a note directly, not only on a list.
  it "takes a project and not in on a note" do
    tasks_of_labels(%(  Tasks of [[Inbox]] with project "home" as got))
      .should eq ["Buy stamps +home", "Call plumber +home", "Water plants +home"]
    tasks_of_labels(%(  Tasks of [[Inbox]] not in [[Moved]] as got))
      .should eq ["Call plumber +home", "Read a book +fun", "Water plants +home"]
    tasks_of_labels(%(  Tasks of [[Inbox]] not in [[Filed]] by "Task" as got))
      .should eq ["Buy stamps +home", "Call plumber +home", "Water plants +home"]
  end

  # Predicted (Q3): every filter must hold, in whichever order they are
  # written; a later filter starts with `and`.
  it "joins filters with and, in any order, every one holding" do
    expected = ["Call plumber +home"]
    tasks_of_labels(%(  Tasks of [[Inbox]] with status "open" and project "home" and not in [[Moved]] as got))
      .should eq expected
    tasks_of_labels(%(  Tasks of [[Inbox]] not in [[Moved]] and project "home" and status "open" as got))
      .should eq expected
    tasks_of_labels(%(  Tasks of [[Inbox]] with project "home" and not in [[Filed]] by "Task" as got))
      .should eq ["Buy stamps +home", "Call plumber +home", "Water plants +home"]
  end

  it "reads every filter order without a mark" do
    tasks_of_lint(%(Recipe: R\n  Tasks of [[Inbox]] with status "open" and project "home" and not in [[Moved]] as a\n) +
                  %(  Tasks of a not in [[Moved]] and status "done" as b\n  Tasks of [[Inbox]] with project "x" and status "open" as c))
      .should be_empty
  end

  # Predicted (Q1, "just delete it"): no alias and no fix, the ordinary
  # mark for a step nothing reads.
  it "reads Open tasks of as no step at all" do
    marks = tasks_of_lint("Recipe: R\n  Open tasks of [[Inbox]] as inbox")
    marks.size.should eq 1
    marks[0][0].should eq 2
    marks[0][1].should start_with "No verb reads this step."
  end

  # Predicted: a status other than the two words is marked where it is
  # written, and fails a run that gets past lint.
  it "marks a status that is not open or done" do
    tasks_of_lint(%(Recipe: R\n  Tasks of [[Inbox]] with status "closed" as got))
      .should eq [{2, %(status is "open" or "done".)}]
  end

  # Predicted (RL8 unit 6b): a filter is given once; twice is marked, naming it.
  it "marks a filter written twice" do
    tasks_of_lint(%(Recipe: R\n  Tasks of [[Inbox]] with project "a" and project "b" as got))
      .should eq [{2, "project is written twice; write each filter once."}]
  end

  # Predicted: one task where a list or a note belongs is marked, as
  # before.
  it "marks one task given where a note or several belong" do
    body = %(Recipe: R\n  Pin [[Inbox]]\n\nVerb: Pin {t: task}\n  Doc: Pins a task.\n  t: the task\n) +
           %(  Tasks of t with project "home" as x)
    tasks_of_lint(body).should contain({7, "Tasks of takes several tasks, but t is one"})
  end
end
