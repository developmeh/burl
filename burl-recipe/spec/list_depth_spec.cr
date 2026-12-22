require "./spec_helper"

# Plan 430 (burl-coordinator, 2026-12-22): a list of 10000 tasks overflowed
# the stack, which closes burl, since each item was compiled and run inside
# the one before. A verb whose last step calls it on the rest of its list
# now goes round in a loop, burl's own and a person's alike (Paul: "we do
# tail recusriosn"), and one that calls itself before its last step keeps
# the items that wait in burl's own memory. Each example says what was predicted.

private DEPTH_ITEMS = 10_000

# Inbox holds tasks, and what a step moves or logs goes to the end of Today
# or Log. A write is one push, so the time is the runner's.
private class DepthHost < BurlRecipe::Run::Host
  TITLES = {1_i64 => "Inbox", 2_i64 => "Today", 3_i64 => "Log"}

  getter wrote = [] of {Int64, String}
  getter tasks : BurlRecipe::Tasks
  # The text of the task that cannot move, if any.
  property stuck : String? = nil
  # How many steps may still be previewed or run, when that is limited: a
  # verb that never ends then fails its example, and does not fill the memory.
  property left : Int32? = nil
  # Where on the program's stack each write was made.
  getter depths = [] of UInt64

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
    count_down
    text = args["t"]["text"].as_s
    raise BurlRecipe::Refused.new("#{text} cannot move") if text == @stuck
    BurlRecipe::Preview.new([BurlRecipe::Change.new(note(args), "body", nil, text)], [] of String)
  end

  def run(verb : String, args : JSON::Any) : BurlRecipe::Done
    count_down
    here = 0
    @depths << pointerof(here).address
    @wrote << {note(args), args["t"]["text"].as_s}
    BurlRecipe::Done.new(note(args), JSON::Any.new({} of String => JSON::Any))
  end

  private def count_down : Nil
    left = @left || return
    raise "the verb never ends" if left == 0
    @left = left - 1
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

# A verb for a list that hands the whole of it to another, and does not
# call itself on the rest.
private DEPTH_HANDS = "\n\nVerb: Nest each of {t: task}\n  Doc: Logs one.\n  t: the task\n  Log each of t\n\n" \
                      "Verb: Nest each of {ts: tasks}\n  Doc: Logs them all.\n  ts: the tasks\n  Log each of ts\n\n" \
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

# The marks on a recipe that calls `verbs`' clause for a list.
private def depth_marks(verbs : String) : Array(String)
  host = DepthHost.new(1)
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { host.resolve(ref) }
  vocabulary = BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, [
    BurlRecipe::Signature.new("Add a row to {n: note} from {t: task}", "row.add_one", nil, BurlRecipe::Origin::BuiltIn),
  ])
  body = "Recipe: R\n  Tasks of [[Inbox]] as new\n  Log each of new#{verbs}"
  BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 9_i64, title: "R").run.reject(&.info).map(&.message)
end

