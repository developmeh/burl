require "./spec_helper"

# Plan 430, RL8 unit 4b1: burl's own verb text (`BurlRecipe::Stdlib`). burl's
# steps that go through a list are written in form A, under reserved ids
# below zero, and a recipe's `Move new to [[Today]]` runs their clause for a
# list. Each example's prediction is written beside it.

private class StdlibHost < BurlRecipe::Run::Host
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

  # A task whose line holds every word of the query (RL8 unit 6).
  def matching(tasks : BurlRecipe::Tasks, query : String, today : String) : BurlRecipe::Tasks
    words = query.split
    BurlRecipe::Tasks.new(tasks.items.select { |t| words.all? { |w| t.line.split.includes?(w) } })
  end

  def scratch(name : String, samples : Array(BurlRecipe::SampleNote)) : BurlRecipe::Run::Host
    raise "no throwaway notebook here"
  end
end

private def stdlib_host : StdlibHost
  StdlibHost.new({"Inbox" => {1_i64, ["Buy stamps +home", "Call plumber +home", "Read a book +fun"]},
                  "Today" => {2_i64, ["Walk +health"]}, "Filed" => {3_i64, [] of String}})
end

# The host's steps for one item, as the backend lists them.
private def stdlib_built_ins : Array(BurlRecipe::Signature)
  [
    BurlRecipe::Signature.new("Move {t: task} to {n: note}", "task.move_one", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Add a row to {n: note} from {t: task}", "row.add_one", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Add a row to table named {tb: text} in {n: note} from {t: task}", "row.add_one_in", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Add a row to {n: note} from {r: row}", "row.add_row", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Add a row to table named {tb: text} in {n: note} from {r: row}", "row.add_row_in", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Add a row to {n: note} from {x: note}", "row.add_note", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Add a row to table named {tb: text} in {n: note} from {x: note}", "row.add_note_in", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Move {x: note} under {parent: note}", "note.move", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Delete {p: text}", "delete.place", nil, BurlRecipe::Origin::BuiltIn, shapes: {"p" => BurlRecipe::Shape::Place}),
    BurlRecipe::Signature.new("Delete {n: note}", "delete.note", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Set {c: text} of {r: row} to {v: text}", "table.set_cell", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Clear {c: text} of {r: row}", "table.clear_cell", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Set due of {t: task} to {v: date}", "task.set_due", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Set priority of {t: task} to {v: text}", "task.set_priority", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Set status of {t: task} to {v: text}", "task.set_status", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Clear due of {t: task}", "task.clear_due", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Clear priority of {t: task}", "task.clear_priority", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Make note {title: text} under {parent: note} from template {template: note} with {row: row}",
      "note.make_one", nil, BurlRecipe::Origin::BuiltIn),
  ]
end

private def stdlib_vocabulary(host : StdlibHost, verbs = [] of {Int64, String, String}) : BurlRecipe::Vocabulary
  BurlRecipe::Vocabulary.new(verbs, ->(ref : BurlMd::WikiLinks::Ref) { host.resolve(ref) }, stdlib_built_ins)
end

private STDLIB_RECIPE = "Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as new\n  Move new to [[Today]]"

