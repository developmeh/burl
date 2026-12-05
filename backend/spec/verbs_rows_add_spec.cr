require "./spec_helper"

# Plan 430 RL5: rows.add, `Add rows to {n: note} from {t: tasks}`, as a set
# step runs it for one task (`_item`); the row-append core it shares with
# burl_table_add_row (TableRows); and the host's reading of a markdown
# note's first table as rows. Each example says what was predicted.

private MOVED = "Moved tasks\n\n| Task | Date |\n| --- | --- |\n| Buy stamps +home | 2026-12-01 |"

private def ra_verb : Burl::Verbs::VerbForward
  Burl::Verbs.find("rows.add").not_nil!
end

private def ra_args(task : String, inbox : Int64, to : Int64) : Burl::Verbs::Args
  item = BurlRecipe::TaskSets.task(inbox, task).not_nil!.to_json_any
  Burl::Verbs::Args.new(JSON::Any.new({"_item" => item, "n" => JSON::Any.new(to),
                                       "_run_today" => JSON::Any.new("2026-12-04")} of String => JSON::Any))
end

private def ra_body(notes : Burl::Notes, id : Int64) : String
  notes.find(id).not_nil!.body
end

describe "Burl::TableRows (plan 430, RL5)" do
  # Predicted: the row goes after the table's last row, as a new line
  # with no id, and the lines around it keep theirs.
  it "adds a row after a table's last row" do
    lines = MOVED.split('\n').map_with_index { |text, i| {"id#{i}".as(String?), text} }
    added = Burl::TableRows.add(lines, 0, ["Call plumber +home", "2026-12-04"])
    added.lines.map(&.[1]).last.should eq("| Call plumber +home | 2026-12-04 |")
    added.lines.last[0].should be_nil
    added.lines[0...-1].should eq(lines)
    added.after.should eq(4)
  end

  it "names how many tables there are when the one asked for is not there" do
    lines = [{"a".as(String?), "no table here"}]
    expect_raises(Burl::TableRows::NoTable, "has 0 tables, so there is no table 0") do
      Burl::TableRows.add(lines, 0, ["x"])
    end
  end
end

describe "rows.add (plan 430, RL5)" do
  it "is a verb with the pattern Paul picked, and no MCP tool" do
    spec = ra_verb.verb_spec
    spec.pattern.should eq("Add rows to {n: note} from {t: tasks}")
    spec.mcp.should be_false
  end

  # Predicted: the task's text in the first column, the run's day in the
  # Date column; the undo takes the row back out.
  it "adds a row for a task, dated the run's day, and undoes it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", format: "todotxt", body: "Call plumber +home")
      moved = notes.create(nil, "Moved", format: "markdown", body: MOVED)
      args = ra_args("Call plumber +home", inbox.id, moved.id)
      ra_verb.preview(notes, args).changes.map(&.note_id).should eq([moved.id])
      done = ra_verb.run(notes, args)
      ra_body(notes, moved.id).should eq(MOVED + "\n| Call plumber +home | 2026-12-04 |")
      ra_verb.undo(notes, done.undo)
      ra_body(notes, moved.id).should eq(MOVED)
    end
  end

  # Predicted (ruling 8): Moved's first column has Buy stamps already.
  it "leaves a task the table already has in its first column" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", format: "todotxt", body: "Buy stamps +home")
      moved = notes.create(nil, "Moved", format: "markdown", body: MOVED)
      preview = ra_verb.preview(notes, ra_args("x 2026-12-04 Buy stamps +home", inbox.id, moved.id))
      preview.changes.should be_empty
      preview.kept.should eq(["Buy stamps +home: already in Moved"])
    end
  end

  it "refuses a note with no table" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", format: "todotxt", body: "Call plumber +home")
      page = notes.create(nil, "Page", format: "markdown", body: "words")
      expect_raises(Burl::Verbs::Refused, "Page has no table") do
        ra_verb.preview(notes, ra_args("Call plumber +home", inbox.id, page.id))
      end
    end
  end
end

describe "VerbsHost#collection, rows (plan 430, RL5)" do
  # Predicted: the first table's header as the columns, each row's cells
  # by column.
  it "reads a markdown note's first table as rows" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      moved = notes.create(nil, "Moved", format: "markdown", body: MOVED)
      host = Burl::Recipe::Run::VerbsHost.new(notes, Burl::Recipe::Vocabulary.of(notes))
      rows = host.collection(moved.id, BurlRecipe::Kind::Rows).as(BurlRecipe::Rows)
      rows.columns.should eq(["Task", "Date"])
      rows.items.map(&.cells).should eq([{"Task" => "Buy stamps +home", "Date" => "2026-12-01"}])
    end
  end

  it "refuses a note with no table" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", format: "todotxt", body: "| a | b |")
      host = Burl::Recipe::Run::VerbsHost.new(notes, Burl::Recipe::Vocabulary.of(notes))
      expect_raises(Burl::Verbs::Refused, "Inbox has no table") do
        host.collection(inbox.id, BurlRecipe::Kind::Rows)
      end
    end
  end
end
