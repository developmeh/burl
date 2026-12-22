require "./spec_helper"

# Epic RECIPES 2 (note 2883): `Rows from ... taking`, linted and run (SPEC 2,
# *Rows from a list*; Paul, 2026-12-21, REVIEW 2867). Each example says what
# it predicted.

# Three pages: Plan has two level 2 headings, Trip one and Notes none.
private class RowsFromHost < BurlRecipe::Run::Host
  getter asked = [] of Array(Int64)
  PAGES = {1_i64 => "Plan", 2_i64 => "Trip", 3_i64 => "Notes"}
  HELD  = {1_i64 => ["Costs", "Log"], 2_i64 => ["Packing"]}

  def things(notes : Array(Int64), ask : BurlRecipe::Run::Ask) : Hash(Int64, BurlRecipe::Run::Value)
    @asked << notes
    given = {} of Int64 => BurlRecipe::Run::Value
    HELD.select(notes).each do |note, words|
      given[note] = BurlRecipe::Headings.new(words.map { |text| BurlRecipe::HeadingItem.new(note, "#{note}-#{text}", text, 2) })
    end
    given
  end

  def field(value : BurlRecipe::Run::Value, name : String) : BurlRecipe::Run::Value?
    value.is_a?(Int64) && name == "link" ? "[[#{PAGES[value]}]]" : nil
  end

  def collection(note : Int64, kind : BurlRecipe::Kind) : BurlRecipe::Run::Value
    return BurlRecipe::Notes.new(PAGES.map { |id, title| BurlRecipe::NoteItem.new(id, title, false) }) if kind.notes?
    lines = ["Call Ana due:2026-12-24", "Pay"]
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
    ref.target == "Pages" ? 9_i64 : PAGES.key_for?(ref.target)
  end

  def title(note : Int64) : String?
    PAGES[note]?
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

private ROWS_PAGES = "  Notes of [[Pages]] as pages\n"

private def rows_vocabulary(host : RowsFromHost) : BurlRecipe::Vocabulary
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { host.resolve(ref) }
  BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, [] of BurlRecipe::Signature)
end

private def rows_marks(steps : String) : Array(String)
  vocabulary = rows_vocabulary(RowsFromHost.new)
  BurlRecipe::Linter.new("Recipe: R\n#{steps}", vocabulary, BurlRecipe::Graph.new(vocabulary), 8_i64, title: "R").run
    .reject(&.info).map(&.message)
end

# The cells of the rows `steps` ends with.
private def rows_made(steps : String, host = RowsFromHost.new) : Array(Array(String))
  rows_marks(steps).should be_empty
  vocabulary = rows_vocabulary(host)
  reads = BurlRecipe::Calls.step_reads("Recipe: R\n#{steps}", vocabulary)
  run = BurlRecipe::Run.new(host, BurlRecipe::Run.planned(reads, reads, vocabulary, nil), Time.utc(2026, 12, 21))
  run.run!
  run.records.last.reason.should be_nil
  run.bindings["got"].as(BurlRecipe::Rows).items.map(&.cells.values)
end