describe "BurlRecipe::Stdlib, burl's own verb text (plan 430, RL8 unit 4b1)" do
  # Predicted: twenty verbs, each with its own id, every id in the band kept
  # for them, below zero, so none can name a note, which always has an id
  # above zero; and -1, the backend's "no note", is not one of them, nor
  # an id a waiting write takes, below -1_000_000.
  it "gives each of burl's own verbs an id of its own, in their band" do
    ids = BurlRecipe::Stdlib::VERBS.map(&.[0])
    ids.uniq.size.should eq(ids.size)
    ids.all? { |id| BurlRecipe::Stdlib::BAND.includes?(id) }.should be_true
    BurlRecipe::Stdlib::BAND.end.should be < 0
    BurlRecipe::Stdlib::BAND.begin.should be > -1_000_000
    ids.includes?(-1_i64).should be_false
    BurlRecipe::Stdlib.own?(-1_i64).should be_false
    BurlRecipe::Stdlib::VERBS.map(&.[1]).should eq(["Move", "Add rows", "Make note", "Move open tasks of", "Move tasks from", "Move tasks from matching", "Add rows to table named", "Add rows", "Add rows to table named", "Add rows", "Add rows to table named", "Set due", "Set priority", "Set status", "Clear due", "Clear priority", "Delete", "Move under", "Set", "Clear"])
    ids.all? { |id| BurlRecipe::Stdlib.own?(id) }.should be_true
    BurlRecipe::Stdlib.own?(1_i64).should be_false
    BurlRecipe::Stdlib.own?(nil).should be_false
  end

  # Predicted: each verb's text lints clean against the host's steps for one
  # item, so a recipe that calls one is never refused for burl's own text.
  it "lints burl's own verbs clean" do
    vocabulary = stdlib_vocabulary(stdlib_host)
    BurlRecipe::Stdlib::VERBS.each do |id, title, _|
      {title, vocabulary.verb_problems(id)}.should eq({title, 0})
    end
  end

  # Predicted: linted as its own note, each verb's text has no mark at all,
  # though its clauses share their words with the host's step for one item
  # (burl-coordinator, 2026-12-19: the clash check skips burl's own text).
  it "lints each of burl's own verb texts with no mark" do
    vocabulary = stdlib_vocabulary(stdlib_host)
    BurlRecipe::Stdlib::VERBS.each do |id, title, text|
      marks = BurlRecipe::Linter.new(text, vocabulary, BurlRecipe::Graph.new(vocabulary), id, title: title).run
      {title, marks.map(&.message)}.should eq({title, [] of String})
    end
  end

  # Predicted: every vocabulary carries them, each clause marked burl's own:
  # each list verb's clause for a list and for an empty list, and the one
  # clause of Move open tasks of (RL8 unit 4b2) and of each Move tasks from
  # (RL8 unit 6), and the clause for a list and for none of Add rows with
  # table (RL9a), of the four Add rows from rows and from notes, and of
  # the five Set and Clear, Delete of notes and Move under. -1017 to
  # -1020 were Delete of other lists, a built-in now.
  it "loads burl's own verbs into every vocabulary" do
    vocabulary = stdlib_vocabulary(stdlib_host)
    own = vocabulary.signatures.select(&.burl_own?)
    own.compact_map(&.note_id).uniq!.sort!.should eq([-1024_i64, -1023_i64, -1022_i64, -1021_i64, -1016_i64, -1015_i64, -1014_i64, -1013_i64, -1012_i64, -1011_i64, -1010_i64, -1009_i64, -1008_i64, -1007_i64, -1006_i64, -1005_i64, -1004_i64, -1003_i64, -1002_i64, -1001_i64])
    own.size.should eq(37)
  end

  # Predicted: a recipe's `Move new to [[Today]]` keeps its words and is now
  # a call to burl's own Move, which goes through the list one task at a
  # time with the host's step for one task, as one write.
  it "runs a recipe's Move through burl's own clause for a list" do
    host = stdlib_host
    vocabulary = stdlib_vocabulary(host)
    BurlRecipe::Linter.new(STDLIB_RECIPE, vocabulary, BurlRecipe::Graph.new(vocabulary), 1_i64, title: "R").run.reject(&.info).should be_empty
    reads = BurlRecipe::Calls.step_reads(STDLIB_RECIPE, vocabulary)
    steps = BurlRecipe::Run.planned(reads.select(&.block.== 1), reads, vocabulary, nil)
    steps[1].verb_note.should eq(BurlRecipe::Stdlib::MOVE)
    steps[1].verb_title.should eq("Move")
    run = BurlRecipe::Run.new(host, steps, Time.utc(2026, 12, 19))
    run.run!
    run.status.done?.should be_true
    host.lines(1_i64).should be_empty
    host.lines(2_i64).should eq(["Walk +health", "Buy stamps +home", "Call plumber +home", "Read a book +fun"])
    run.records[1].node.as(BurlRecipe::Run::Plan::Unrolled).passes.size.should eq(3)
  end

  # Predicted: a verb note that reads as burl's own Move is marked as one that
  # takes a built-in's name, and left out of the vocabulary.
  it "marks a verb note that reads as one of burl's own" do
    body = "Verb: Move {x: tasks} to {y: note}\n  Doc: Mine.\n  x: the tasks\n  y: where"
    vocabulary = stdlib_vocabulary(stdlib_host, [{9_i64, "Mine", body}])
    marks = BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 9_i64, title: "Mine").run.map(&.message)
    marks.any?(&.starts_with?("A verb may not take a built-in's name: Move {t: tasks} to {n: note} is burl's own (Move).")).should be_true
    vocabulary.signatures.none? { |s| s.note_id == 9_i64 }.should be_true
  end

  # Predicted (frame rl8-17, "= Move (built-in)"): CALLS lists burl's own
  # Move among the built-ins, by its title, and never as a verb note to
  # open, since its id names no note.
  it "lists burl's own Move among the built-ins a recipe calls, not its verb notes" do
    list = BurlRecipe::Calls.call_list(BurlRecipe::Calls.step_reads(STDLIB_RECIPE, stdlib_vocabulary(stdlib_host)))
    list.verbs.should be_empty
    list.built_ins.map(&.name).should eq(["tasks.of", "Move"])
  end

  # Predicted (Paul, REVIEW 2727, (a)): burl's own Move keeps rl5's look,
  # so its record lists each task it went through, in order, with that
  # task's own change, as the set step it replaces did.
  it "lists each item burl's own list step went through, with its change" do
    host = stdlib_host
    run = stdlib_run(host)
    run.run!
    record = run.records[1]
    record.items.map(&.label).should eq(["Buy stamps +home", "Call plumber +home", "Read a book +fun"])
    record.items.map(&.index).should eq([1, 2, 3])
    record.items.map(&.changes.size).should eq([1, 1, 1])
    record.items.all?(&.done).should be_true
    record.failed_item.should be_nil
  end

  # Predicted: when the second task fails, the record names it as the item
  # it failed at, with the host's own reason, and lists the first, not kept:
  # nothing was written, as all or none says.
  it "names the item burl's own list step failed at, and the items before it, not kept" do
    host = StdlibHost.new({"Inbox" => {1_i64, ["Buy stamps +home", "Fix stuck door +home", "Read a book +fun"]},
                           "Today" => {2_i64, ["Walk +health"]}})
    run = stdlib_run(host)
    run.run!
    record = run.records[1]
    record.failed_item.should eq(2)
    record.reason.should eq("Fix stuck door +home cannot move")
    record.items.map(&.label).should eq(["Buy stamps +home"])
    record.items.first.done.should be_nil
    host.lines(2_i64).should eq(["Walk +health"])
  end

  # Predicted: a preview says the same before it runs: each task with what
  # it would change, and, for a list that would fail, the task it fails at.
  it "previews burl's own list step item by item" do
    sight = stdlib_run(stdlib_host).preview[1]
    sight.items.map(&.label).should eq(["Buy stamps +home", "Call plumber +home", "Read a book +fun"])
    sight.items.map(&.changes.size).should eq([1, 1, 1])
    sight.failed_item.should be_nil
    host = StdlibHost.new({"Inbox" => {1_i64, ["Buy stamps +home", "Fix stuck door +home"]},
                           "Today" => {2_i64, [] of String}})
    stuck = stdlib_run(host).preview[1]
    stuck.items.map(&.label).should eq(["Buy stamps +home"])
    stuck.failed_item.should eq(2)
    stuck.reason.should eq("would fail: Fix stuck door +home cannot move")
  end
