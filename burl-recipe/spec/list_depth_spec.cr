require "./spec_helper"

# Plan 430 (burl-coordinator, 2026-12-22): a list of 10000 tasks overflowed
# the stack, which closes burl, since each item was compiled and run inside
# the one before. A verb whose last step calls it on the rest of its list
# now goes round in a loop, burl's own and a person's alike (Paul: "we do
# tail recusriosn"), and one that calls itself before its last step stops at
# a fixed depth with a sentence. Each example says what was predicted.

private DEPTH_ITEMS = 10_000

# Inbox holds tasks, and what a step moves or logs goes to the end of Today
# or Log. A write is one push, so the time is the runner's.
private class DepthHost < BurlRecipe::Run::Host
  TITLES = {1_i64 => "Inbox", 2_i64 => "Today", 3_i64 => "Log"}

  getter wrote = [] of {Int64, String}
  getter tasks : BurlRecipe::Tasks
  # The text of the task that cannot move, if any.
  property stuck : String? = nil

  def initialize(items : Int32)
    @tasks = BurlRecipe::Tasks.new(Array.new(items) { |i| BurlRecipe::TaskSets.task(1_i64, "Task #{i} +home").not_nil! })
  end

  def collection(note : Int64, kind : BurlRecipe::Kind) : BurlRecipe::Run::Value
    note == 1_i64 ? @tasks : BurlRecipe::Tasks.new(@tasks.head(1))
  end

  def verb?(verb : String) : Bool
    {"task.move_one", "row.add_one", "note.for"}.includes?(verb)
  end

  def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
    text = args["t"]["text"].as_s
    raise BurlRecipe::Refused.new("#{text} cannot move") if text == @stuck
    BurlRecipe::Preview.new([BurlRecipe::Change.new(note(args), "body", nil, text)], [] of String)
  end

  def run(verb : String, args : JSON::Any) : BurlRecipe::Done
    @wrote << {note(args), args["t"]["text"].as_s}
    BurlRecipe::Done.new(note(args), JSON::Any.new({} of String => JSON::Any))
  end

  private def note(args : JSON::Any) : Int64
    args["n"]?.try(&.as_i64) || 3_i64
  end

  def undo(verb : String, undo : JSON::Any) : Nil
    @wrote.pop
  end

  def check!(wrote : JSON::Any) : Nil
  end

  def atomically(& : ->) : Nil
    kept = @wrote.size
    begin
      yield
    rescue ex
      @wrote.truncate(0, kept)
      raise ex
    end
  end

  def result_slot(verb : String) : String?
    nil
  end

  def resolve(ref : BurlMd::WikiLinks::Ref) : Int64?
    TITLES.key_for?(ref.target)
  end

  def title(note : Int64) : String?
    TITLES[note]?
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

# A person's verb over a list, whose last two steps are `steps`.
private def depth_verb(steps : String) : String
  "\n\nVerb: Log each of {t: task}\n  Doc: Logs one task.\n  t: the task\n  Add a row to [[Log]] from t\n\n" \
  "Verb: Log each of {ts: tasks}\n  Doc: Logs the first, then the rest.\n  ts: the tasks\n  Decompose ts as t and others\n#{steps}\n\n" \
  "Verb: Log each of {ts: no tasks}\n  Doc: Nothing is left.\n  ts: the tasks"
end

private DEPTH_LAST   = depth_verb("  Log each of t\n  Log each of others")
private DEPTH_MIDDLE = depth_verb("  Log each of others\n  Log each of t")

# A verb whose call on the rest waits on the note a step before it makes,
# so that each pass is compiled only when the run comes to it.
private def depth_waiting(steps : String) : String
  "\n\nVerb: Chain {ts: tasks} after {p: note}\n  Doc: Makes a note for the first, then goes on.\n  ts: the tasks\n  p: the note before\n" \
  "  Decompose ts as t and others\n  Make a note for t as made\n#{steps}\n\n" \
  "Verb: Chain {ts: no tasks} after {p: note}\n  Doc: Nothing is left.\n  ts: the tasks\n  p: the note before"
end

# A list whose one item goes through a long list of its own.
private DEPTH_INSIDE = "\n\nVerb: Nest each of {t: task}\n  Doc: Logs every task of Inbox.\n  t: the task\n  Tasks of [[Inbox]] as all\n  Log each of all\n\n" \
                       "Verb: Nest each of {ts: tasks}\n  Doc: The first, then the rest.\n  ts: the tasks\n  Decompose ts as t and others\n  Nest each of t\n  Nest each of others\n\n" \
                       "Verb: Nest each of {ts: no tasks}\n  Doc: Nothing is left.\n  ts: the tasks" + DEPTH_LAST