describe "Rows from" do
  # Predicted: a row for each match; the page with none gives no row; and
  # the pages are asked for in one read.
  it "makes a row for each thing a query finds in each note" do
    host = RowsFromHost.new
    rows_made(ROWS_PAGES + %(  Rows from pages taking .link and "h2" as got), host)
      .should eq [["[[Plan]]", "Costs"], ["[[Plan]]", "Log"], ["[[Trip]]", "Packing"]]
    host.asked.should contain([1_i64, 2_i64, 3_i64])
    host.asked.all?(&.size.==(3)).should be_true
  end

  # Predicted: a count is one cell, 0 too, so it drops no row.
  it "counts, and drops no row for it" do
    rows_made(ROWS_PAGES + %(  Rows from pages taking .link and count "h2" as got))
      .should eq [["[[Plan]]", "2"], ["[[Trip]]", "1"], ["[[Notes]]", "0"]]
  end

  # Predicted: a row for each pair, the first query changing slowest.
  it "makes a row for each pair of two queries" do
    rows_made(ROWS_PAGES + %(  Rows from pages taking "h2" and "h2" as got))
      .should eq [["Costs", "Costs"], ["Costs", "Log"], ["Log", "Costs"], ["Log", "Log"], ["Packing", "Packing"]]
  end

  # Predicted: the page with no match keeps one row, with that cell empty;
  # the pages with matches read as before (Paul, 2026-12-22, note 2890:
  # "Yes, with "or blank" after the query, only where you write it").
  it "keeps an item with no match, with an empty cell, where or blank is written" do
    rows_made(ROWS_PAGES + %(  Rows from pages taking .link and "h2" or blank as got))
      .should eq [["[[Plan]]", "Costs"], ["[[Plan]]", "Log"], ["[[Trip]]", "Packing"], ["[[Notes]]", ""]]
    rows_made(ROWS_PAGES + %(  Rows from pages taking "h2" Or Blank and .link as got)).last.should eq ["", "[[Notes]]"]
    rows_made(%(  Rows from [[Notes]] taking "h2" or blank as got)).should eq [[""]]
  end

  # Predicted: it is of the query it stands after, so an item with no match
  # for the other query still gives no row.
  it "counts or blank for each query by itself" do
    one = rows_made(ROWS_PAGES + %(  Rows from pages taking "h2" or blank and "h2" as got))
    one.should eq [["Costs", "Costs"], ["Costs", "Log"], ["Log", "Costs"], ["Log", "Log"], ["Packing", "Packing"]]
    both = rows_made(ROWS_PAGES + %(  Rows from pages taking "h2" or blank and "h2" or blank as got))
    both.should eq(one + [["", ""]])
  end

  # Predicted: a mark that says why, and nothing on the step but that.
  it "marks or blank after a count and after a field" do
    rows_marks(ROWS_PAGES + %(  Rows from pages taking count "h2" or blank as got))
      .should eq [%(A count gives 0 when nothing matches, so it needs no "or blank".)]
    rows_marks(ROWS_PAGES + "  Rows from pages taking .link or blank as got")
      .should eq [%(A field with nothing in it gives an empty cell already, so it needs no "or blank".)]
    rows_marks(ROWS_PAGES + %(  Rows from pages taking "h2 table" or blank as got))
      .should eq ["A table does not fit in a cell. Write count before the query for how many there are."]
    rows_marks(ROWS_PAGES + %(  Rows from pages taking "h2" or as got)).should_not be_empty
    rows_marks(ROWS_PAGES + %(  Rows from pages taking "h2" blank as got)).should_not be_empty
  end

  # Predicted: fields of any list; a part a task has not got is empty.
  it "takes fields of any list, and a query of one note" do
    rows_made("  Tasks of [[Plan]] as all\n  Rows from all taking .words and .due as got")
      .should eq [["Call Ana", "2026-12-24"], ["Pay", ""]]
    rows_made(%(  Rows from [[Plan]] taking "h2" as got)).should eq [["Costs"], ["Log"]]
  end

  it "marks what the list has not got, and what does not fit in a cell" do
    rows_marks(ROWS_PAGES + "  Rows from pages taking .colour as got")[0].should start_with("colour is no field of a note; ")
    rows_marks("  Tasks of [[Plan]] as all\n  Rows from all taking \"h2\" as got")
      .should eq ["A query looks in a note, and all holds tasks. Take a field, as .text."]
    rows_marks(ROWS_PAGES + %(  Rows from pages taking "h2 table" as got))
      .should eq ["A table does not fit in a cell. Write count before the query for how many there are."]
    rows_marks(ROWS_PAGES + %(  Rows from pages taking count "h2 table" as got)).should be_empty
  end
end