end

private def stdlib_run(host : StdlibHost) : BurlRecipe::Run
  vocabulary = stdlib_vocabulary(host)
  reads = BurlRecipe::Calls.step_reads(STDLIB_RECIPE, vocabulary)
  BurlRecipe::Run.new(host, BurlRecipe::Run.planned(reads.select(&.block.== 1), reads, vocabulary, nil), Time.utc(2026, 12, 19))
end

# Plan 430, RL8 unit 4b2: `Move open tasks of` is burl's own verb text too,
# the reads and the Move it is, under its own id. A recipe keeps its words.
private def open_tasks_recipe(project : String) : String
  "Recipe: R\n  Move open tasks of \"#{project}\" from [[Inbox]] to [[Today]]"
end

private def open_tasks_run(host : StdlibHost, project = "home") : BurlRecipe::Run
  vocabulary = stdlib_vocabulary(host)
  reads = BurlRecipe::Calls.step_reads(open_tasks_recipe(project), vocabulary)
  BurlRecipe::Run.new(host, BurlRecipe::Run.planned(reads.select(&.block.== 1), reads, vocabulary, nil), Time.utc(2026, 12, 20))
end

describe "BurlRecipe::Stdlib, Move open tasks of as burl's own verb text (plan 430, RL8 unit 4b2)" do
  # Predicted: the recipe lints clean and its step calls burl's own verb by
  # its id and title; the run moves the project's open tasks, in their
  # order, to the end of the target, and leaves the rest where they were.
  it "runs a recipe's Move open tasks of through burl's own steps" do
    host = stdlib_host
    vocabulary = stdlib_vocabulary(host)
    recipe = open_tasks_recipe("home")
    BurlRecipe::Linter.new(recipe, vocabulary, BurlRecipe::Graph.new(vocabulary), 1_i64, title: "R").run.reject(&.info).should be_empty
    run = open_tasks_run(host)
    run.records[0].step.verb_note.should eq(BurlRecipe::Stdlib::MOVE_OPEN)
    run.records[0].step.verb_title.should eq("Move open tasks of")
    run.run!
    run.status.done?.should be_true
    run.records[0].outcome.written?.should be_true
    host.lines(1_i64).should eq(["Read a book +fun"])
    host.lines(2_i64).should eq(["Walk +health", "Buy stamps +home", "Call plumber +home"])
  end

  # Predicted: a project no open task carries moves nothing, and the step
  # is already done, not failed (task.move's "Nothing matching is not an
  # error").
  it "moves nothing for a project no open task carries" do
    host = stdlib_host
    run = open_tasks_run(host, "garden")
    run.run!
    run.status.done?.should be_true
    run.records[0].outcome.already_done?.should be_true
    host.lines(1_i64).should eq(["Buy stamps +home", "Call plumber +home", "Read a book +fun"])
    host.lines(2_i64).should eq(["Walk +health"])
  end

  # Predicted (RL8 unit 5c): burl's own text reads the project's open
  # tasks in one step, with Tasks of and its joined filters, then moves
  # them; Open tasks of, which 5c removes, is nowhere in it.
  it "reads the open tasks of the project in one step of its text" do
    text = BurlRecipe::Stdlib::VERBS.find! { |v| v[0] == BurlRecipe::Stdlib::MOVE_OPEN }[2]
    steps = text.lines.map(&.strip).reject { |l| l.empty? || l.includes?(':') }
    steps.should eq([%(Tasks of from with status "open" and project project as mine), "Move mine to to"])
  end

  # Predicted: CALLS lists it among the built-ins by its title, as it did
  # when it was the backend's task.move, and never as a verb note.
  it "lists Move open tasks of among the built-ins a recipe calls" do
    list = BurlRecipe::Calls.call_list(BurlRecipe::Calls.step_reads(open_tasks_recipe("home"), stdlib_vocabulary(stdlib_host)))
    list.verbs.should be_empty
    list.built_ins.map(&.name).should eq(["Move open tasks of"])
  end

  # Predicted (W1): step into shows it, read-only, writing nothing, rather
  # than entering it; the step into after that runs it whole.
  it "is shown, not entered, by step into" do
    host = stdlib_host
    run = open_tasks_run(host)
    run.step_into!.should be_true
    run.looking.should be(run.records[0])
    run.frames.size.should eq(1)
    host.lines(2_i64).should eq(["Walk +health"])
    run.step_into!.should be_true
    run.looking.should be_nil
    run.records[0].outcome.written?.should be_true
    host.lines(2_i64).should eq(["Walk +health", "Buy stamps +home", "Call plumber +home"])
  end

  # Predicted: its preview is each task's change, in order, and a task
  # that would fail gives the step the host's reason as is: no line of
  # burl's text, which no note holds.
  it "previews each task's change, and a failure with the host's own reason" do
    sight = open_tasks_run(stdlib_host).preview[0]
    sight.reason.should be_nil
    sight.changes.map(&.after).should eq(["Buy stamps +home", "Call plumber +home"])
    host = StdlibHost.new({"Inbox" => {1_i64, ["Buy stamps +home", "Fix stuck door +home"]},
                           "Today" => {2_i64, [] of String}})
    open_tasks_run(host).preview[0].reason.should eq("would fail: Fix stuck door +home cannot move")
  end

  # Predicted: a run that fails on a task writes none of them, as Move's
  # list does, and the step's reason is the host's.
  it "fails on a task with the host's reason, writing none" do
    host = StdlibHost.new({"Inbox" => {1_i64, ["Buy stamps +home", "Fix stuck door +home"]},
                           "Today" => {2_i64, ["Walk +health"]}})
    run = open_tasks_run(host)
    run.run!
    run.status.failed?.should be_true
    run.records[0].outcome.failed?.should be_true
    run.records[0].reason.should eq("Fix stuck door +home cannot move")
    host.lines(2_i64).should eq(["Walk +health"])
    host.lines(1_i64).should eq(["Buy stamps +home", "Fix stuck door +home"])
  end
