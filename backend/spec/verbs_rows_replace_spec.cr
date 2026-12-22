require "./spec_helper"

# Epic RECIPES 2, slice 2: `Replace rows of table named ... with {rows}`,
# and `Set` and `Clear` of a row's cell (SPEC 4; note 2877). Each example
# says what was predicted.

# A table whose Notes column is the person's own.
private RR_PLAN = "Top\n\n## Open\n\n| Task | Due | Notes |\n|---|---|---|\n| Call Ana | 1 May | ask first |\n| Pay  | | soon |\n\nend"

private def rr_run(notes : Burl::Notes, steps : String) : Burl::Recipe::Run
  body = "Recipe: R\n#{steps}"
  recipe = notes.create(nil, "R", body: body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  Burl::Recipe.lint(body, "recipe", vocabulary, recipe.id).map(&.message).should be_empty
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  Burl::Recipe::Run.new(notes, plan, vocabulary, Time.utc(2026, 12, 21))
end

# Plan's table rows after `steps`, and which of the note's lines kept their
# ids. Note Inbox holds one task, and note New the table `rows`. The
# preview is asked to write nothing and the undo to put all back.
private def rr_rows(steps : String, rows : String = "| Task |\n|---|", plan : String = RR_PLAN,
                    fails : String? = nil) : {Array(String), Array(String)}
  after, kept = [] of String, [] of String
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    id = notes.create(nil, "Plan", format: "markdown", body: plan).id
    notes.create(nil, "New", format: "markdown", body: rows)
    notes.create(nil, "Inbox", format: "todotxt", body: "Call {today}")
    ids = notes.blocks.of(id).map(&.stable_id)
    run = rr_run(notes, steps)
    run.preview
    notes.find(id).not_nil!.body.should eq plan
    run.run!
    run.records.compact_map(&.reason).should eq(fails ? [fails] : [] of String)
    lines = notes.blocks.of(id)
    after = lines.map(&.text).select(&.starts_with?("|"))[2..]
    kept = lines.select { |line| ids.includes?(line.stable_id) }.map(&.text)
    run.undo! unless notes.find(id).not_nil!.body == plan
    notes.find(id).not_nil!.body.should eq plan
    notes.blocks.of(id).map(&.stable_id).should eq ids
  end
  {after, kept}
end

private RR_FROM_NEW = %(  Rows of [[New]] as open\n  Replace rows of table named "Open" in [[Plan]] with open)

describe "Replace rows" do
  # Predicted: Call Ana keeps its line and Notes, Pay goes, and Write is
  # new, with its Notes empty.
  it "holds the new rows, in their order, and keeps a person's own column" do
    after, kept = rr_rows(RR_FROM_NEW, "| Due | Task |\n|---|---|\n| 3 May | Write |\n| 2 May | Call Ana |")
    after.should eq ["| Write | 3 May |  |", "| Call Ana | 2 May | ask first |"]
    kept.should contain "| Call Ana | 2 May | ask first |"
    kept.should_not contain "| Write | 3 May |  |"
  end

  # Predicted: Pay's spacing is as it was typed, since no cell of it differs.
  it "leaves a row that says the same as it is" do
    rr_rows(RR_FROM_NEW, "| Task |\n|---|\n| Call Ana |\n| Pay |")[0]
      .should eq ["| Call Ana | 1 May | ask first |", "| Pay  | | soon |"]
  end

  # Predicted: two rows with one first cell take the table's rows in turn.
  it "pairs rows with the same first cell in order" do
    plan = "## Open\n| Task | Notes |\n|---|---|\n| a | 1 |\n| a | 2 |"
    rr_rows(RR_FROM_NEW, "| Task |\n|---|\n| a |\n| a |\n| a |", plan)[0].should eq ["| a | 1 |", "| a | 2 |", "| a |  |"]
  end

  it "empties the table for an empty list, and fills an empty table" do
    rr_rows(RR_FROM_NEW)[0].should be_empty
    rr_rows(RR_FROM_NEW, "| Task |\n|---|\n| a |", "## Open\n| Task |\n|---|\nend")[0].should eq ["| a |"]
  end

  # Predicted: a typed table is given whole, each cell filled once, so the
  # words a cell's name brings in are not read as a name again.
  it "takes a table typed under the step" do
    steps = "  Tasks of [[Inbox]] as all\n  Decompose all as task and _\n  Destructure task as text\n" \
            "  Replace rows of table named \"Open\" in [[Plan]] with:\n" \
            "    | Task | Due |\n    | {text} | {today} |\n    | Pay | |"
    rr_rows(steps)[0].should eq ["| Call {today} | 2026-12-21 |  |", "| Pay  | | soon |"]
  end

  it "fills Date with the run's day for a new row" do
    rr_rows(RR_FROM_NEW, "| Task |\n|---|\n| a |", "## Open\n| Task | Date |\n|---|---|")[0].should eq ["| a | 2026-12-21 |"]
  end

  it "stops at a column the table has not got, and at no such table" do
    rr_rows(RR_FROM_NEW, "| Task | Who |\n|---|---|\n| a | me |",
      fails: "the table in Plan has no column Who; its columns are Task, Due, Notes")
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Plan", format: "markdown", body: "text").id
      expect_raises(Burl::Verbs::NotThere) { rr_verb(notes, id, "[]") }
    end
  end

  # Predicted: Pay's Notes goes with it, and its Due, which is empty, is
  # not listed.
  it "previews each cell that goes with its row" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Plan", format: "markdown", body: RR_PLAN).id
      args = Burl::Verbs::Args.new(JSON.parse(%({"tb":"Open","n":#{id},"t":[{"Task":"Call Ana"}]})))
      changes = Burl::Verbs.find("text.replace_rows").not_nil!.preview(notes, args).changes
      changes.map { |change| {change.field, change.before, change.after} }.last.should eq({"cell", "soon", "Notes of Pay"})
      changes.size.should eq 2
    end
  end
end

private def rr_verb(notes : Burl::Notes, id : Int64, rows : String) : Nil
  args = Burl::Verbs::Args.new(JSON.parse(%({"tb":"Open","n":#{id},"t":#{rows}})))
  Burl::Verbs.find("text.replace_rows").not_nil!.run(notes, args)
end

describe "Set and Clear of a row's cell" do
  # Predicted: the cell of the row the name holds, by its column in any
  # case, and the row keeps its line.
  it "writes and empties one cell" do
    first = %(  Find table named "Open" in [[Plan]] as rows\n  Decompose rows as row and _\n)
    after, kept = rr_rows(%(#{first}  Set "due" of row to "a | b"\n  Clear "Notes" of row))
    after.should eq ["| Call Ana | a \\| b |  |", "| Pay  | | soon |"]
    kept.size.should eq 10
  end

  it "writes one cell of each row in a list" do
    first = %(  Find table named "Open" in [[Plan]] as rows\n)
    rr_rows(%(#{first}  Set "Due" of rows to "{today}"))[0]
      .should eq ["| Call Ana | 2026-12-21 | ask first |", "| Pay  | 2026-12-21 | soon |"]
    rr_rows(%(#{first}  Clear "Notes" of rows))[0].map(&.split('|')[3].strip).should eq ["", ""]
  end

  it "stops at a column the table has not got, and at a row from no table" do
    rr_rows(%(  Find table named "Open" in [[Plan]] as rows\n  Decompose rows as row and _\n  Set "Who" of row to "me"),
      fails: "the table in Plan has no column Who; its columns are Task, Due, Notes")
    rr_rows(%(  Declare "a" and "b" as row\n  Set "Task" of row to "c"),
      fails: "this row was not read from a table, so there is no cell to write; take it from Rows of a note")
  end
end
