require "./spec_helper"

# Plan 430 RL5: Move {t: tasks} to {n: note} as a set step. RL4's loop runs
# the verb once per task in one write, passing the task as `_item` (ruling
# 8): a task the note has is left (AC 1's "already done"), a failure takes
# every task back (AC 3), and the undo goes last first.

# Notes of todo.txt lines, and one verb, tasks.move, which moves a task's
# line to the end of a note. A write window snapshots the notes and puts
# them back when its block raises, as the backend's does. `changed` is a
# line edited behind the run's back once the first task has moved.
private class MoveHost < BurlRecipe::Run::Host
  getter notes = {} of Int64 => {String, Array(String)}
  property changed : {Int64, String, String}? = nil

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
    verb == "tasks.move"
  end

  private def task_and_target(args : JSON::Any) : {BurlRecipe::Task, Int64}
    {BurlRecipe::Task.from_json_any(args["_item"]).not_nil!, args["n"].as_i64}
  end

  def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
    task, to = task_and_target(args)
    none = [] of BurlRecipe::Change
    return BurlRecipe::Preview.new(none, [] of String) if lines(to).any? { |l| BurlRecipe::TaskSets.text(l) == task.text }
    unless lines(task.note).includes?(task.line)
      raise BurlRecipe::Refused.new("#{task.text} changed in #{title(task.note)} while the run was going")
    end
    BurlRecipe::Preview.new([BurlRecipe::Change.new(to, "body", nil, task.line)], [] of String)
  end

  def run(verb : String, args : JSON::Any) : BurlRecipe::Done
    task, to = task_and_target(args)
    before = {task.note.to_s => lines(task.note).dup, to.to_s => lines(to).dup}
    lines(task.note).delete(task.line)
    lines(to) << task.line
    if edit = @changed
      @changed = nil
      at = lines(edit[0]).index(edit[1]).not_nil!
      lines(edit[0])[at] = edit[2]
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

private def move_host : MoveHost
  MoveHost.new({
    "Inbox" => {1_i64, ["Buy stamps +home", "Call plumber +home", "Read a book +fun"]},
    "Today" => {2_i64, ["Walk +health"]},
  })
end

private def move_run(host : MoveHost, body : String) : BurlRecipe::Run
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { host.resolve(ref) }
  built_ins = [BurlRecipe::Signature.new("Move {t: tasks} to {n: note}", "tasks.move", nil, BurlRecipe::Origin::BuiltIn)]
  vocabulary = BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, built_ins)
  reads = BurlRecipe::Calls.step_reads(body, vocabulary)
  top = BurlRecipe::Parser.note(body).export.not_nil!.line
  steps = BurlRecipe::Run.planned(reads.select(&.block.== top), reads, vocabulary, nil)
  BurlRecipe::Run.new(host, steps, Time.utc(2026, 12, 4))
end

private MOVE_BODY = "Recipe: R\n" \
                    "  Open tasks of [[Inbox]] as inbox\n" \
                    "  Tasks of inbox with project \"home\" as home\n" \
                    "  Tasks of home not in [[Today]] as new\n" \
                    "  Move new to [[Today]]"

describe "BurlRecipe::Run, moving tasks as a set" do
  # Predicted (AC 1): both +home tasks move to the end of Today, in order,
  # one Done each, labeled by the task. Run again, nothing is new, and the
  # Move step is already done.
  it "moves each task once, and says already done on a second run" do
    host = move_host
    run = move_run(host, MOVE_BODY)
    run.run!
    run.status.done?.should be_true
    move = run.records[3]
    move.outcome.written?.should be_true
    move.items.map(&.label).should eq ["Buy stamps +home", "Call plumber +home"]
    move.dones.map(&.item).should eq ["Buy stamps +home", "Call plumber +home"]
    host.lines(1_i64).should eq ["Read a book +fun"]
    host.lines(2_i64).should eq ["Walk +health", "Buy stamps +home", "Call plumber +home"]
    again = move_run(host, MOVE_BODY)
    again.run!
    again.records[3].outcome.already_done?.should be_true
    again.wrote?.should be_false
  end

  # Predicted: a task Today already has is left; the other moves.
  it "leaves a task the note already has and moves the rest" do
    host = move_host
    run = move_run(host, "Recipe: R\n  Open tasks of [[Inbox]] as inbox\n  Move inbox to [[Today]]")
    host.lines(2_i64) << "x 2026-12-01 Call plumber +home"
    run.run!
    run.records[1].dones.map(&.item).should eq ["Buy stamps +home", "Read a book +fun"]
    run.records[1].items.find { |i| i.label == "Call plumber +home" }.not_nil!.done.should be_nil
  end

  # Predicted (AC 3): Call plumber's line is edited once Buy stamps has
  # moved, so the second task fails, and Inbox and Today are as they were.
  it "takes every task back when one fails" do
    host = move_host
    host.changed = {1_i64, "Call plumber +home", "Call the plumber +home"}
    run = move_run(host, MOVE_BODY)
    run.run!
    run.status.failed?.should be_true
    move = run.records[3]
    move.failed_item.should eq 2
    move.reason.should eq "Call plumber +home changed in Inbox while the run was going"
    move.dones.should be_empty
    host.lines(1_i64).should eq ["Buy stamps +home", "Call plumber +home", "Read a book +fun"]
    host.lines(2_i64).should eq ["Walk +health"]
  end

  it "undoes every task, last first" do
    host = move_host
    run = move_run(host, MOVE_BODY)
    run.run!
    run.undo!
    host.lines(1_i64).should eq ["Buy stamps +home", "Call plumber +home", "Read a book +fun"]
    host.lines(2_i64).should eq ["Walk +health"]
  end

  # Predicted: the private verb is given new as tasks, and its own Move
  # step runs over them, as ADR-0064's example does.
  it "passes tasks to a verb of the note's own, which moves them" do
    host = move_host
    body = "Recipe: R\n  Open tasks of [[Inbox]] as inbox\n  Tasks of inbox with project \"home\" as new\n  Carry new to [[Today]]\n\n" \
           "Verb: Carry {items: tasks} to {dest: note}\n  Doc: Moves tasks.\n  items: the tasks\n  dest: where\n  Move items to dest"
    run = move_run(host, body)
    run.run!
    run.status.done?.should be_true
    host.lines(2_i64).should eq ["Walk +health", "Buy stamps +home", "Call plumber +home"]
  end

  # Predicted: the preview reads, then previews each task's move.
  it "previews the move of each task" do
    host = move_host
    sights = move_run(host, MOVE_BODY).preview
    sights[3].reason.should be_nil
    sights[3].items.map(&.label).should eq ["Buy stamps +home", "Call plumber +home"]
    host.lines(2_i64).should eq ["Walk +health"]
  end
end