# A verb whose call on the rest is given the whole list again: the plan of a
# sound verb, with that one word changed under it.
private def depth_unshorter(host : DepthHost, step : String = "Log each of new", verbs : String = DEPTH_LAST) : BurlRecipe::Run
  run = depth_run(host, step, verbs)
  call = run.records[1].step
  list = call.list.not_nil!
  list.inner = list.inner.map do |inner|
    next inner unless inner.rest
    inner.copy_with(slots: inner.slots.map { |slot, token| {slot, token.text == "others" ? token.copy_with(text: "ts") : token} })
  end
  run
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
  # Predicted: every item is previewed and written, the last first, since
  # each waits for the ones after it, and one undo takes them all back.
  # Before, each waiting item took room on the program's stack, and a fixed
  # number of them stopped the call (Paul, 2026-12-22: "No limit but what
  # causes the crash?").
  it "goes through a list of any length" do
    host = DepthHost.new(DEPTH_ITEMS)
    sight = depth_run(host, "Log each of new", DEPTH_MIDDLE).preview[1]
    {sight.reason, sight.passes.size, sight.changes.size}.should eq({nil, DEPTH_ITEMS, DEPTH_ITEMS})
    sight.changes.map(&.after).should eq host.tasks.item_labels.reverse
    run = depth_run(host, "Log each of new", DEPTH_MIDDLE)
    run.run!
    run.status.done?.should be_true
    host.wrote.map(&.[1]).should eq host.tasks.item_labels.reverse
    run.undo!
    host.wrote.should be_empty
  end

  # Predicted: compiled a pass at a time as it runs, it is no deeper.
  it "goes through it when each call waits on a note the step before makes" do
    host = DepthHost.new(DEPTH_ITEMS)
    run = depth_run(host, "Chain new after [[Today]]", depth_waiting("  Chain others after made\n  Move t to made"))
    run.run!
    run.records[1].reason.should be_nil
    run.status.done?.should be_true
    host.wrote.size.should eq 2 * DEPTH_ITEMS
  end

  # Predicted: every write is made at the same place on the stack. Gone
  # through a call inside a call, each would be made further from the last,
  # and a list long enough would still close burl.
  it "goes through it at one depth" do
    {DEPTH_LAST, DEPTH_MIDDLE}.each do |verbs|
      host = DepthHost.new(DEPTH_ITEMS)
      depth_run(host, "Log each of new", verbs).run!
      host.depths.size.should eq DEPTH_ITEMS
      (host.depths.max - host.depths.min).should be < 4096
    end
  end

  # Predicted: the last item fails first, since it is written first, so
  # nothing is kept; the first item fails last, and nothing is kept either.
  it "keeps nothing when an item fails" do
    {0, DEPTH_ITEMS - 1}.each do |at|
      host = DepthHost.new(DEPTH_ITEMS)
      host.stuck = "Task #{at} +home"
      run = depth_run(host, "Log each of new", DEPTH_MIDDLE)
      run.run!
      run.status.failed?.should be_true
      host.wrote.should be_empty
      run.records[1].reason.not_nil!.should end_with "Task #{at} +home cannot move"
      run.records[1].leaves.count(&.outcome.not_kept?).should eq DEPTH_ITEMS - 1 - at
    end
  end

  # Predicted: a read after the call on the rest waits on that call's line
  # for a note any item under it writes, on its own step's line for a note
  # written after the call, and on none for a note nothing writes.
  it "reads after the call on the rest wait on its line" do
    steps = "  Log each of others\n  Tasks of [[Today]] as before\n  Move t to [[Today]]\n  Tasks of [[Today]] as moved\n  Tasks of [[Log]] as still"
    run = depth_run(DepthHost.new(3), "Log each of new", depth_verb(steps))
    node = run.compile[1].as(BurlRecipe::Run::Plan::Unrolled)
    node.passes[0..1].each do |pass|
      call = pass.plan.index! { |inner| inner.is_a?(BurlRecipe::Run::Plan::Call) }
      line = pass.plan[call].as(BurlRecipe::Run::Plan::Call).step.line
      after = pass.plan[(call + 1)..]
      after[0].as(BurlRecipe::Run::Plan::Deferred).waits_on.should eq line
      after[2].as(BurlRecipe::Run::Plan::Deferred).waits_on.should eq line + 2
      after[3].should be_a(BurlRecipe::Run::Plan::Read)
    end
  end
end

# A clause for a list that calls itself is marked unless its list gets
# shorter at every call (SPEC 3, *Going through a list*). `forms` below are
# the steps of that clause, whose list is `ts`.
private DEPTH_ENDS = {
  "the rest of its list"             => "  Decompose ts as t and others\n  Log each of t\n  Log each of others",
  "the rest after a name held empty" => "  Decompose ts as _ and others\n  Log each of others",
  "a rest of the rest"               => "  Decompose ts as t and others\n  Log each of t\n  Decompose others as u and more\n  Log each of u\n  Log each of more",
  "three at a time"                  => "  Decompose ts as t and u and others\n  Log each of t\n  Log each of u\n  Log each of others",
  "the rest of the open ones"        => "  Tasks of ts with status \"open\" as open\n  Decompose open as t and others\n  Log each of t\n  Log each of others",
  "a filter that splits"             => "  Tasks of ts with status \"open\" as t and others\n  Log each of t\n  Log each of others",
  "the rest of the first few"        => "  First 3 of ts as t and others\n  Log each of t\n  Log each of others",
}
private DEPTH_ENDLESS = {
  "the rest of a list it reads"    => "  Tasks of [[Inbox]] as again\n  Decompose again as t and others\n  Log each of t\n  Log each of others",
  "the same, before its last step" => "  Tasks of [[Inbox]] as again\n  Decompose again as t and others\n  Log each of others\n  Log each of t",
  "a read that splits"             => "  Tasks of [[Inbox]] as t and others\n  Log each of t\n  Log each of others",
  "one it reads, beside its own"   => "  Decompose ts as t and mine\n  Tasks of [[Inbox]] not in [[Today]] as u and others\n  Log each of t\n  Log each of u\n  Log each of others",
  # Epic RECIPES 2: the notes of a list of tasks hold every task of theirs.
  "all tasks of its tasks' notes" => "  Notes of ts as pages\n  Tasks of pages as t and others\n  Log each of t\n  Log each of others",
}

private def depth_clause(steps : String) : String
  "\n\nVerb: Log each of {t: task}\n  Doc: Logs one task.\n  t: the task\n  Add a row to [[Log]] from t\n\n" \
  "Verb: Log each of {ts: tasks}\n  Doc: Logs some.\n  ts: the tasks\n#{steps}\n\n" \
  "Verb: Log each of {ts: no tasks}\n  Doc: Nothing is left.\n  ts: the tasks"
