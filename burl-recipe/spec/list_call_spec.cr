require "./spec_helper"

# Plan 430, RL8 unit 3a: a verb goes through a list one item at a time. Its
# clause for a list does one item and goes on with the rest; the compile
# pass picks the clause by the list's count, and the whole call writes all
# of its items or none (Paul, REVIEW 2468 item 4: "A list call writes all
# or none, everywhere").
#
# Notes of todo.txt lines, and two one-item verbs: task.move_one moves a
# task to the end of a note, and row.add_one adds a line naming it to a
# note. A task whose text holds "stuck" cannot move. A write window puts
# every note back when its block raises, as the backend's does.
private class ListHost < BurlRecipe::Run::Host
  getter notes = {} of Int64 => {String, Array(String)}

  def initialize(notes : Hash(String, {Int64, Array(String)}))
    notes.each { |title, (id, lines)| @notes[id] = {title, lines} }
  end

  def lines(id : Int64) : Array(String)
    @notes[id][1]
  end

  def collection(note : Int64, kind : BurlRecipe::Kind) : BurlRecipe::Run::Value
    BurlRecipe::Tasks.new(lines(note).compact_map { |raw| BurlRecipe::TaskSets.task(note, raw) })
  end

  def verb?(verb : String) : Bool
    {"task.move_one", "row.add_one"}.includes?(verb)
  end

  private def task(args : JSON::Any) : BurlRecipe::Task
    BurlRecipe::Task.from_json_any(args["t"]).not_nil!
  end

  def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
    t, to = task(args), args["n"].as_i64
    raise BurlRecipe::Refused.new("#{t.text} cannot move") if t.text.includes?("stuck")
    return BurlRecipe::Preview.new([] of BurlRecipe::Change, [] of String) if verb == "task.move_one" && lines(to).includes?(t.line)
    BurlRecipe::Preview.new([BurlRecipe::Change.new(to, "body", nil, t.text)], [] of String)
  end

  def run(verb : String, args : JSON::Any) : BurlRecipe::Done
    t, to = task(args), args["n"].as_i64
    raise BurlRecipe::Refused.new("#{t.text} cannot move") if t.text.includes?("stuck")
    before = {t.note.to_s => lines(t.note).dup, to.to_s => lines(to).dup}
    if verb == "task.move_one"
      lines(t.note).delete(t.line)
      lines(to) << t.line
    else
      lines(to) << t.text
    end
    BurlRecipe::Done.new(to, JSON.parse({"wrote" => {to.to_s => "h"}, "data" => before}.to_json))
  end

  def undo(verb : String, undo : JSON::Any) : Nil
    undo["data"].as_h.each { |id, rows| @notes[id.to_i64] = {@notes[id.to_i64][0], rows.as_a.map(&.as_s)} }
  end

  def check!(wrote : JSON::Any) : Nil
  end

  def atomically(& : ->) : Nil
    saved = @notes.transform_values { |(title, rows)| {title, rows.dup} }
    begin
      yield
    rescue ex
      @notes = saved
      raise ex
    end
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

private def list_host(inbox = ["Buy stamps +home", "Call plumber +home", "Read a book +fun"]) : ListHost
  ListHost.new({"Inbox" => {1_i64, inbox}, "Today" => {2_i64, ["Walk +health"]}, "Filed" => {3_i64, [] of String}})
end

private def list_built_ins : Array(BurlRecipe::Signature)
  [
    BurlRecipe::Signature.new("Move {t: task} to {n: note}", "task.move_one", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Add a row to {n: note} from {t: task}", "row.add_one", nil, BurlRecipe::Origin::BuiltIn),
  ]
end

private def list_vocabulary(host : ListHost, verbs : Array({Int64, String, String})) : BurlRecipe::Vocabulary
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { host.resolve(ref) }
  BurlRecipe::Vocabulary.new(verbs, resolve, list_built_ins)
end

private def list_run(host : ListHost, verbs : Array({Int64, String, String}), body : String) : BurlRecipe::Run
  vocabulary = list_vocabulary(host, verbs)
  reads = BurlRecipe::Calls.step_reads(body, vocabulary)
  steps = BurlRecipe::Run.planned(reads.select(&.block.== 1), reads, vocabulary, nil)
  BurlRecipe::Run.new(host, steps, Time.utc(2026, 12, 19))
end

# A note's marks that are problems, by line.
private def list_marks(host : ListHost, verbs : Array({Int64, String, String}), id : Int64) : Array({Int32, String})
  vocabulary = list_vocabulary(host, verbs)
  body = verbs.find! { |v| v[0] == id }[2]
  title = verbs.find! { |v| v[0] == id }[1]
  BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), id, title: title).run
    .reject(&.info).map { |p| {p.line, p.message} }