private DEPTH_AGAIN = DEPTH_LAST + "\n  Tasks of [[Inbox]] as more\n  Log each of more"

private DEPTH_STEPS = {
  "Move new to [[Today]]"        => "",
  "Add rows to [[Log]] from new" => "",
  "Log each of new"              => DEPTH_LAST,
}

private def depth_run(host : DepthHost, step : String, verbs : String, marked : Bool = false,
                      made = BurlRecipe::Run::Planning.new) : BurlRecipe::Run
  body = "Recipe: R\n  Tasks of [[Inbox]] as new\n  #{step}#{verbs}"
  built_ins = [
    BurlRecipe::Signature.new("Move {t: task} to {n: note}", "task.move_one", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Add a row to {n: note} from {t: task}", "row.add_one", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Make a note for {t: task}", "note.for", BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn),
  ]
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { host.resolve(ref) }
  vocabulary = BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, built_ins)
  BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 9_i64, title: "R").run.all?(&.info).should eq !marked
  reads = BurlRecipe::Calls.step_reads(body, vocabulary)
  BurlRecipe::Run.new(host, BurlRecipe::Run.planned(reads.select(&.block.== 1), reads, vocabulary, 9_i64, body: body, made: made), Time.utc(2026, 12, 22))
end

describe "a list of any length" do
  # Predicted: one pass and one change an item, in order, nothing written.
  it "is previewed whole" do
    DEPTH_STEPS.each do |step, verbs|
      host = DepthHost.new(DEPTH_ITEMS)
      sight = depth_run(host, step, verbs).preview[1]
      sight.reason.should be_nil
      {sight.passes.size, sight.changes.size}.should eq({DEPTH_ITEMS, DEPTH_ITEMS})
      {sight.passes[0].label, sight.passes[-1].label}.should eq({"Task 0 +home", "Task #{DEPTH_ITEMS - 1} +home"})
      host.wrote.should be_empty
    end
  end

  # Predicted: the one pass outside holds a write for each task inside.
  it "is previewed and run whole inside another list's pass" do
    host = DepthHost.new(DEPTH_ITEMS)
    step = "Tasks of [[Today]] as one\n  Nest each of one"
    sight = depth_run(host, step, DEPTH_INSIDE).preview[2]
    {sight.reason, sight.passes.size, sight.passes[0].before.size}.should eq({nil, 1, DEPTH_ITEMS})
    run = depth_run(host, step, DEPTH_INSIDE)
    run.run!
    run.status.done?.should be_true
    host.wrote.map(&.[1]).should eq host.tasks.item_labels
  end

  # Predicted: a clause's steps count once, however long the list: the
  # list, the call, the three steps of the verb's clause and the one of
  # its clause for one task. 10000 passes are no more, so the bound on a
  # recipe's steps is never met by a long list (burl-coordinator).
  it "comes to the steps of its clause, counted once" do
    made = BurlRecipe::Run::Planning.new
    host = DepthHost.new(DEPTH_ITEMS + 1)
    run = depth_run(host, "Log each of new", DEPTH_LAST, made: made)
    made.steps.should eq 6
    run.preview[1].passes.size.should be > BurlRecipe::Run::PLANNED_STEPS
    run.run!
    run.status.done?.should be_true
  end

  # Predicted: every item written once, in order; the call's record has
  # them all; one undo takes them all back.
  it "runs whole, and is undone whole" do
    DEPTH_STEPS.each do |step, verbs|
      host = DepthHost.new(DEPTH_ITEMS)
      run = depth_run(host, step, verbs)
      run.run!
      run.status.done?.should be_true
      host.wrote.map(&.[1]).should eq host.tasks.item_labels
      call = run.records[1]
      call.outcome.written?.should be_true
      {call.changes.size, call.leaves.count(&.outcome.written?)}.should eq({DEPTH_ITEMS, DEPTH_ITEMS})
      run.undo!
      host.wrote.should be_empty
      run.wrote?.should be_false
    end
  end

  # Predicted: the last item fails, so none is kept, and the reason names
  # the line of the verb once, not once an item.
  it "keeps nothing when its last item fails" do
    host = DepthHost.new(DEPTH_ITEMS)
    host.stuck = "Task #{DEPTH_ITEMS - 1} +home"
    run = depth_run(host, "Log each of new", DEPTH_LAST)
    run.run!
    run.status.failed?.should be_true
    host.wrote.should be_empty
    run.records[1].reason.not_nil!.scan("line ").size.should be <= 2
    run.records[1].reason.not_nil!.should end_with "Task #{DEPTH_ITEMS - 1} +home cannot move"
    run.records[1].leaves.count(&.outcome.not_kept?).should eq DEPTH_ITEMS - 1
  end

  # Predicted: compiled a pass at a time as it runs, it is no deeper.
  it "runs whole when each call waits on a note the step before makes" do
    host = DepthHost.new(DEPTH_ITEMS)
    run = depth_run(host, "Chain new after [[Today]]", depth_waiting("  Chain others after made"))
    run.run!
    run.records[1].reason.should be_nil
    run.status.done?.should be_true
    host.wrote.size.should eq DEPTH_ITEMS
  end

  # Predicted: the rest of a list is the same array at a later place.
  it "is not copied for each item" do
    tasks = DepthHost.new(5).tasks
    rest = tasks.rest(2)
    rest.all.should be(tasks.all)
    {rest.count, rest.items.size, rest.first_label, rest.labels(2)}.should eq({3, 3, "Task 2 +home", ["Task 2 +home", "Task 3 +home"]})
    rest.should eq BurlRecipe::Tasks.new(tasks.items[2..])
    tasks.rest(5).first_label.should be_nil
  end