end

describe "ending a preview from outside" do
  # Predicted: the hook is called once an item while the list is planned and
  # once more while what each item changes is read, and raising in it ends
  # the preview at that item, in either part.
  it "is possible at each item, while planning and while reading the changes" do
    calls = 0
    run = depth_run(DepthHost.new(50), "Log each of new", DEPTH_LAST)
    run.each_item = -> { calls += 1; nil }
    run.preview
    calls.should eq 100
    {3, 70}.each do |last|
      calls = 0
      run = depth_run(DepthHost.new(50), "Log each of new", DEPTH_LAST)
      run.each_item = -> { (calls += 1) == last ? raise("ended") : nil }
      expect_raises(Exception, "ended") { run.preview }
      calls.should eq last
    end
  end
end

# Asks `run` for room `times` times before there is none, and counts.
private def depth_room(run : BurlRecipe::Run, times : Int32) : Array(Int32)
  asked = [0]
  run.room = -> { (asked[0] += 1) <= times }
  asked
end

private DEPTH_TWICE = depth_verb("  Log each of others\n  Log each of t\n  Log each of others")

describe "a list that needs more memory than there is" do
  # Predicted: thirty items gone through twice each are a thousand million
  # passes. The preview stops at the one that finds no room, asks no more,
  # shows no item, and says why.
  it "stops the preview, which says so" do
    host = DepthHost.new(30)
    host.left = 1000
    run = depth_run(host, "Log each of new", DEPTH_TWICE)
    asked = depth_room(run, 200)
    sight = run.preview[1]
    {sight.reason, sight.passes.size, sight.changes.size}.should eq({"would fail: #{BurlRecipe::Run::NO_ROOM}", 0, 0})
    asked[0].should eq 201
    host.wrote.should be_empty
  end

  # Predicted: compiled at the start and again when it is come to, it is
  # still asked for room once past the end, and writes nothing.
  it "fails the run before it writes, and does not fill the memory twice" do
    host = DepthHost.new(30)
    host.left = 1000
    run = depth_run(host, "Log each of new", DEPTH_TWICE)
    asked = depth_room(run, 200)
    run.run!
    {run.status.failed?, run.records[1].reason}.should eq({true, BurlRecipe::Run::NO_ROOM})
    asked[0].should eq 201
    host.wrote.should be_empty
  end

  # Predicted: each of four items is asked for once as it is compiled and
  # once as it is written. With room for all but the last two, the second
  # list takes back what it wrote and the first keeps its four.
  it "takes back what the list wrote, and keeps the lines before it" do
    host = DepthHost.new(4)
    run = depth_run(host, "Log each of new\n  Log each of new", DEPTH_LAST)
    depth_room(run, 14)
    until run.finished?
      run.step!
    end
    run.records.map(&.reason).should eq [nil, nil, BurlRecipe::Run::NO_ROOM]
    run.records[1].outcome.written?.should be_true
    host.wrote.size.should eq 4
    run.frames.size.should eq 1
    run.undo!
    host.wrote.should be_empty
  end

  # Predicted: a list inside another list's item is not stopped on its own,
  # since the outer one writes all of its items or none.
  it "stops the outermost list" do
    host = DepthHost.new(3)
    run = depth_run(host, "Nest each of new", DEPTH_INSIDE)
    depth_room(run, 17)
    run.run!
    run.records[1].reason.should eq BurlRecipe::Run::NO_ROOM
    host.wrote.should be_empty
  end

  # Predicted: the outer list asks for no room itself, so only the inner one
  # finds none. The recipe's own line says why, not a line of the verb.
  it "stops the outermost list in the preview too" do
    run = depth_run(DepthHost.new(3), "Nest each of new", DEPTH_HANDS)
    depth_room(run, 1)
    sight = run.preview[1]
    {sight.reason, sight.passes.size, sight.changes.size}.should eq({"would fail: #{BurlRecipe::Run::NO_ROOM}", 0, 0})
  end
end

