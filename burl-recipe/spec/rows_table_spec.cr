require "./spec_helper"

# Plan 430, RL9a (Paul, 2026-12-20, note 2478 *Wording changed*: "Rows of
# [[Calls log]] with table \"Filed calls\" as filed"; 2026-12-21, REVIEW 2792
# Q6: "Yes: both take with table \"...\" in RL9a, as Rows of does"). The
# library cannot read a note's tables, so it asks the host
# (`Run::Host#table_rows`), given the quote as written; the backend's host
# finds the table (`recipe_rows_table_spec`). Each example says what was
# predicted.

private class TableHost < BurlRecipe::Run::Host
  getter asked = [] of {Int64, String?}
  getter added = [] of {Int64, String?, String}

  def collection(note : Int64, kind : BurlRecipe::Kind) : BurlRecipe::Run::Value
    @asked << {note, nil}
    return BurlRecipe::Tasks.new([BurlRecipe::TaskSets.task(note, "Call the bank").not_nil!]) if kind.tasks?
    BurlRecipe::Rows.new(["Task", "Date"], [BurlRecipe::Row.new({"Task" => "first table", "Date" => ""})])
  end

  def table_rows(note : Int64, table : String) : BurlRecipe::Run::Value
    @asked << {note, table}
    BurlRecipe::Rows.new(["Task", "Date"], [BurlRecipe::Row.new({"Task" => "Call the bank", "Date" => "2026-12-08"})])
  end

  def verb?(verb : String) : Bool
    {"rows.add_one", "rows.add_one_in"}.includes?(verb)
  end

  def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
    BurlRecipe::Preview.new([BurlRecipe::Change.new(args["n"].as_i64, "body", nil, "row")], [] of String)
  end

  def run(verb : String, args : JSON::Any) : BurlRecipe::Done
    @added << {args["n"].as_i64, args["tb"]?.try(&.as_s), BurlRecipe::Task.from_json_any(args["t"]).not_nil!.text}
    BurlRecipe::Done.new(args["n"].as_i64, JSON.parse(%({"wrote": {"#{args["n"]}": "h"}})))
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
    ref.target == "Calls log" ? 1_i64 : 2_i64
  end

  def title(note : Int64) : String?
    note == 1_i64 ? "Calls log" : "Inbox"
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

private def table_built_ins : Array(BurlRecipe::Signature)
  [
    BurlRecipe::Signature.new("Add a row to {n: note} from {t: task}", "rows.add_one", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Add a row to {n: note} with table {tb: text} from {t: task}", "rows.add_one_in", nil, BurlRecipe::Origin::BuiltIn),
  ]
end

private def table_vocab(host : TableHost) : BurlRecipe::Vocabulary
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { host.resolve(ref).as(Int64?) }
  BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, table_built_ins)
end

private def table_run(host : TableHost, steps : String) : BurlRecipe::Run
  body = "Recipe: R\n#{steps}"
  vocabulary = table_vocab(host)
  reads = BurlRecipe::Calls.step_reads(body, vocabulary)
  BurlRecipe::Run.new(host, BurlRecipe::Run.planned(reads.select(&.block.== 1), reads, vocabulary, nil), Time.utc(2026, 12, 21))
end

private def table_lint(host : TableHost, steps : String) : Array(String)
  vocabulary = table_vocab(host)
  BurlRecipe::Linter.new("Recipe: R\n#{steps}", vocabulary, BurlRecipe::Graph.new(vocabulary), 9_i64, title: "R").run
    .reject(&.info).map(&.message)
end

describe "Rows of ... with table, and the adding steps' with table (plan 430, RL9a)" do
  # Predicted: Rows of with table reads clean and asks the host for that
  # table by the quote as written; with no clause it reads the first
  # table, as before.
  it "asks the host for the named table, and reads the first with no clause" do
    host = TableHost.new
    table_lint(host, %(  Rows of [[Calls log]] with table "Filed calls" as filed)).should be_empty
    run = table_run(host, %(  Rows of [[Calls log]] with table "Filed calls" as filed\n  Rows of [[Calls log]] as first))
    run.run!
    run.status.done?.should be_true
    host.asked.should eq [{1_i64, "Filed calls"}, {1_i64, nil}]
    run.bindings["filed"].as(BurlRecipe::Rows).items.first.cells["Task"].should eq "Call the bank"
    run.bindings["first"].as(BurlRecipe::Rows).items.first.cells["Task"].should eq "first table"
  end

  # Predicted: a filter Rows of does not have is marked, naming its one
  # filter.
  it "marks a filter Rows of does not have" do
    marks = table_lint(TableHost.new, %(  Rows of [[Calls log]] with status "open" as r))
    marks.size.should eq 1
    marks[0].should contain "table"
  end

  # Predicted: the one-row form with table calls the host's rows.add_one_in
  # with the quote; burl's own Add rows with table goes through its list a
  # task at a time with that form, the table passed on.
  it "adds a row, and rows, to the named table" do
    host = TableHost.new
    steps = %(  Tasks of [[Inbox]] as t\n  Decompose t as first and others\n) +
            %(  Add a row to [[Calls log]] with table "Filed calls" from first\n) +
            %(  Add rows to [[Calls log]] with table "Filed calls" from t)
    table_lint(host, steps).should be_empty
    run = table_run(host, steps)
    run.run!
    run.status.done?.should be_true
    host.added.should eq [{1_i64, "Filed calls", "Call the bank"}, {1_i64, "Filed calls", "Call the bank"}]
  end
end
