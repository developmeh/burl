require "./spec_helper"

# Plan 430 RL4 (SLICE 2096; ADR-0064 rulings 6, 8 and 10; REVIEW 2153):
# a step given rows -- a Data Table under it, or JSON on its line or in a
# text block under it -- runs its verb once per row, as one write. Since
# RL8 unit 4b1 the step is burl's own Make note (`Stdlib`), a list call
# that runs the host's step for one row per row.

# A notebook of notes under parents, and the host's step for one row,
# note.make_one, which makes a note titled `title`, each {field} filled
# from its row, under `parent`, and keeps the row it was given. A title
# that is blank is refused, as note.from_template refuses one. Its write
# window rolls back what was made in it when the block raises, as the
# backend's does.
private class RowsHost < BurlRecipe::Run::Host
  getter made = [] of {String, Int64, Hash(String, String)}
  getter windows = 0
  getter undone = [] of String

  def initialize(@titles : Hash(String, Int64))
  end

  def verb?(verb : String) : Bool
    verb == "note.make_one"
  end

  private def row(args : JSON::Any) : Hash(String, String)
    args["row"]?.try(&.as_h.transform_values(&.as_s)) || {} of String => String
  end

  private def filled_title(args : JSON::Any) : String
    cells = row(args)
    args["title"].as_s.gsub(/\{(\w+)\}/) { cells[$~[1]]? || $~[0] }
  end

  def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
    title = filled_title(args)
    raise BurlRecipe::Refused.new("a new note needs a title; nothing was made") if title.blank?
    BurlRecipe::Preview.new([BurlRecipe::Change.new(args["parent"].as_i64, "created", title, "")],
      ["each new note's id"])
  end

  def run(verb : String, args : JSON::Any) : BurlRecipe::Done
    preview(verb, args)
    @made << {filled_title(args), args["parent"].as_i64, row(args)}
    BurlRecipe::Done.new(100_i64 + @made.size, JSON.parse({"wrote" => {"#{100 + @made.size}" => "h"}, "data" => {"title" => filled_title(args)}}.to_json))
  end

  def undo(verb : String, undo : JSON::Any) : Nil
    title = undo["data"]["title"].as_s
    @undone << title
    @made.reject! { |m| m[0] == title }
  end

  def check!(wrote : JSON::Any) : Nil
  end

  def atomically(& : ->) : Nil
    @windows += 1
    before = @made.dup
    begin
      yield
    rescue ex
      @made = before
      raise ex
    end
  end

  def result_slot(verb : String) : String?
    nil
  end

  def resolve(ref : BurlMd::WikiLinks::Ref) : Int64?
    @titles[ref.target]?
  end

  def title(note : Int64) : String?
    @titles.key_for?(note)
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

private SET_TITLES = {"People" => 5_i64, "Person" => 6_i64}

private def set_vocab : BurlRecipe::Vocabulary
  built_ins = [
    BurlRecipe::Signature.new("Make {title: text} under {parent: note}", "note.make", BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Make {title: text} under {parent: note} with {rows: rows}", "note.make", nil, BurlRecipe::Origin::BuiltIn),
  ]
  none = [] of {Int64, String, String}
  BurlRecipe::Vocabulary.new(none, ->(ref : BurlMd::WikiLinks::Ref) { SET_TITLES[ref.target]? }, built_ins)
end

private def set_lint(body : String) : Array({Int32, String})
  vocabulary = set_vocab
  BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 1_i64, title: "R").run.map { |p| {p.line, p.message} }
end

# The host's step for one row, which burl's own Make note calls per row.
private def own_vocab : BurlRecipe::Vocabulary
  built_ins = [
    BurlRecipe::Signature.new("Make note {title: text} under {parent: note} from template {template: note} with {row: row}",
      "note.make_one", nil, BurlRecipe::Origin::BuiltIn),
  ]
  none = [] of {Int64, String, String}
  BurlRecipe::Vocabulary.new(none, ->(ref : BurlMd::WikiLinks::Ref) { SET_TITLES[ref.target]? }, built_ins)