describe "a verb that would never end" do
  # Predicted: no mark, and each runs to its end.
  it "is not one whose list gets shorter at every call" do
    DEPTH_ENDS.each do |form, steps|
      depth_marks(depth_clause(steps)).should eq([] of String), form
      # Six open tasks: a whole number of twos and of ones.
      run = depth_run(DepthHost.new(6), "Log each of new", depth_clause(steps))
      run.run!
      {form, run.records[1].reason}.should eq({form, nil})
    end
  end

  # Predicted: the call is marked with the words burl has for a verb that
  # calls itself, on that step. Before, none was marked, and the first went
  # round until memory was full.
  it "is marked when it goes on with a list it reads for itself" do
    DEPTH_ENDLESS.each do |form, steps|
      {form, depth_marks(depth_clause(steps))}.should eq({form, [
        "Cycle: Log each of (tasks) calls itself here. A verb may call itself only to go on with the rest of a list.",
      ]})
    end
  end

  # Predicted: no mark, though the work doubles with every item (Paul,
  # 2026-12-22: "Allowed, with no mark, as today"). Four items move once
  # for the first, twice for the second, and so on: 15 times.
  it "is not one that goes on with the rest twice" do
    verbs = depth_clause("  Decompose ts as t and others\n  Log each of others\n  Log each of t\n  Log each of others")
    depth_marks(verbs).should be_empty
    host = DepthHost.new(4)
    depth_run(host, "Log each of new", verbs).preview[1].changes.size.should eq 15
    run = depth_run(host, "Log each of new", verbs)
    run.run!
    run.records[1].reason.should be_nil
    host.wrote.size.should eq 15
  end

  # Predicted: the verbs of the notebook's design notes, the guide and the
  # demo that go through a list keep having no mark.
  it "is none of the verbs written so far" do
    host = DepthHost.new(1)
    resolve = ->(ref : BurlMd::WikiLinks::Ref) { host.resolve(ref) }
    built_ins = [
      BurlRecipe::Signature.new("Use {n: note}", "use.note", nil, BurlRecipe::Origin::BuiltIn),
      BurlRecipe::Signature.new("Use {t: task}", "use.task", nil, BurlRecipe::Origin::BuiltIn),
      BurlRecipe::Signature.new("Use {r: row}", "use.row", nil, BurlRecipe::Origin::BuiltIn),
      BurlRecipe::Signature.new("Use {f: attachment}", "use.file", nil, BurlRecipe::Origin::BuiltIn),
    ]
    {
      {"File {items: tasks} into {dest: note}", "items", "File task into dest", "File others into dest", "task"},
      {"Make pages for {team: rows} under {parent: note}", "team", "Make pages for person under parent", "Make pages for others under parent", "person"},
      {"Move each of {files: attachments} to {dest: note}", "files", "Move each of file to dest", "Move each of others to dest", "file"},
      {"List {pages: notes} in section {s: text} of {parent: note}", "pages", "List page in section s of parent", "List others in section s of parent", "page"},
      {"Log {ts: tasks}", "ts", "Log t", "Log others", "t"},
      {"Archive all of {projects: notes}", "projects", "Archive all of project", "Archive all of others", "project"},
    }.each do |pattern, list, one, rest, item|
      slots = pattern.scan(/\{(\w+): (\w+)\}/)
      metas = slots.map { |slot| "  #{slot[1]}: a slot\n" }.join
      kind = slots[0][2]
      own = pattern.sub(": #{kind}}", ": #{kind.rchop('s')}}").sub("{#{list}:", "{#{item}:")
      body = "Verb: #{own}\n  Doc: One.\n#{metas.sub("  #{list}:", "  #{item}:")}  Use #{item}\n\n" \
             "Verb: #{pattern}\n  Doc: Some.\n#{metas}  Decompose #{list} as #{item} and others\n  #{one}\n  #{rest}\n\n" \
             "Verb: #{pattern.sub(": #{kind}}", ": no #{kind}}")}\n  Doc: None.\n#{metas}".chomp
      vocabulary = BurlRecipe::Vocabulary.new([{9_i64, "V", body}], resolve, built_ins)
      marks = BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 9_i64, title: "V").run.reject(&.info).map(&.message)
      {pattern, marks}.should eq({pattern, [] of String})
    end
  end

  # Predicted: were such a verb planned all the same, the preview and the
  # run stop at the first call whose list did not get shorter, with the
  # mark's words, and nothing is written.
  it "stops when it is planned as a call on the rest all the same" do
    said = "A verb may call itself only to go on with the rest of a list."
    host = DepthHost.new(3)
    host.left = 100
    depth_unshorter(host).preview[1].reason.not_nil!.should end_with said
    run = depth_unshorter(host)
    run.run!
    run.status.failed?.should be_true
    run.records[1].reason.not_nil!.should end_with said
    host.wrote.should be_empty
  end

  # Predicted: the same for one whose calls wait on a note the step before
  # makes, so that the run compiles each only when it comes to it.
  it "stops in the run when each call is compiled as it is come to" do
    host = DepthHost.new(3)
    host.left = 100
    run = depth_unshorter(host, "Chain new after [[Today]]", depth_waiting("  Chain others after made\n  Move t to made"))
    run.run!
    run.status.failed?.should be_true
    run.records[1].reason.not_nil!.should end_with "A verb may call itself only to go on with the rest of a list."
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