end

private LIST_FILE = {
  7_i64, "File",
  "Verb: File {task: task} into {dest: note}\n" \
  "  Doc: Moves one task and logs it.\n" \
  "  task: the task\n" \
  "  dest: where it goes\n" \
  "  Move task to dest\n" \
  "  Add a row to [[Filed]] from task\n" \
  "\n" \
  "Verb: File {items: tasks} into {dest: note}\n" \
  "  Doc: Files the first, then the rest.\n" \
  "  items: the tasks\n" \
  "  dest: where they go\n" \
  "  Decompose items as task and others\n" \
  "  File task into dest\n" \
  "  File others into dest\n" \
  "\n" \
  "Verb: File {items: no tasks} into {dest: note}\n" \
  "  Doc: Nothing is left.\n" \
  "  items: the tasks\n" \
  "  dest: where they go",
}

# AC 4a: Log goes on with the rest first, then logs its own task, so the
# rows are added from the last task back.
private LIST_LOG = {
  8_i64, "Log",
  "Verb: Log {t: task}\n" \
  "  Doc: Moves one task.\n" \
  "  t: the task\n" \
  "  Move t to [[Today]]\n" \
  "\n" \
  "Verb: Log {ts: tasks}\n" \
  "  Doc: Logs the rest first, then this one.\n" \
  "  ts: the tasks\n" \
  "  Decompose ts as t and others\n" \
  "  Log t\n" \
  "  Log others\n" \
  "  Add a row to [[Filed]] from t\n" \
  "\n" \
  "Verb: Log {ts: no tasks}\n" \
  "  Doc: Nothing is left.\n" \
  "  ts: the tasks",
}

private LIST_RECIPE = "Recipe: File the new tasks\n  Tasks of [[Inbox]] with status \"open\" as new\n  File new into [[Today]]"

