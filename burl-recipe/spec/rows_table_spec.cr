require "./spec_helper"

# Plan 430, RL9: `Find table named "..." in [[note]]` (Paul, 2026-12-21:
# "since we do know our types we can Find specific things if they are by
# name", then "so stick with find"), and the adding steps to a named table
# (REVIEW 2792 Q6). The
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
    BurlRecipe::Signature.new("Add a row to table named {tb: text} in {n: note} from {t: task}", "rows.add_one_in", nil, BurlRecipe::Origin::BuiltIn),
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

describe "Find table named, and the adding steps to a named table (plan 430, RL9)" do
  # Predicted: Find table named reads clean and asks the host for that
  # table by the quote as written; Rows of reads the first, as before.
  it "asks the host for the named table, and Rows of for the first" do
    host = TableHost.new
    table_lint(host, %(  Find table named "Filed calls" in [[Calls log]] as filed)).should be_empty
    run = table_run(host, %(  Find table named "Filed calls" in [[Calls log]] as filed\n  Rows of [[Calls log]] as first))
    run.run!
    run.status.done?.should be_true
    host.asked.should eq [{1_i64, "Filed calls"}, {1_i64, nil}]
    run.bindings["filed"].as(BurlRecipe::Rows).items.first.cells["Task"].should eq "Call the bank"
    run.bindings["first"].as(BurlRecipe::Rows).items.first.cells["Task"].should eq "first table"
  end

  # Predicted: Rows of has no filter, so words after its note read as no
  # step, the form it had before Find among them; and Find first, which is
  # for later, reads as none yet.
  it "marks words after Rows of, and Find first" do
    [%(Rows of [[Calls log]] with status "open" as r), %(Rows of [[Calls log]] with table "Filed calls" as r),
     %(Find first table named "Filed calls" in [[Calls log]] as r)].each do |step|
      table_lint(TableHost.new, "  #{step}").size.should eq 1
    end
  end

  # Predicted: the one-row form calls the host's rows.add_one_in with the
  # quote; burl's own Add rows to table named goes through its list a
  # task at a time with that form, the table passed on.
  it "adds a row, and rows, to the named table" do
    host = TableHost.new
    steps = %(  Tasks of [[Inbox]] as t\n  Decompose t as first and others\n) +
            %(  Add a row to table named "Filed calls" in [[Calls log]] from first\n) +
            %(  Add rows to table named "Filed calls" in [[Calls log]] from t)
    table_lint(host, steps).should be_empty
    run = table_run(host, steps)
    run.run!
    run.status.done?.should be_true
    host.added.should eq [{1_i64, "Filed calls", "Call the bank"}, {1_i64, "Filed calls", "Call the bank"}]
  end
end
