require "./spec_helper"

# Plan 430, RL8 unit 1: preview is a compile pass (Paul, 2026-12-10: "We
# have an IR so i imagine preview almost like a compile"). The pass makes a
# plan of nodes, the preview draws it, and a run compiles again when it
# starts and then follows its own plan.
#
# The host holds todo.txt notes and one verb, tasks.move_one, which moves each
# task given to it to the end of a note. It counts its reads, so a spec can
# tell a value read when the run started from one read again later.
private class CompileHost < BurlRecipe::Run::Host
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
    verb.in?("tasks.move_one", "spec.mark")
  end

  def spot(value : BurlRecipe::Run::Value) : BurlRecipe::Run::Spot
    task = value.as(BurlRecipe::Task)
    BurlRecipe::Run::Spot.new(task.note, BurlRecipe::Kind::Task, task.line, [task.line], [task.line])
  end

  # The lines the words of a place match, each by its text.
  def find(ask : BurlRecipe::Run::Ask) : Array(BurlRecipe::Run::Spot)
    glob = ask.words.not_nil!.glob
    lines(ask.note).select { |line| glob.matches?(line) }
      .map { |line| BurlRecipe::Run::Spot.new(ask.note, BurlRecipe::Kind::Line, line, [line], [line]) }
  end

  private def task_and_target(args : JSON::Any) : {BurlRecipe::Task, Int64}
    {BurlRecipe::Task.from_json_any(args["t"]).not_nil!, args["n"].as_i64}
  end

  def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
    if verb == "spec.mark"
      spot = BurlRecipe::Run::Spot.from_json_any(args["p"]).not_nil!
      return BurlRecipe::Preview.new([BurlRecipe::Change.new(spot.note, "body", spot.line, "marked")], [] of String)
    end
    task, to = task_and_target(args)
    none = [] of BurlRecipe::Change
    return BurlRecipe::Preview.new(none, [] of String) if lines(to).any? { |l| BurlRecipe::TaskSets.text(l) == task.text }
    BurlRecipe::Preview.new([BurlRecipe::Change.new(to, "body", nil, task.line)], [] of String)
  end

  def run(verb : String, args : JSON::Any) : BurlRecipe::Done
    task, to = task_and_target(args)
    before = {task.note.to_s => lines(task.note).dup, to.to_s => lines(to).dup}
    lines(task.note).delete(task.line)
    lines(to) << task.line
    BurlRecipe::Done.new(to, JSON.parse({"wrote" => {to.to_s => "h"}, "data" => before}.to_json))
  end

  def undo(verb : String, undo : JSON::Any) : Nil
    undo["data"].as_h.each { |id, rows| @notes[id.to_i64] = {@notes[id.to_i64][0], rows.as_a.map(&.as_s)} }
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

private def compile_host : CompileHost
  CompileHost.new({
    "Inbox" => {1_i64, ["Buy stamps +home", "Call plumber +home"]},
    "Today" => {2_i64, ["Walk +health"]},
    "Week"  => {3_i64, [] of String},
  })
end

private def compile_run(host : CompileHost, body : String) : BurlRecipe::Run
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { host.resolve(ref) }
  # The host's step for one task; burl's own Move (`Stdlib`) goes through
  # a list with it (plan 430, RL8 unit 4b1).
  built_ins = [
    BurlRecipe::Signature.new("Move {t: task} to {n: note}", "tasks.move_one", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Mark {p: text}", "spec.mark", nil, BurlRecipe::Origin::BuiltIn,
      shapes: {"p" => BurlRecipe::Shape::Place}),
  ]
  vocabulary = BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, built_ins)
  reads = BurlRecipe::Calls.step_reads(body, vocabulary)
  top = BurlRecipe::Parser.note(body).export.not_nil!.line
  steps = BurlRecipe::Run.planned(reads.select(&.block.== top), reads, vocabulary, nil)
  BurlRecipe::Run.new(host, steps, Time.utc(2026, 12, 19))
end

# Line 3 writes Today, and line 4 reads it (AC 8).
private READ_AFTER_WRITE = "Recipe: R\n" \
                           "  Tasks of [[Inbox]] with status \"open\" as inbox\n" \
                           "  Move inbox to [[Today]]\n" \
                           "  Tasks of [[Today]] with status \"open\" as today_tasks\n" \
                           "  Move today_tasks to [[Week]]"