describe "BurlRecipe, a verb that goes through a list" do
  # AC 6: the call on the rest is not marked, nor is the recipe.
  it "marks nothing on a verb that goes on with the rest, or on the recipe calling it" do
    host = list_host
    list_marks(host, [LIST_FILE], 7_i64).should be_empty
    vocabulary = list_vocabulary(host, [LIST_FILE])
    BurlRecipe::Linter.new(LIST_RECIPE, vocabulary, BurlRecipe::Graph.new(vocabulary), 1_i64, title: "R").run
      .reject(&.info).should be_empty
  end

  # AC 1: three tasks are moved in order, and three rows added in order.
  it "files each task in order" do
    host = list_host
    run = list_run(host, [LIST_FILE], LIST_RECIPE)
    run.run!
    run.status.done?.should be_true
    host.lines(1_i64).should be_empty
    host.lines(2_i64).should eq ["Walk +health", "Buy stamps +home", "Call plumber +home", "Read a book +fun"]
    host.lines(3_i64).should eq ["Buy stamps +home", "Call plumber +home", "Read a book +fun"]
  end

  # AC 2's count: the preview is the run's steps, three tasks moved and
  # three rows added, and nothing written.
  it "previews each item once, writing nothing" do
    host = list_host
    sight = list_run(host, [LIST_FILE], LIST_RECIPE).preview[1]
    sight.reason.should be_nil
    sight.changes.count(&.note_id.== 2_i64).should eq 3
    sight.changes.count(&.note_id.== 3_i64).should eq 3
    host.lines(2_i64).should eq ["Walk +health"]
  end

  # The plan groups the passes: one per task, then the empty clause.
  it "unrolls a list call into one pass per item, then the empty clause" do
    host = list_host
    node = list_run(host, [LIST_FILE], LIST_RECIPE).compile[1].as(BurlRecipe::Run::Plan::Unrolled)
    node.passes.size.should eq 3
    node.done.plan.should be_empty
  end

  # AC 5: an empty Inbox reaches the empty clause, which changes nothing.
  it "runs the empty clause for an empty list" do
    host = list_host([] of String)
    run = list_run(host, [LIST_FILE], LIST_RECIPE)
    run.run!
    run.status.done?.should be_true
    run.records[1].outcome.already_done?.should be_true
    host.lines(2_i64).should eq ["Walk +health"]
    host.lines(3_i64).should be_empty
  end

  # AC 4a: steps after the call on the rest run from the last task back.
  it "runs the steps after the call on the rest from the last item back" do
    host = list_host
    run = list_run(host, [LIST_LOG], "Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as new\n  Log new")
    run.run!
    run.status.done?.should be_true
    host.lines(3_i64).should eq ["Read a book +fun", "Call plumber +home", "Buy stamps +home"]
  end

  # REVIEW 2468 item 4: the second task fails, so nothing of the call is
  # kept, the first task's move included, and the record names the task.
  it "writes all of a list call's items or none" do
    host = list_host(["Buy stamps +home", "Call plumber stuck", "Read a book +fun"])
    run = list_run(host, [LIST_FILE], LIST_RECIPE)
    run.run!
    run.status.failed?.should be_true
    host.lines(1_i64).should eq ["Buy stamps +home", "Call plumber stuck", "Read a book +fun"]
    host.lines(2_i64).should eq ["Walk +health"]
    host.lines(3_i64).should be_empty
    run.records[1].reason.not_nil!.should contain "Call plumber stuck cannot move"
    run.wrote?.should be_false
    run.records[1].leaves.count(&.outcome.not_kept?).should eq 2
  end

  # AC 10: one undo takes back every task and every row.
  it "undoes the whole list call" do
    host = list_host
    run = list_run(host, [LIST_FILE], LIST_RECIPE)
    run.run!
    run.undo!
    host.lines(1_i64).should eq ["Buy stamps +home", "Call plumber +home", "Read a book +fun"]
    host.lines(2_i64).should eq ["Walk +health"]
    host.lines(3_i64).should be_empty
  end

  # REVIEW 2468 items 4 and 10, frame rl8-10 (RL8 unit 3b2): step into on a
  # list call pauses at it, read-only, and writes nothing; it enters no
  # frame, since nothing pauses per item.
  it "pauses at a list call on step into, writing nothing" do
    host = list_host
    run = list_run(host, [LIST_FILE], LIST_RECIPE)
    run.step!
    run.step_into!.should be_true
    run.looking.should be(run.records[1])
    run.frames.size.should eq 1
    run.status.paused?.should be_true
    run.records[1].outcome.pending?.should be_true
    host.lines(1_i64).size.should eq 3
    host.lines(2_i64).should eq ["Walk +health"]
    host.lines(3_i64).should be_empty
  end

  # Frame rl8-10's WHAT STEP DOES NOW: step, after step into, runs the
  # whole list as one write and pauses after the call.
  it "runs the list call whole on the step after step into" do
    host = list_host
    run = list_run(host, [LIST_FILE], LIST_RECIPE)
    run.step!
    run.step_into!
    run.step!.should be_true
    run.looking.should be_nil
    run.records[1].outcome.written?.should be_true
    host.lines(1_i64).should be_empty
    host.lines(3_i64).size.should eq 3
  end

  # ...and so does continue, and a second step into.
  it "runs the list call whole on continue or a second step into" do
    {:continue, :step_into}.each do |next_move|
      host = list_host
      run = list_run(host, [LIST_FILE], LIST_RECIPE)
      run.step!
      run.step_into!
      next_move == :continue ? run.run! : run.step_into!
      run.looking.should be_nil
      host.lines(3_i64).size.should eq 3
    end
  end

  # Stop while looking: the list call never ran, so nothing of it is
  # written.
  it "writes nothing of a list call stopped while step into shows it" do
    host = list_host
    run = list_run(host, [LIST_FILE], LIST_RECIPE)
    run.step!
    run.step_into!
    run.stop!
    run.looking.should be_nil
    run.status.stopped?.should be_true
    run.wrote?.should be_false
    host.lines(1_i64).size.should eq 3
    host.lines(3_i64).should be_empty
  end
end

