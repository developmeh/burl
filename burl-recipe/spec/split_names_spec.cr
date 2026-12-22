require "./spec_helper"

# Plan 430, RL8 unit 2: an `as` names several things, joined by `and`
# (Paul, 2026-12-10, REVIEW 2468 item 1: "any as can possibly offer
# arbitrary ands"). On a list the names take the items in order and the
# last takes what is left; `Decompose` does only that, and `Destructure`
# names a row's cells in its columns' order.

private def split_built_ins : Array(BurlRecipe::Signature)
  [
    BurlRecipe::Signature.new("Rename {id: note} to {title: text}", "note.retitle", BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Move {t: tasks} to {n: note}", "tasks.move", nil, BurlRecipe::Origin::BuiltIn),
  ]
end

private SPLIT_TITLES = {"Inbox" => 1_i64, "Today" => 2_i64, "Team" => 3_i64}

private def split_vocabulary(verbs = [] of {Int64, String, String}) : BurlRecipe::Vocabulary
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { SPLIT_TITLES[ref.target]? }
  BurlRecipe::Vocabulary.new(verbs, resolve, split_built_ins)
end

private def split_lint(body : String, verbs = [] of {Int64, String, String}) : Array({Int32, String})
  vocabulary = split_vocabulary(verbs)
  BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 1_i64, title: "This note").run
    .reject(&.info).map { |p| {p.line, p.message} }
end

# The kinds the linter bound, by name, after the recipe's last step.
private def split_kinds(body : String) : Hash(String, BurlRecipe::Kind)
  vocabulary = split_vocabulary
  linter = BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 1_i64, title: "This note")
  linter.run
  linter.bindings.transform_values(&.kind)
end

# Inbox holds two open tasks; Team holds a table of three columns.
private class SplitHost < BurlRecipe::Run::Host
  def collection(note : Int64, kind : BurlRecipe::Kind) : BurlRecipe::Run::Value
    if kind.rows?
      row = BurlRecipe::Row.new({"name" => "Ana", "due" => "2026-12-20", "owner" => "Paul"})
      return BurlRecipe::Rows.new(["name", "due", "owner"], [row])
    end
    lines = note == 1_i64 ? ["Buy stamps +home", "Call plumber +home"] : [] of String
    BurlRecipe::Tasks.new(lines.compact_map { |raw| BurlRecipe::TaskSets.task(note, raw) })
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
    SPLIT_TITLES[ref.target]?
  end

  def title(note : Int64) : String?
    SPLIT_TITLES.key_for?(note)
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

private def split_run(body : String, verbs = [] of {Int64, String, String}) : BurlRecipe::Run
  vocabulary = split_vocabulary(verbs)
  reads = BurlRecipe::Calls.step_reads(body, vocabulary)
  top = BurlRecipe::Parser.note(body).export.not_nil!.line
  steps = BurlRecipe::Run.planned(reads.select(&.block.== top), reads, vocabulary, nil)
  BurlRecipe::Run.new(SplitHost.new, steps, Time.utc(2026, 12, 19))
end

private def split_texts(value) : Array(String)
  value.as(BurlRecipe::Tasks).items.map(&.text)
end

# Form A's File, a verb note whose list clause goes on with the rest.
private SPLIT_FILE = {
  7_i64, "File",
  "Verb: File {task: task} into {dest: note}\n  Doc: Renames the note it files into.\n  task: the task\n  dest: where it goes\n  Rename dest to \"Filed\"\n\n" \
  "Verb: File {items: tasks} into {dest: note}\n  Doc: Files the first, then the rest.\n  items: the tasks\n  dest: where they go\n" \
  "  Decompose items as task and others\n  File task into dest\n  File others into dest\n\n" \
  "Verb: File {items: no tasks} into {dest: note}\n  Doc: Nothing is left.\n  items: the tasks\n  dest: where they go",
}

