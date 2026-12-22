require "./spec_helper"

# Epic RECIPES 2, slice 2: `Count {list}` gives how many, as text, and
# `Declare "a" and "b"` makes one row (SPEC 4; Paul, REVIEW 2867 Q5 and
# REVIEW 2859 Q4: "One row with two cells, filled from the left"). Each
# example says what was predicted.

private MADE_NOTES = {"Inbox" => 1_i64, "Empty" => 2_i64, "Log" => 3_i64}

# Inbox holds two open tasks and Empty none. The one verb, Add a row,
# keeps the arguments it was given.
private class MadeHost < BurlRecipe::Run::Host
  getter given = [] of JSON::Any

  def collection(note : Int64, kind : BurlRecipe::Kind) : BurlRecipe::Run::Value
    lines = note == 1_i64 ? ["Buy stamps +home", "Call {today} +home"] : [] of String
    BurlRecipe::Tasks.new(lines.compact_map { |raw| BurlRecipe::TaskSets.task(note, raw) })
  end

  def verb?(verb : String) : Bool
    verb == "rows.add_row"
  end

  def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
    BurlRecipe::Preview.new([BurlRecipe::Change.new(3_i64, "body", "", "x")], [] of String)
  end

  def run(verb : String, args : JSON::Any) : BurlRecipe::Done
    @given << args
    BurlRecipe::Done.new(3_i64, JSON::Any.new(nil))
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
    MADE_NOTES[ref.target]?
  end

  def title(note : Int64) : String?
    MADE_NOTES.key_for?(note)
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

private def made_vocabulary : BurlRecipe::Vocabulary
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { MADE_NOTES[ref.target]? }
  add = BurlRecipe::Signature.new("Add a row to {n: note} from {r: row}", "rows.add_row", nil, BurlRecipe::Origin::BuiltIn)
  BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, [add])
end

private def made_lint(steps : String) : Array(String)
  vocabulary = made_vocabulary
  BurlRecipe::Linter.new("Recipe: R\n#{steps}", vocabulary, BurlRecipe::Graph.new(vocabulary), 1_i64, title: "This note").run
    .reject(&.info).map(&.message)
end

private def made_run(steps : String, host = MadeHost.new) : BurlRecipe::Run
  vocabulary = made_vocabulary
  body = "Recipe: R\n#{steps}"
  reads = BurlRecipe::Calls.step_reads(body, vocabulary)
  BurlRecipe::Run.new(host, BurlRecipe::Run.planned(reads, reads, vocabulary, nil), Time.utc(2026, 12, 21))
end

describe "Count (epic RECIPES 2)" do
  # Predicted: text, so a quote and a text slot take it.
  it "gives how many items a list has, as text" do
    steps = "  Tasks of [[Inbox]] as late\n  Count late as n\n  Declare \"{n} late\" as thing"
    made_lint(steps).should be_empty
    run = made_run(steps)
    run.run!
    run.records[1].bindings["n"].should eq "2"
    run.records[2].bindings["thing"].as(BurlRecipe::Row).key.should eq "2 late"
  end

  # Predicted: an empty list is no failure.
  it "gives 0 for an empty list" do
    run = made_run("  Tasks of [[Empty]] as none\n  Count none as n")
    run.run!
    run.status.done?.should be_true
    run.records[1].bindings["n"].should eq "0"
  end

  # Predicted: the preview knows the number, since nothing was written.
  it "previews the number and writes nothing" do
    host = MadeHost.new
    made_run("  Tasks of [[Inbox]] as late\n  Count late as n", host).preview[1].bound.should eq "2"
    host.given.should be_empty
  end

  it "counts every kind of list" do
    lists = BurlRecipe::Kind.values.select(&.set?)
    BurlRecipe::Made::COUNT.keys.sort_by!(&.value).should eq lists.sort_by(&.value)
    row = BurlRecipe::Row.new({"a" => "1"})
    rows = BurlRecipe::Rows.new(["a"], [row, row, row])
    BurlRecipe::Made.value("count.rows", [rows.as(BurlRecipe::Run::Value)]).should eq "3"
  end

  it "marks a count of one thing" do
    made_lint("  Tasks of [[Inbox]] as t and others\n  Count t as n").should eq ["Count takes several tasks, but t is one (line 2)"]
  end
end

describe "Declare (epic RECIPES 2)" do
  # Predicted: one row, a cell for each value from the left, for one
  # value, two and three.
  it "makes one row, a cell for each value" do
    run = made_run("  Declare \"aaa\" as one\n  Declare \"aaa\" and \"{today}\" and \"\" as three")
    run.run!
    run.records[0].bindings["one"].as(BurlRecipe::Row).cells.values.should eq ["aaa"]
    three = run.records[1].bindings["three"].as(BurlRecipe::Row)
    three.cells.values.should eq ["aaa", "2026-12-21", ""]
    three.named.should be_false
  end

  # Predicted: a name that holds text is a value too, and `and` may join
  # names and quotes.
  it "takes a name that holds text" do
    steps = "  Tasks of [[Inbox]] as late\n  Count late as n\n  Declare n and \"late\" as thing"
    made_lint(steps).should be_empty
    run = made_run(steps)
    run.run!
    run.records[2].bindings["thing"].as(BurlRecipe::Row).cells.values.should eq ["2", "late"]
  end

  # Predicted: the verb gets the cells as a list, with no names, and a
  # value holding {today} stays as it was filled.
  it "reaches a verb as a list of cells, never filled twice" do
    host = MadeHost.new
    steps = "  Tasks of [[Inbox]] as first and second and others\n  Declare \"{second}\" and \"b\" as thing\n  Add a row to [[Log]] from thing"
    made_lint(steps).should be_empty
    made_run(steps, host).run!
    host.given.map(&.["r"]).should eq [JSON.parse(%(["Call {today} +home", "b"]))]
  end

  # Predicted: Destructure goes by place, so it names the cells.
  it "is split by Destructure" do
    run = made_run("  Declare \"aaa\" and \"bbb\" as thing\n  Destructure thing as a and b")
    run.run!
    run.records[1].bindings["b"].should eq "bbb"
  end

  # Predicted: its cells have no names, so not even their places name one.
  it "has no column to name" do
    run = made_run("  Declare \"aaa\" and \"bbb\" as thing\n  Declare \"{thing[1]}\" as other")
    run.run!
    run.records[1].reason.should eq "thing has no column 1; its cells have no names"
  end

  it "marks a value that is no text, and a word that is not bound" do
    made_lint("  Declare [[Inbox]] and \"b\" as thing").should eq ["Declare's {v} is text; [[Inbox]] is a note."]
    made_lint("  Declare \"{nowhere}\" as thing").should eq ["{nowhere} is not a date word (today, yesterday, tomorrow) or a bound name."]
  end
end