end

private def set_run(body : String, host : RowsHost) : BurlRecipe::Run
  vocabulary = own_vocab
  reads = BurlRecipe::Calls.step_reads(body, vocabulary)
  top = BurlRecipe::Parser.note(body).export.not_nil!.line
  BurlRecipe::Run.new(host, BurlRecipe::Run.planned(reads.select(&.block.== top), reads, vocabulary, nil), Time.utc(2026, 8, 23))
end

# PEOPLE as a recipe writes it since RL8 unit 4b1: burl's own Make note.
private OWN_PEOPLE = <<-RECIPE
  Recipe: Add the team
    Make note "{name}" under [[People]] from template [[Person]] with:
      | name | due        |
      | Ana  | 2026-12-01 |
      | Ben  | {today}    |
  RECIPE

private PEOPLE = <<-RECIPE
  Recipe: Add the team
    Make "{name}" under [[People]] with:
      | name | due        |
      | Ana  | 2026-12-01 |
      | Ben  | {today}    |
  RECIPE

describe "a set of rows (RL4)" do
  # Predicted: the table's first row names the columns, in order, and each
  # later row is one item keyed by its first cell (agreed with RL5).
  it "reads a Data Table as rows keyed by their first cell" do
    table = BurlRecipe::DataTable.new(3, ["name", "due"], [["Ana", "2026-12-01"], ["Ben", "{today}"]])
    rows = BurlRecipe::Sets.from_table(table)
    rows.columns.should eq ["name", "due"]
    rows.items.map(&.key).should eq ["Ana", "Ben"]
    rows.items[1].cells.should eq({"name" => "Ben", "due" => "{today}"})
    rows.items[1].key("due").should eq "{today}"
    rows.count.should eq 2
    rows.noun.should eq "2 rows"
    rows.labels(1).should eq ["Ana"]
  end

  # Predicted: an object is one row; an array of objects is rows; numbers,
  # true, false and null are their JSON text (ruling 10: a cell is text).
  it "reads JSON as rows, a number or true as its JSON text" do
    one = BurlRecipe::Sets.from_json(%({"name": "Ana", "age": 31, "lead": true, "note": null})).as(BurlRecipe::Rows)
    one.items.size.should eq 1
    one.items[0].cells.should eq({"name" => "Ana", "age" => "31", "lead" => "true", "note" => "null"})
    many = BurlRecipe::Sets.from_json(%([{"name": "Ana"}, {"name": "Ben"}])).as(BurlRecipe::Rows)
    many.items.map(&.key).should eq ["Ana", "Ben"]
    BurlRecipe::Rows.new(["name"], [BurlRecipe::Row.new({"name" => "Ana"})]).noun.should eq "1 row"
  end

  # Predicted: each shape a cell cannot hold says why, in words.
  it "says why JSON is not rows" do
    BurlRecipe::Sets.from_json(%({"name": "Ana",)).should eq "Fix this JSON value: check its brackets, quotes and commas"
    BurlRecipe::Sets.from_json(%({"name": {"first": "Ana"}})).should eq "Give \"name\" text, a number, true, false or null; a cell cannot hold a list or an object"
    BurlRecipe::Sets.from_json(%([{"name": "Ana"}, {"title": "Ben"}])).should eq "Give every row the same fields: row 1 has name, row 2 has title"
    BurlRecipe::Sets.from_json(%(["Ana", "Ben"])).should eq "Write each row as an object of fields, as in {\"name\": \"Ana\"}"
    BurlRecipe::Sets.from_json(%("Ana")).should eq "Write rows as an object of fields, or a list of them"
    BurlRecipe::Sets.from_json(%([])).should eq "Give this at least one row"
  end
end

describe "the linter on a step given rows (RL4)" do
  # Predicted: the table fills the `with {rows: rows}` clause, and {name}
  # in the title is a field of the rows, so nothing is marked.
  it "passes ADR-0064's People example" do
    set_lint(PEOPLE).should be_empty
  end

  # Predicted: JSON on the line fills the rows slot too.
  it "passes a JSON object on the step's line" do
    set_lint(%(Recipe: R\n  Make "{name}" under [[People]] with {"name": "Ana"})).should be_empty
  end

  # Predicted: a field the rows do not have is no name, as before.
  it "marks a placeholder the rows do not fill" do
    set_lint(%(Recipe: R\n  Make "{nom}" under [[People]] with {"name": "Ana"}))
      .should eq [{2, "{nom} is not a date word (today, yesterday, tomorrow) or a bound name."}]
  end

  # A column's name may hold a space, so where rows are filled from, such
  # braces are a field of theirs or are marked.
  it "reads braces with a space as a column of the rows" do
    set_lint(%(Recipe: R\n  Make "{a b}" under [[People]] with {"a b": "Ana"})).should be_empty
    set_lint(%(Recipe: R\n  Make "{a b}" under [[People]] with {"name": "Ana"}))
      .should eq [{2, "{a b} is not a date word (today, yesterday, tomorrow) or a bound name."}]
  end

  # A quantifier is no word.
  it "leaves a regular expression's braces alone" do
    set_lint(%(Recipe: R\n  Notes of [[People]] with title matching "Week [0-9]{2}")).should be_empty
  end

  # Predicted: a cell holding a word in braces is filled as a quote is, so
  # one that names nothing is marked.
  it "marks a cell naming nothing" do
    set_lint(%(Recipe: R\n  Make "{name}" under [[People]] with {"name": "{someday}"}))
      .should eq [{2, "{someday} is not a date word (today, yesterday, tomorrow) or a bound name."}]
  end

  # Predicted: JSON that is not rows is marked with its reason (AC 3).
  it "marks JSON that is not rows, with the reason" do
    set_lint(%(Recipe: R\n  Make "{name}" under [[People]] with [{"name": "Ana"}, {"title": "Ben"}]))
      .should eq [{2, "Give every row the same fields: row 1 has name, row 2 has title"}]
  end

  # Predicted: JSON the line ends inside is marked once, by the parser;
  # the step's {name} waits for rows that can be read (found by the
  # backend's recipe_rows_spec, whose first run marked both).
  it "marks JSON that does not parse once, and not the fields it would name" do
    set_lint(%(Recipe: R\n  Make "{name}" under [[People]] with {"name": "Ana",))
      .should eq [{2, "Fix this JSON value: check its brackets, quotes and commas"}]
  end

  # Predicted: a JSON text block under the step fills the slot as a table
  # does.
  it "passes a JSON text block under the step" do
    body = "Recipe: R\n  Make \"{name}\" under [[People]] with:\n    \"\"\"json\n    [{\"name\": \"Ana\"}, {\"name\": \"Ben\"}]\n    \"\"\""
    set_lint(body).should be_empty
  end

  # Predicted: rows given to a slot of another kind are marked, naming it.
  it "marks rows given to a text slot" do
    set_lint(%(Recipe: R\n  Make {"name": "Ana"} under [[People]]))
      .should eq [{2, "Make's {title} is text; a JSON value is rows."}]
  end

  # Predicted (RL8 unit 5, slice example 2): a row a name holds has its
  # columns known only once it is read, so `{name}` in the title is left
  # to the run, which fills it from the row or fails naming the column.
  it "leaves a row's fields to the run when a name holds the row" do
    vocabulary = own_vocab
    body = "Recipe: Add the team\n  Rows of [[People]] as team\n  Make pages for team under [[People]]\n\n" \
           "Verb: Make pages for {person: row} under {parent: note}\n  Doc: One page.\n  person: the row\n  parent: where it goes\n" \
           "  Make note \"{name}\" under parent from template [[Person]] with person\n\n" \
           "Verb: Make pages for {team: rows} under {parent: note}\n  Doc: The first, then the rest.\n  team: the rows\n  parent: where they go\n" \
           "  Decompose team as person and others\n  Make pages for person under parent\n  Make pages for others under parent\n\n" \
           "Verb: Make pages for {team: no rows} under {parent: note}\n  Doc: No one is left.\n  team: the rows\n  parent: unused"
    BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 1_i64, title: "R").run
      .reject(&.info).map { |p| {p.line, p.message} }.should be_empty
  end
end

describe "running a step given rows, through burl's own Make note (RL4; RL8 unit 4b1)" do
  # Predicted (AC 1, 2): one write window, both notes made, each with its
  # row filled as the run reads it -- Ben's {today} is the run's day, not
  # the clock's -- and one Done per row, labeled by the row's first cell.
  it "makes a note per row in one write, filling {today} with the run's day" do
    host = RowsHost.new(SET_TITLES)
    run = set_run(OWN_PEOPLE, host)
    run.step!.should be_true
    host.windows.should eq 1
    host.made.map { |m| {m[0], m[1]} }.should eq [{"Ana", 5_i64}, {"Ben", 5_i64}]
    host.made[1][2].should eq({"name" => "Ben", "due" => "2026-08-23"})
    record = run.records[0]
    record.outcome.written?.should be_true
    record.items.map(&.label).should eq ["Ana", "Ben"]
    record.items.map(&.done.try(&.item)).should eq ["Ana", "Ben"]
    record.items[0].changes.map(&.before).should eq ["Ana"]
    run.status.done?.should be_true
  end

  # Predicted (AC 1): one undo takes both notes back, the last made first.
  it "takes both notes back in one undo, the last first" do
    host = RowsHost.new(SET_TITLES)
    run = set_run(OWN_PEOPLE, host)
    run.run!
    run.undo!
    host.undone.should eq ["Ben", "Ana"]
    host.made.should be_empty
  end

  # Predicted (AC 4; REVIEW 2153 item 3): row 2's title is blank, so the
  # step fails at row 2, the window rolls back Ana's note too, and the
  # record says which row, with row 1 listed as not kept.
  it "writes nothing when the second row fails, and says which row" do
    host = RowsHost.new(SET_TITLES)
    body = OWN_PEOPLE.sub("| Ben  | {today}    |", "|      | {today}    |")
    run = set_run(body, host)
    run.run!
    host.made.should be_empty
    run.status.failed?.should be_true
    record = run.records[0]
    record.outcome.failed?.should be_true
    record.failed_item.should eq 2
    record.reason.should eq "a new note needs a title; nothing was made"
    record.items.map(&.label).should eq ["Ana"]
    record.items[0].done.should be_nil
    run.wrote?.should be_false
  end

  # Predicted (REVIEW 2153 item 2): preview lists each row's changes under
  # it, and says what it cannot predict once for the step.
  it "previews each row's changes under the row" do
    sight = set_run(OWN_PEOPLE, RowsHost.new(SET_TITLES)).preview[0]
    sight.items.map(&.label).should eq ["Ana", "Ben"]
    sight.items.map(&.changes.map(&.before)).should eq [["Ana"], ["Ben"]]
    sight.unpredicted.should eq ["each new note's id"]
    sight.reason.should be_nil
  end

  # Predicted: a preview whose row 2 would fail says so at row 2.
  it "previews a failing row as the row it fails at" do
    body = OWN_PEOPLE.sub("| Ben  | {today}    |", "|      | {today}    |")
    sight = set_run(body, RowsHost.new(SET_TITLES)).preview[0]
    sight.failed_item.should eq 2
    sight.reason.should eq "would fail: a new note needs a title; nothing was made"
  end
end