describe "BurlRecipe::Run, preview as a compile pass" do
  # Predicted (AC 8, frame rl8-08): Today is written by line 3, so the
  # read on line 4 cannot be known before the run, and neither can line 5,
  # which reads what line 4 binds. Both wait on line 3, not on Today's old
  # tasks. Nothing is written.
  it "previews a read of a note an earlier step writes as known once that step has run" do
    host = compile_host
    sights = compile_run(host, READ_AFTER_WRITE).preview
    sights[0].reason.should be_nil
    sights[1].reason.should be_nil
    sights[2].reason.should eq "known once line 3 has run"
    sights[2].bound.should be_nil
    sights[3].reason.should eq "known once line 3 has run"
    host.lines(2_i64).should eq ["Walk +health"]
    host.lines(3_i64).should be_empty
  end

  # Predicted: line 3 writes Today, so a place not found there yet waits on
  # it. One found there now is previewed as it is, and one in a note nothing
  # writes would fail.
  it "waits on the step that writes a note before saying a place in it is not there" do
    sights = compile_run(compile_host, "Recipe: R\n  Tasks of [[Inbox]] as inbox\n  Move inbox to [[Today]]\n" \
                                       "  Mark line like \"Buy *\" in [[Today]]\n  Mark line like \"Walk *\" in [[Today]]\n" \
                                       "  Mark line like \"Buy *\" in [[Week]]").preview
    sights[2].reason.should eq "known once line 3 has run"
    sights[3].reason.should be_nil
    sights[4].reason.should eq %(would fail: there is no line like "Buy *" in Week)
  end

  # Predicted: a list is a place while it holds one thing (Paul,
  # 2026-12-21, REVIEW 2890), and says how many it holds when it does not.
  it "takes a list of one as a place, and stops at none or two" do
    sights = compile_run(compile_host, "Recipe: R\n  Tasks of [[Today]] as one\n  Mark one\n  Tasks of [[Inbox]] as two\n" \
                                       "  Mark two\n  Tasks of [[Week]] as none\n  Mark none").preview
    sights[1].reason.should be_nil
    sights[3].reason.should eq "would fail: two has 2 tasks, and a place is one thing"
    sights[5].reason.should eq "would fail: none has 0 tasks, and a place is one thing"
  end

  # The absence control: a read of a note no earlier step writes is read
  # in the preview, and the step after it previews with its value.
  it "reads a note no earlier step writes" do
    host = compile_host
    body = "Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as inbox\n  Move inbox to [[Week]]\n" \
           "  Tasks of [[Today]] with status \"open\" as today_tasks\n  Move today_tasks to [[Week]]"
    sights = compile_run(host, body).preview
    sights[2].reason.should be_nil
    sights[2].bound.as(BurlRecipe::Tasks).items.map(&.text).should eq ["Walk +health"]
    sights[3].passes.map(&.label).should eq ["Walk +health"]
  end

  # The plan is a union of node kinds: a read, a write, and a step that
  # waits.
  it "makes a plan of reads, writes and waits" do
    plan = compile_run(compile_host, READ_AFTER_WRITE).compile
    plan[0].should be_a BurlRecipe::Run::Plan::Read
    # Moving a list is a list call since RL8 unit 4b1 (burl's own Move).
    plan[1].should be_a BurlRecipe::Run::Plan::Unrolled
    BurlRecipe::Run::Plan.writes(plan[1]).uniq.should eq [2_i64]
    plan[2].as(BurlRecipe::Run::Plan::Deferred).waits_on.should eq 3
    plan[3].as(BurlRecipe::Run::Plan::Deferred).waits_on.should eq 3
  end

  # Predicted: the run reads Today when it reaches line 4, after line 3
  # has moved both tasks there, so all three of Today's tasks reach Week.
  # A run that read line 4 when it started would carry only Walk.
  it "reads a step that waited when the run reaches it" do
    host = compile_host
    run = compile_run(host, READ_AFTER_WRITE)
    run.run!
    run.status.done?.should be_true
    run.records[2].bindings["today_tasks"].as(BurlRecipe::Tasks).items.map(&.text)
      .should eq ["Walk +health", "Buy stamps +home", "Call plumber +home"]
    host.lines(3_i64).should eq ["Walk +health", "Buy stamps +home", "Call plumber +home"]
  end

  # Predicted (edge 2 of the form A ruling): a task added to the Inbox
  # after the preview is moved too, because the run compiles again when it
  # starts rather than following the preview's plan.
  it "compiles again when the run starts" do
    host = compile_host
    body = "Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as inbox\n  Move inbox to [[Today]]"
    run = compile_run(host, body)
    run.preview[1].passes.size.should eq 2
    host.lines(1_i64) << "Water plants +home"
    run.run!
    host.lines(2_i64).should eq ["Walk +health", "Buy stamps +home", "Call plumber +home", "Water plants +home"]
  end

  # Predicted: line 5's call waits on line 3, so the run's start cannot
  # compile it, but it still lists its one step, as step-through says "a
  # verb note, 1 step" before it. Entered, it is compiled then, and moves
  # all three of Today's tasks to Week.
  it "lists the steps of a call that waits, and compiles them when the run enters it" do
    host = compile_host
    body = "Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as inbox\n  Move inbox to [[Today]]\n" \
           "  Tasks of [[Today]] with status \"open\" as today_tasks\n  Carry today_tasks to [[Week]]\n\n" \
           "Verb: Carry {items: tasks} to {dest: note}\n  Doc: Moves tasks.\n  items: the tasks\n  dest: where\n  Move items to dest"
    run = compile_run(host, body)
    run.step!
    run.records[3].node.should be_a BurlRecipe::Run::Plan::Deferred
    run.records[3].children.size.should eq 1
    run.run!
    run.status.done?.should be_true
    host.lines(3_i64).should eq ["Walk +health", "Buy stamps +home", "Call plumber +home"]
  end

  # Predicted: step-through follows the plan made when it started. The
  # read on line 2 holds the Inbox as it was then, though a task arrives
  # before step-through reaches it.
  it "steps through the plan made when the run started" do
    host = compile_host
    body = "Recipe: R\n  Tasks of [[Today]] with status \"open\" as today_tasks\n  Tasks of [[Inbox]] with status \"open\" as inbox"
    run = compile_run(host, body)
    run.step!
    host.lines(1_i64) << "Water plants +home"
    run.step!
    run.records[1].bindings["inbox"].as(BurlRecipe::Tasks).items.size.should eq 2
  end
end