end

describe "a verb that calls itself before its last step" do
  # Predicted: as long a list as the limit is previewed and run, the last
  # item first, since each waits for the ones after it.
  it "goes through as many items as the limit" do
    many = BurlRecipe::Run::LIST_ITEMS
    host = DepthHost.new(many)
    depth_run(host, "Log each of new", DEPTH_MIDDLE).preview[1].reason.should be_nil
    run = depth_run(host, "Log each of new", DEPTH_MIDDLE)
    run.run!
    run.status.done?.should be_true
    host.wrote.map(&.[1]).should eq host.tasks.item_labels.reverse
  end

  # Predicted: the preview and the run say one sentence, and nothing is
  # written.
  it "stops with a sentence past it" do
    host = DepthHost.new(DEPTH_ITEMS)
    said = "\"Log each of\" calls itself before its last step, so it can go through 100 items at most. Make that call its last step."
    depth_run(host, "Log each of new", DEPTH_MIDDLE).preview[1].reason.should eq "would fail: #{said}"
    run = depth_run(host, "Log each of new", DEPTH_MIDDLE)
    run.run!
    run.status.failed?.should be_true
    run.records[1].reason.should eq said
    host.wrote.should be_empty
  end

  # Predicted: the preview cannot see past the first note, so it is the run
  # that counts its calls, stops, and keeps nothing.
  it "stops a run whose preview could not count its calls" do
    host = DepthHost.new(DEPTH_ITEMS)
    run = depth_run(host, "Chain new after [[Today]]", depth_waiting("  Chain others after made\n  Move t to made"))
    run.run!
    run.status.failed?.should be_true
    run.records[1].reason.not_nil!.should end_with "it can go through 100 items at most. Make that call its last step."
    host.wrote.should be_empty
  end

  # A verb that never ends is marked before it can run.
  it "is marked when its list never gets shorter" do
    resolve = ->(_ref : BurlMd::WikiLinks::Ref) { 1_i64.as(Int64?) }
    vocabulary = BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, [
      BurlRecipe::Signature.new("Add a row to {n: note} from {t: task}", "row.add_one", nil, BurlRecipe::Origin::BuiltIn),
    ])
    marks = ->(body : String) do
      BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 9_i64, title: "R").run.reject(&.info).map(&.message)
    end
    top = "Recipe: R\n  Tasks of [[Inbox]] as new\n  Log each of new"
    marks.call(top + depth_verb("  Log each of t\n  Log each of ts")).should_not be_empty
    # The clause for an empty list starting again on a list it reads, on
    # line 21, which the call on the rest, on line 15, comes to.
    marks.call(top + DEPTH_AGAIN).should eq [
      "Cycle: Log each of (no tasks) calls Log each of (tasks) here, and Log each of (tasks) calls Log each of (no tasks) (line 15). A verb may call itself only to go on with the rest of a list.",
    ]
  end

  # Predicted: run all the same, it stops where planning did, and says so.
  # Before, the calls past the depth did nothing and the run said done.
  it "stops, and keeps nothing, if it is run past its mark" do
    host = DepthHost.new(3)
    run = depth_run(host, "Log each of new", DEPTH_AGAIN, marked: true)
    run.run!
    run.status.failed?.should be_true
    run.records[1].reason.not_nil!.should end_with "Verbs nest more than 16 deep here; the limit is 16."
    host.wrote.should be_empty
  end
end
