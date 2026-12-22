require "./spec_helper"

# Plan 430, RL8 unit 6 (Paul, REVIEW 2774 Q1: "Both"): `matching
# "<query>"` is a filter of `Tasks of`, joined with the others by `and`,
# keeping the tasks a query in task search's language matches. The
# library cannot search, so it asks the host (`Run::Host#matching`), given
# the query with its `{today}` filled in and the run's day; the backend's
# host answers with burl's search, which `recipe_tasks_matching_spec`
# checks. Each example says what was predicted.

# Inbox's tasks by id, read as tasks. Its `matching` keeps a task whose
# line holds every token of the query, and remembers what it was asked.
private class MatchingHost < BurlRecipe::Run::Host
  getter asked = [] of {String, String}

  LINES = ["Buy stamps +home due:2026-12-21", "Call plumber +home due:2026-12-22", "Read a book +fun due:2026-12-21"]

  def collection(note : Int64, kind : BurlRecipe::Kind) : BurlRecipe::Run::Value
    BurlRecipe::Tasks.new(LINES.compact_map { |raw| BurlRecipe::TaskSets.task(note, raw) })
  end

  def matching(tasks : BurlRecipe::Tasks, query : String, today : String) : BurlRecipe::Tasks
    @asked << {query, today}
    words = query.split
    BurlRecipe::Tasks.new(tasks.items.select { |t| words.all? { |w| t.line.split.includes?(w) } })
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
    ref.target == "Inbox" ? 1_i64 : nil
  end

  def title(note : Int64) : String?
    note == 1_i64 ? "Inbox" : nil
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

private def matching_vocab(host : BurlRecipe::Run::Host) : BurlRecipe::Vocabulary
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { host.resolve(ref).as(Int64?) }
  BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, [] of BurlRecipe::Signature)
end

private def matching_lint(body : String) : Array({Int32, String})
  vocabulary = matching_vocab(MatchingHost.new)
  BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 9_i64, title: "R").run
    .reject(&.info).map { |p| {p.line, p.message} }
end

private def matching_run(host : BurlRecipe::Run::Host, steps : String) : BurlRecipe::Run
  body = "Recipe: R\n#{steps}"
  vocabulary = matching_vocab(host)
  reads = BurlRecipe::Calls.step_reads(body, vocabulary)
  top = BurlRecipe::Parser.note(body).export.not_nil!.line
  run = BurlRecipe::Run.new(host, BurlRecipe::Run.planned(reads.select(&.block.== top), reads, vocabulary, nil), Time.utc(2026, 12, 21))
  run.run!
  run
end

describe "Tasks of ... matching (plan 430, RL8 unit 6)" do
  # Predicted: matching is one more filter, read alone or joined by and
  # with the others, in any order.
  it "reads matching alone and joined with the other filters" do
    matching_lint(%(Recipe: R\n  Tasks of [[Inbox]] matching "+home" as a\n) +
                  %(  Tasks of a with status "open" and matching "due:2026-12-21" as b\n) +
                  %(  Tasks of [[Inbox]] matching "+home" and status "open" and not in [[Inbox]] as c))
      .should be_empty
  end

  # Predicted: the host is asked with the query as written, its {today}
  # filled with the run's day, and the run's day beside it.
  it "asks the host with the query filled in and the run's day" do
    host = MatchingHost.new
    run = matching_run(host, %(  Tasks of [[Inbox]] matching "+home due:{today}" as got))
    run.status.done?.should be_true
    host.asked.should eq [{"+home due:2026-12-21", "2026-12-21"}]
    run.bindings["got"].as(BurlRecipe::Tasks).item_labels.should eq ["Buy stamps +home due:2026-12-21"]
  end

  # Predicted (Paul, 2026-12-21, REVIEW 2786 Q3: "The run's day: today,
  # tomorrow and yesterday after due:, due_before: and due_after: are
  # dates"): the host is asked with each such word made a date, a leading
  # - kept; the same words elsewhere, and any other value after those
  # keys, reach the host as written.
  it "asks the host with today, tomorrow and yesterday after a due key made dates" do
    host = MatchingHost.new
    run = matching_run(host, %(  Tasks of [[Inbox]] matching "+home due:today" as a\n) +
                             %(  Tasks of [[Inbox]] matching "due_before:tomorrow -due_after:yesterday" as b\n) +
                             %(  Tasks of [[Inbox]] matching "today due:someday +tomorrow" as c))
    run.status.done?.should be_true
    host.asked.map(&.[0]).should eq ["+home due:2026-12-21",
                                     "due_before:2026-12-22 -due_after:2026-12-20",
                                     "today due:someday +tomorrow"]
    run.bindings["a"].as(BurlRecipe::Tasks).item_labels.should eq ["Buy stamps +home due:2026-12-21"]
  end

  # Predicted (burl-coordinator, 2026-12-21, frame rl6-match-01): the
  # preview of a step whose query held a date word carries the query as it
  # runs, which the panel shows under the step; a query with none carries
  # nothing, and the panel adds no line.
  it "gives the preview the query as it runs when a date word was made a date" do
    body = "Recipe: R\n  Tasks of [[Inbox]] matching \"+home due:today\" as a\n  Tasks of [[Inbox]] matching \"+home\" as b"
    vocabulary = matching_vocab(MatchingHost.new)
    reads = BurlRecipe::Calls.step_reads(body, vocabulary)
    run = BurlRecipe::Run.new(MatchingHost.new, BurlRecipe::Run.planned(reads.select(&.block.== 1), reads, vocabulary, nil), Time.utc(2026, 12, 21))
    run.preview.map(&.query).should eq ["+home due:2026-12-21", nil]
  end

  # Predicted: every filter holds; matching narrows what status kept.
  it "holds with every other filter" do
    host = MatchingHost.new
    run = matching_run(host, %(  Tasks of [[Inbox]] with status "open" and matching "due:2026-12-21" as got))
    run.bindings["got"].as(BurlRecipe::Tasks).item_labels
      .should eq ["Buy stamps +home due:2026-12-21", "Read a book +fun due:2026-12-21"]
  end

  # Predicted: a host that cannot search fails the step, saying so.
  it "fails on a host that cannot search" do
    host = TasksOnlyHost.new
    run = matching_run(host, %(  Tasks of [[Inbox]] matching "+home" as got))
    run.status.failed?.should be_true
    run.records[0].reason.should eq "this notebook cannot search tasks"
  end
end

# MatchingHost without `matching`: the base class's answer.
private class TasksOnlyHost < BurlRecipe::Run::Host
  def collection(note : Int64, kind : BurlRecipe::Kind) : BurlRecipe::Run::Value
    BurlRecipe::Tasks.new([BurlRecipe::TaskSets.task(note, "Buy stamps +home").not_nil!])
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
    1_i64
  end

  def title(note : Int64) : String?
    "Inbox"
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

describe "the reading steps' signatures (plan 430, RL8 unit 6)" do
  # Predicted (burl-coordinator's bench, 2026-12-21): the reading steps'
  # signatures are built once per process, not once per vocabulary; every
  # vocabulary shares them, and they are never changed in place. Since RL8
  # unit 6b Tasks of has one per kind, its filters read by a grammar.
  it "are built once and shared" do
    BurlRecipe::TaskSets.signatures.should be(BurlRecipe::TaskSets.signatures)
    BurlRecipe::TaskSets.signatures.count(&.name.== BurlRecipe::TaskSets::TASKS).should eq 3
  end
end