describe "BurlRecipe, several names in one as" do
  # Predicted: on a list, the names before the last are items and the
  # last is the rest, as a list.
  it "binds the first items and the rest of a list" do
    kinds = split_kinds("Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as first and second and rest")
    kinds["first"].should eq BurlRecipe::Kind::Task
    kinds["second"].should eq BurlRecipe::Kind::Task
    kinds["rest"].should eq BurlRecipe::Kind::Tasks
    split_lint("Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as first and second and rest").should be_empty
  end

  # Predicted: Decompose reads one list and binds as the step above does,
  # and Destructure names a row's cells, as text.
  it "reads Decompose over a list and Destructure over a row" do
    body = "Recipe: R\n  Rows of [[Team]] as team\n  Decompose team as person and others\n  Destructure person as name and due"
    split_lint(body).should be_empty
    kinds = split_kinds(body)
    kinds["person"].should eq BurlRecipe::Kind::Row
    kinds["others"].should eq BurlRecipe::Kind::Rows
    kinds["name"].should eq BurlRecipe::Kind::Text
    kinds["due"].should eq BurlRecipe::Kind::Text
  end

  # Paul, 2026-12-21: "we should have a way to throw away the rest without
  # binding it". `_` takes its place in the list and binds nothing.
  it "keeps nothing for _, in the middle and in last place" do
    body = "Recipe: R\n  Tasks of [[Inbox]] as first and _\n  Tasks of [[Inbox]] as _ and second and _\n" \
           "  Rows of [[Team]] as team\n  Decompose team as person and _\n  Destructure person as _ and due"
    split_lint(body).should be_empty
    split_kinds(body).keys.sort!.should eq ["due", "first", "person", "second", "team"]
    run = split_run(body)
    run.run!
    run.bindings["first"].as(BurlRecipe::Task).text.should eq "Buy stamps +home"
    run.bindings["second"].as(BurlRecipe::Task).text.should eq "Call plumber +home"
    run.bindings["due"].should eq "2026-12-20"
    run.bindings.has_key?("_").should be_false
  end

  # The control: `_` is still a place, so a list too short for it stops.
  it "counts _ as one item before the last" do
    run = split_run("Recipe: R\n  Tasks of [[Inbox]] as _ and _ and _ and rest")
    run.run!
    run.records[0].reason.should eq "Tasks of has 2 tasks; this needs at least 3"
  end

  it "marks _ where something reads it, and an as of _ alone" do
    split_lint("Recipe: R\n  Tasks of [[Inbox]] as one and _\n  Decompose _ as a and b").map(&.[1])
      .should eq ["_ keeps nothing. Give it a name to use it."]
    split_lint("Recipe: R\n  Tasks of [[Inbox]] as one and _\n  Rename [[Today]] to \"{_}\"").map(&.[1])
      .should eq ["_ keeps nothing. Give it a name to use it."]
    split_lint("Recipe: R\n  Tasks of [[Inbox]] as _").map(&.[1]).should eq ["as _ keeps nothing. Leave it out."]
    split_lint("Recipe: R\n  Tasks of [[Inbox]] as one and _\n  Destructure one as words and _").map(&.[1])
      .should eq ["Leave out _: a task's parts are taken by name, so there is none to pass over."]
  end

  it "marks a name given twice in one as" do
    split_lint("Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as task and task")
      .should eq [{2, "task is named twice in this as."}]
  end

  it "marks several names on a step that gives one value" do
    split_lint("Recipe: R\n  Rename [[Inbox]] to \"Old\" as a and b")
      .should eq [{2, "Rename gives a note, so this as takes one name."}]
  end

  # Predicted: the run binds the first task and the rest.
  it "splits a list when the run reads it" do
    run = split_run("Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as first and rest")
    run.run!
    run.status.done?.should be_true
    run.records[0].bindings["first"].as(BurlRecipe::Task).text.should eq "Buy stamps +home"
    split_texts(run.records[0].bindings["rest"]).should eq ["Call plumber +home"]
  end

  # REVIEW 2468 item 7, (a): the step fails, in the preview first.
  it "fails a split that needs more items than the list has, in the preview first" do
    body = "Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as inbox\n  Decompose inbox as a and b and c and rest"
    run = split_run(body)
    run.preview[1].reason.should eq "would fail: inbox has 2 tasks; this needs at least 3"
    run.run!
    run.status.failed?.should be_true
    run.records[1].reason.should eq "inbox has 2 tasks; this needs at least 3"
  end

  # REVIEW 2468 item 8, (a): fewer names than columns take the first
  # columns.
  it "names a row's first columns when Destructure has fewer names" do
    run = split_run("Recipe: R\n  Rows of [[Team]] as team\n  Decompose team as person and others\n  Destructure person as name and due")
    run.run!
    run.status.done?.should be_true
    run.records[2].bindings["name"].should eq "Ana"
    run.records[2].bindings["due"].should eq "2026-12-20"
  end

  # REVIEW 2468 item 8, (a): more names than columns is refused, in the
  # preview first, since the table's columns are known only once it is
  # read.
  it "fails a Destructure with more names than the row has columns" do
    body = "Recipe: R\n  Rows of [[Team]] as team\n  Decompose team as person and others\n  Destructure person as a and b and c and d"
    run = split_run(body)
    run.preview[2].reason.should eq "would fail: person has 3 columns; this names 4"
    run.run!
    run.status.failed?.should be_true
    run.records[2].reason.should eq "person has 3 columns; this names 4"
  end
end

describe "BurlRecipe, a verb that goes on with the rest" do
  # RL8 unit 3a: the call on the rest is allowed, and planned no deeper,
  # so a recipe calling File plans in one pass whatever the list's
  # length: the compile pass unrolls it against the real count.
  it "allows the call on the rest, and plans it no deeper" do
    vocabulary = split_vocabulary([SPLIT_FILE])
    BurlRecipe::Linter.new(SPLIT_FILE[2], vocabulary, BurlRecipe::Graph.new(vocabulary), 7_i64, title: "File").run
      .reject(&.info).should be_empty
    recipe = "Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as new\n  File new into [[Today]]"
    reads = BurlRecipe::Calls.step_reads(recipe, vocabulary)
    call = BurlRecipe::Run.planned(reads.select(&.block.== 1), reads, vocabulary, nil)[1]
    list = call.list.not_nil!
    rest = list.inner.find!(&.rest)
    rest.inner.should be_empty
    rest.list.should be list
    list.empty.should be_empty
  end

  # Predicted: with the empty clause written, the call on the rest still
  # reads as the list clause, not the empty one, so the recipe's call has
  # one reading.
  it "chooses the list clause, not the empty one, for a list" do
    vocabulary = split_vocabulary([SPLIT_FILE])
    reads = BurlRecipe::Calls.step_reads("Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as new\n  File new into [[Today]]", vocabulary)
    reads.find!(&.line.== 3).signature.pattern.should eq "File {items: tasks} into {dest: note}"
  end
end