end

# Plan 430, RL8 unit 6 (Paul, REVIEW 2774 Q1, "Both"; REVIEW 2786 Q1, 2026-12-21:
# "Open and done: Move tasks from means Tasks of [[Inbox]] then Move, nothing
# hidden"): `Move tasks from` is burl's own verb text, its two forms, with
# and without `matching`, each under its own id: one verb note keeps one
# public wording (ADR-0064 section 1), and burl's own text follows it.
# The step list shows the two as one row (burl-coordinator, 2026-12-21).
private def tasks_from_host : StdlibHost
  StdlibHost.new({"Inbox" => {1_i64, ["Buy stamps +home", "x 2026-12-20 Water plants +home", "Read a book +fun"]},
                  "Today" => {2_i64, ["Walk +health"]}})
end

private def tasks_from_run(host : StdlibHost, step : String) : BurlRecipe::Run
  vocabulary = stdlib_vocabulary(host)
  reads = BurlRecipe::Calls.step_reads("Recipe: R\n  #{step}", vocabulary)
  BurlRecipe::Run.new(host, BurlRecipe::Run.planned(reads.select(&.block.== 1), reads, vocabulary, nil), Time.utc(2026, 12, 21))
end

describe "BurlRecipe::Stdlib, Move tasks from (plan 430, RL8 unit 6)" do
  # Predicted (ADR-0064 section 1, as it stands): a verb note's second
  # Verb: block worded otherwise than its first is private to that note,
  # which is why the two forms take two ids rather than one.
  it "keeps a verb note's differently worded second verb private" do
    text = "Verb: Move tasks from {from: note} to {to: note}\n  Move from to to\n\n" \
           "Verb: Move tasks from {from: note} matching {q: text} to {to: note}\n  Move from to to"
    parsed = BurlRecipe::Parser.note(text)
    BurlRecipe::Vocabulary.public_clauses(parsed, "Move tasks from", 7_i64).map(&.pattern)
      .should eq(["Move tasks from {from: note} to {to: note}"])
    BurlRecipe::Vocabulary.private_clauses(parsed, "Move tasks from", 7_i64).map(&.pattern)
      .should eq(["Move tasks from {from: note} matching {q: text} to {to: note}"])
  end

  # Predicted: each form lints clean, and its step calls that form's id.
  it "lints both forms clean and calls burl's own verb" do
    host = tasks_from_host
    vocabulary = stdlib_vocabulary(host)
    [%(Move tasks from [[Inbox]] to [[Today]]), %(Move tasks from [[Inbox]] matching "+home" to [[Today]])].each do |step|
      recipe = "Recipe: R\n  #{step}"
      BurlRecipe::Linter.new(recipe, vocabulary, BurlRecipe::Graph.new(vocabulary), 1_i64, title: "R").run.reject(&.info).should be_empty
      tasks_from_run(host, step).records[0].step.verb_note.should eq(step.includes?("matching") ? BurlRecipe::Stdlib::MOVE_MATCHING : BurlRecipe::Stdlib::MOVE_FROM)
    end
  end

  # Predicted: with no filter it moves every top-level task, the done one
  # too, in order: Tasks of then Move, nothing hidden.
  it "moves every task, open and done" do
    host = tasks_from_host
    run = tasks_from_run(host, %(Move tasks from [[Inbox]] to [[Today]]))
    run.run!
    run.status.done?.should be_true
    host.lines(1_i64).should be_empty
    host.lines(2_i64).should eq(["Walk +health", "Buy stamps +home", "x 2026-12-20 Water plants +home", "Read a book +fun"])
  end

  # Predicted: with matching it moves the tasks the query matches, done
  # ones included, and leaves the rest.
  it "moves the tasks a query matches, open and done" do
    host = tasks_from_host
    run = tasks_from_run(host, %(Move tasks from [[Inbox]] matching "+home" to [[Today]]))
    run.run!
    run.status.done?.should be_true
    host.lines(1_i64).should eq(["Read a book +fun"])
    host.lines(2_i64).should eq(["Walk +health", "Buy stamps +home", "x 2026-12-20 Water plants +home"])
  end

  # Predicted: its text is Tasks of then Move, with no status filter, in
  # each form.
  it "reads the tasks with no hidden filter, then moves them" do
    {BurlRecipe::Stdlib::MOVE_FROM => "Tasks of from as mine", BurlRecipe::Stdlib::MOVE_MATCHING => "Tasks of from matching q as mine"}.each do |id, read|
      text = BurlRecipe::Stdlib::VERBS.find! { |v| v[0] == id }[2]
      text.lines.map(&.strip).reject { |l| l.empty? || l.includes?(':') }.should eq([read, "Move mine to to"])
    end
  end
end
