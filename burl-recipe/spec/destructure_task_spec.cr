require "./spec_helper"

# Plan 430, RL8 unit 5c: `Destructure` gains a clause for a task, chosen
# by kind as its row clause is (Paul, 2026-12-20, "ok lets expand that").
# A task has no columns, so its parts are taken by name (REVIEW 2772
# Q1): text, words, project, projects, context, contexts, due, priority,
# status, created and completed. A part the task has not got is empty
# (Q2), and a step that needs it fails with its own reason.

private DT_TITLES = {"Inbox" => 1_i64}

private def dt_vocabulary : BurlRecipe::Vocabulary
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { DT_TITLES[ref.target]? }
  BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, [] of BurlRecipe::Signature)
end

private def dt_lint(body : String) : Array({Int32, String})
  vocabulary = dt_vocabulary
  BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 1_i64, title: "This note").run
    .reject(&.info).map { |p| {p.line, p.message} }
end

private def dt_kinds(body : String) : Hash(String, BurlRecipe::Kind)
  vocabulary = dt_vocabulary
  linter = BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 1_i64, title: "This note")
  linter.run
  linter.bindings.transform_values(&.kind)
end

# Inbox holds an open task with every part but a completion date, and a
# done task with no project's second, no context, no due and no priority.
private class DestructureTaskHost < BurlRecipe::Run::Host
  LINES = [
    "(A) 2026-12-01 Call plumber +home +repair @phone due:2026-12-24 rec:1w",
    "x 2026-12-18 2026-12-01 Buy stamps +home",
  ]

  def collection(note : Int64, kind : BurlRecipe::Kind) : BurlRecipe::Run::Value
    BurlRecipe::Tasks.new(LINES.compact_map { |raw| BurlRecipe::TaskSets.task(note, raw) })
  end

  def verb?(verb : String) : Bool
    false
  end

  def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
    raise BurlRecipe::Refused.new("no verbs here")
  end

  def run(verb : String, args : JSON::Any) : BurlRecipe::Done
    raise BurlRecipe::Refused.new("no verbs here")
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
    DT_TITLES[ref.target]?
  end

  def title(note : Int64) : String?
    DT_TITLES.key_for?(note)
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

private def dt_run(body : String) : BurlRecipe::Run
  vocabulary = dt_vocabulary
  reads = BurlRecipe::Calls.step_reads(body, vocabulary)
  top = BurlRecipe::Parser.note(body).export.not_nil!.line
  steps = BurlRecipe::Run.planned(reads.select(&.block.== top), reads, vocabulary, nil)
  BurlRecipe::Run.new(DestructureTaskHost.new, steps, Time.utc(2026, 12, 20))
end

private DT_ALL   = "text and words and project and projects and context and contexts and due and priority and status and created and completed"
private DT_SPLIT = "Recipe: R\n  Tasks of [[Inbox]] as all\n  Decompose all as open and done and rest\n"

describe "BurlRecipe, Destructure a task" do
  it "names a task's parts by name: dates as dates, the rest as text" do
    body = DT_SPLIT + "  Destructure open as words and project and due and created and completed"
    dt_lint(body).should be_empty
    kinds = dt_kinds(body)
    kinds["words"].should eq BurlRecipe::Kind::Text
    kinds["project"].should eq BurlRecipe::Kind::Text
    kinds["due"].should eq BurlRecipe::Kind::Date
    kinds["created"].should eq BurlRecipe::Kind::Date
    kinds["completed"].should eq BurlRecipe::Kind::Date
  end

  it "marks a part a task has not got, listing the parts it has" do
    dt_lint(DT_SPLIT + "  Destructure open as words and colour").should eq [
      {4, "colour is no part of a task; its parts are text, words, project, projects, context, contexts, due, priority, status, created, completed."},
    ]
  end

  it "takes one part by its name, not the first" do
    run = dt_run(DT_SPLIT + "  Destructure open as due")
    run.run!
    run.status.done?.should be_true
    run.records[2].bindings["due"].should eq "2026-12-24"
  end

  it "gives every part of a task that has them" do
    run = dt_run(DT_SPLIT + "  Destructure open as #{DT_ALL}")
    run.run!
    run.status.done?.should be_true
    b = run.records[2].bindings
    b["text"].should eq "Call plumber +home +repair @phone due:2026-12-24 rec:1w"
    b["words"].should eq "Call plumber"
    b["project"].should eq "home"
    b["projects"].should eq "home, repair"
    b["context"].should eq "phone"
    b["contexts"].should eq "phone"
    b["due"].should eq "2026-12-24"
    b["priority"].should eq "A"
    b["status"].should eq "open"
    b["created"].should eq "2026-12-01"
    b["completed"].should eq ""
  end

  it "gives an empty value for each part a task has not got" do
    run = dt_run(DT_SPLIT + "  Destructure done as #{DT_ALL}")
    run.run!
    run.status.done?.should be_true
    b = run.records[2].bindings
    b["text"].should eq "Buy stamps +home"
    b["words"].should eq "Buy stamps"
    b["projects"].should eq "home"
    b["context"].should eq ""
    b["contexts"].should eq ""
    b["due"].should eq ""
    b["priority"].should eq ""
    b["status"].should eq "done"
    b["created"].should eq "2026-12-01"
    b["completed"].should eq "2026-12-18"
  end

  it "still names a row's cells in column order" do
    body = "Recipe: R\n  Rows of [[Inbox]] as team\n  Decompose team as person and others\n  Destructure person as name"
    dt_kinds(body)["name"].should eq BurlRecipe::Kind::Text
  end
end