describe "BurlRecipe, the loops a verb may not make" do
  # A note's own File, written after the recipe: its clause for an empty
  # list differs from its clause for a list only by `no`, which tells the
  # two apart, so neither is marked as the other's twin.
  it "does not mark a private verb's clause for an empty list as a twin of its list clause" do
    host = list_host
    body = LIST_RECIPE + "\n\n" + LIST_FILE[2]
    vocabulary = list_vocabulary(host, [] of {Int64, String, String})
    BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 1_i64, title: "R").run
      .reject(&.info).map(&.message).should be_empty
  end

  it "marks a verb that calls itself with its whole list" do
    file = {7_i64, "File", LIST_FILE[2].sub("  File others into dest", "  File items into dest")}
    list_marks(list_host, [file], 7_i64).should contain(
      {14, "File calls itself with items, the same list, so it would never end. Go on with the rest: File others into dest."})
  end

  it "marks a verb whose one-task clause calls its list clause" do
    file = {7_i64, "File", LIST_FILE[2].sub("  Add a row to [[Filed]] from task", "  Tasks of dest with status \"open\" as more\n  File more into dest")}
    list_marks(list_host, [file], 7_i64).should contain(
      {7, "Cycle: File (one task) calls File (tasks) here, and File (tasks) calls File (one task) (line 14). A verb may call itself only to go on with the rest of a list."})
  end

  it "marks a verb that goes on with the rest through another verb" do
    file = {7_i64, "File", LIST_FILE[2].sub("  File others into dest", "  Relay others into dest")}
    relay = {9_i64, "Relay",
             "Verb: Relay {items: tasks} into {dest: note}\n  Doc: Hands the rest back.\n  items: the tasks\n  dest: where\n  File items into dest"}
    list_marks(list_host, [file, relay], 7_i64).should contain(
      {14, "Cycle: File calls Relay (here), and Relay calls File (Relay, line 5). A verb may call itself only to go on with the rest of a list, and only directly."})
  end
end

describe "BurlRecipe, the preview of a list call (RL8 unit 3b1)" do
  # Frame rl8-06: the call previews as one group, a pass per item, each
  # with its label and what its steps would change.
  it "previews a list call as one pass per item, labeled, with each item's changes" do
    host = list_host
    sight = list_run(host, [LIST_FILE], LIST_RECIPE).preview[1]
    sight.list_call.should be_true
    sight.passes.map(&.label).should eq ["Buy stamps +home", "Call plumber +home", "Read a book +fun"]
    sight.passes.map(&.word).uniq.should eq ["task"]
    sight.passes.map(&.before.map(&.verb)).should eq [["task.move_one", "row.add_one"]] * 3
    sight.passes.map(&.before.flat_map(&.changes).map(&.note_id)).should eq [[2_i64, 3_i64]] * 3
    sight.passes.all?(&.after.empty?).should be_true
  end

  # AC 4a: steps after the call on the rest are kept apart, so the preview
  # can list them from the last item back.
  it "keeps the changes of steps after the call on the rest apart" do
    host = list_host
    sight = list_run(host, [LIST_LOG], "Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as new\n  Log new").preview[1]
    sight.passes.map(&.before.flat_map(&.changes).map(&.note_id)).should eq [[2_i64]] * 3
    sight.passes.map(&.after.flat_map(&.changes).map(&.note_id)).should eq [[3_i64]] * 3
  end

  it "previews an empty list as a list call with no passes" do
    host = list_host([] of String)
    sight = list_run(host, [LIST_FILE], LIST_RECIPE).preview[1]
    sight.list_call.should be_true
    sight.passes.should be_empty
  end

  # Frame rl8-07: the compile says each item as it counts it, with the
  # call's line, the count so far, and the item's changes.
  it "reports each item as the compile counts it" do
    host = list_host
    run = list_run(host, [LIST_FILE], LIST_RECIPE)
    heard = [] of {Int32, Int32, String, Int32}
    run.progress = ->(line : Int32, count : Int32, label : String, _word : String, said : Array(BurlRecipe::Run::Said)) do
      heard << {line, count, label, said.flat_map(&.changes).size}
      nil
    end
    run.preview
    heard.should eq [{3, 1, "Buy stamps +home", 2}, {3, 2, "Call plumber +home", 2}, {3, 3, "Read a book +fun", 2}]
  end
end
