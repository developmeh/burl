require "./spec_helper"

# Plan 430 RL5: a table note read as rows (Rows of {n: note}), and tasks
# not in a table note, by its first column or a named one (ADR-0064,
# ruling 7; REVIEW 2150 item 1). Each example says what was predicted.

# Notes of todo.txt lines, and notes holding one table, by id.
private class TableNotesHost < BurlRecipe::Run::Host
  getter todo = {} of Int64 => {String, Array(String)}
  getter tables = {} of Int64 => {String, BurlRecipe::Rows}

  def collection(note : Int64, kind : BurlRecipe::Kind) : BurlRecipe::Run::Value
    if kind.rows?
      return @tables[note][1] if @tables[note]?
      raise BurlRecipe::Refused.new("#{title(note)} has no table")
    end
    raise BurlRecipe::Refused.new("#{title(note)} is not a todo.txt note") unless @todo[note]?
    BurlRecipe::Tasks.new(@todo[note][1].compact_map { |raw| BurlRecipe::TaskSets.task(note, raw) })
  end

  def verb?(verb : String) : Bool
    false
  end

  def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
    raise BurlRecipe::Refused.new("no verbs")
  end

  def run(verb : String, args : JSON::Any) : BurlRecipe::Done
    raise BurlRecipe::Refused.new("no verbs")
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
    @todo.find { |_, (t, _)| t == ref.target }.try(&.[0]) || @tables.find { |_, (t, _)| t == ref.target }.try(&.[0])
  end

  def title(note : Int64) : String?
    @todo[note]?.try(&.[0]) || @tables[note]?.try(&.[0])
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

private def rows_host : TableNotesHost
  host = TableNotesHost.new
  host.todo[1_i64] = {"Inbox", ["Buy stamps +home", "Call plumber +home", "Read a book +fun"]}
  moved = BurlRecipe::Rows.new(["Task", "Date"], [
    BurlRecipe::Row.new({"Task" => "Buy stamps +home", "Date" => "2026-12-01"}),
    BurlRecipe::Row.new({"Task" => "Water plants +home", "Date" => "Call plumber +home"}),
  ])
  host.tables[2_i64] = {"Moved", moved}
  host
end

private def rows_run(host : TableNotesHost, body : String) : BurlRecipe::Run
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { host.resolve(ref) }
  vocabulary = BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, [] of BurlRecipe::Signature)
  reads = BurlRecipe::Calls.step_reads(body, vocabulary)
  top = BurlRecipe::Parser.note(body).export.not_nil!.line
  BurlRecipe::Run.new(host, BurlRecipe::Run.planned(reads.select(&.block.== top), reads, vocabulary, nil), Time.utc(2026, 12, 4))
end

describe "BurlRecipe::Run, reading rows" do
  # Predicted: Moved's table, its two rows, bound as rows.
  it "binds a table note's rows" do
    host = rows_host
    run = rows_run(host, "Recipe: R\n  Rows of [[Moved]] as moved")
    run.run!
    run.records[0].outcome.read?.should be_true
    moved = run.bindings["moved"].as(BurlRecipe::Rows)
    moved.noun.should eq "2 rows"
    moved.item_labels.should eq ["Buy stamps +home", "Water plants +home"]
  end

  # Predicted (ruling 7): Moved's first column holds Buy stamps, so of the
  # two +home tasks only Call plumber is not in it.
  it "takes out the tasks a table note's first column has" do
    host = rows_host
    run = rows_run(host, "Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as inbox\n  Tasks of inbox not in [[Moved]] as new")
    run.run!
    run.bindings["new"].as(BurlRecipe::Tasks).item_labels.should eq ["Call plumber +home", "Read a book +fun"]
  end

  # Predicted: by Date, the column that holds Call plumber, so Buy stamps
  # and Read a book are new.
  it "takes out the tasks a named column has" do
    host = rows_host
    run = rows_run(host, "Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as inbox\n  Tasks of inbox not in [[Moved]] by \"Date\" as new")
    run.run!
    run.bindings["new"].as(BurlRecipe::Tasks).item_labels.should eq ["Buy stamps +home", "Read a book +fun"]
  end

  # Predicted (RL4's point): a column the table has not got fails the
  # step, rather than comparing blanks.
  it "fails on a column the table has not got" do
    host = rows_host
    run = rows_run(host, "Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as inbox\n  Tasks of inbox not in [[Moved]] by \"Who\" as new")
    run.run!
    run.status.failed?.should be_true
    run.records[1].reason.should eq "Moved has no column Who; its columns are Task, Date"
  end

  it "fails Rows of on a note with no table" do
    host = rows_host
    run = rows_run(host, "Recipe: R\n  Rows of [[Inbox]] as moved")
    run.run!
    run.records[0].reason.should eq "Inbox has no table"
  end
end
