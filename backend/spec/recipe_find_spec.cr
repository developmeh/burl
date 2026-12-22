require "./spec_helper"

# Epic RECIPES 2 (note 2883), slice 1: finding the thing a place names in a
# notebook (SPEC 2, *Finding things in a note* and *Places*). Each example
# gives the 0-based lines it predicted.

private PLAN = [
  "# Plan",               # 0
  "Draft: one",           # 1
  "## Costs",             # 2
  "| Item | Price |",     # 3
  "|---|---|",            # 4
  "| Pump | 12 |",        # 5
  "",                     # 6
  "### Old",              # 7
  "| Item |",             # 8
  "|---|",                # 9
  "| Hose |",             # 10
  "",                     # 11
  "## Log",               # 12
  "- [ ] Call Ana +home", # 13
  "- [x] Pay +home",      # 14
  "```sh",                # 15
  "Draft: two",           # 16
  "```",                  # 17
  "",                     # 18
]

private alias Spot = BurlRecipe::Run::Spot

private def finding(body : Array(String), format : String = "markdown", & : Burl::Recipe::Run::VerbsHost, Int64, Array(String) ->) : Nil
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "Plan", body: body.join('\n'), format: format)
    host = Burl::Recipe::Run::VerbsHost.new(notes, Burl::Recipe::Vocabulary.of(notes))
    yield host, note.id, notes.blocks.of(note.id).map(&.stable_id)
  end
end

private def lines_found(body : Array(String), query : String, format = "markdown") : Array({Array(Int32), Array(Int32)})
  found = [] of {Array(Int32), Array(Int32)}
  finding(body, format) do |host, note, ids|
    found = host.find(BurlRecipe::Run::Ask.new(note, query: BurlRecipe::Filled.typed(query)))
      .map { |spot| {spot.lines.map { |id| ids.index!(id) }, spot.inside.map { |id| ids.index!(id) }} }
  end
  found
end

private def words_found(type : String, how : String?, words : BurlRecipe::Filled?, format = "markdown", body = PLAN) : Array(Int32)
  found = [] of Int32
  finding(body, format) do |host, note, ids|
    found = host.find(BurlRecipe::Run::Ask.new(note, type, how, words)).map { |spot| ids.index!(spot.line) }
  end
  found
end

private def typed(text : String) : BurlRecipe::Filled
  BurlRecipe::Filled.typed(text)
end

describe "Finding a thing in a note" do
  it "gives a heading its whole section, less the blank lines at its end" do
    lines_found(PLAN, "h2[Costs]").should eq [{(2..10).to_a, (3..10).to_a}]
    lines_found(PLAN, "h2[Log]").should eq [{(12..17).to_a, (13..17).to_a}]
  end

  it "tells anywhere under from directly under" do
    lines_found(PLAN, "h2[Costs] table").map(&.[0]).should eq [[3, 4, 5], [8, 9, 10]]
    lines_found(PLAN, "h2[Costs] > table").should eq [{[3, 4, 5], [5]}]
    lines_found(PLAN, "h1 > h2").map(&.[0].first).should eq [2, 12]
    lines_found(PLAN, "h1 > h3").should be_empty
  end

  it "finds a code block by its language, and no line inside one" do
    lines_found(PLAN, "code[sh]").should eq [{[15, 16, 17], [16]}]
    lines_found(PLAN, "line[Draft: *]").map(&.[0]).should eq [[1]]
  end

  it "finds in words: a name whole, a glob, a type alone" do
    words_found("heading", "named", typed("costs")).should eq [2]
    words_found("heading", "named", typed("cost")).should be_empty
    words_found("table", "named", typed("Old")).should eq [8]
    words_found("code", "named", typed("Log")).should eq [15]
    words_found("line", "like", typed("draft: *")).should eq [1]
    words_found("h2", nil, nil).should eq [2, 12]
  end

  it "takes a value as text" do
    words_found("line", "like", BurlRecipe::Filled.new([{"*", true}])).should be_empty
    words_found("task", "matching", BurlRecipe::Filled.new([{"+home", true}])).should eq [13, 14]
    words_found("task", "matching", BurlRecipe::Filled.new([{"-Ana", true}])).should be_empty
  end

  it "finds a checkbox and a todo.txt line as a task" do
    words_found("task", "matching", typed("+home")).should eq [13, 14]
    words_found("task", "like", typed("call *")).should eq [13]
    todo = ["Call Ana +home", "", "x Pay +work"]
    words_found("task", "matching", typed("+home"), "todotxt", todo).should eq [0]
    lines_found(todo, "+work", "todotxt").map(&.[0]).should eq [[2]]
  end

  it "reads a query in a plain note as a glob over each line" do
    lines_found(["one", "h2[Costs]", "one more"], "one*", "plain").map(&.[0]).should eq [[0], [2]]
  end

  it "says so for a type the note's format has not got" do
    expect_raises(BurlRecipe::Refused, "Plan is not a markdown note, so it has no headings") do
      words_found("heading", nil, nil, "todotxt", ["a"])
    end
  end

  it "finds again what a name holds, after lines above it were added" do
    finding(PLAN) do |host, note, ids|
      host.notes.set_body_lines(note, [{nil.as(String?), "first"}] + ids.zip(PLAN).map { |id, text| {id.as(String?), text} })
      host.spot(BurlRecipe::HeadingItem.new(note, ids[2], "Costs", 2)).lines.should eq ids[2..10]
      host.spot(BurlRecipe::CodeItem.new(note, ids[15], "sh", "Draft: two")).inside.should eq [ids[16]]
      host.spot(BurlRecipe::LineItem.new(note, ids[1], "Draft: one")).lines.should eq [ids[1]]
      host.field(BurlRecipe::HeadingItem.new(note, ids[7], "Old", 3), "text").should eq "| Item |\n|---|\n| Hose |"
    end
  end

  # Predicted: a task is found by its line's id after its words changed, and
  # a row says the note and line it was read from.
  it "finds a task whose words changed, and a row's own line" do
    finding(PLAN) do |host, note, ids|
      task = host.collection(note, BurlRecipe::Kind::Tasks).as(BurlRecipe::Tasks).items[0]
      at = ids.index!(task.id)
      changed = ids.zip(PLAN).map { |id, text| {id.as(String?), id == task.id ? "#{text} due:2026-12-24" : text} }
      host.notes.set_body_lines(note, changed)
      host.spot(task).lines[0].should eq ids[at]
      row = host.collection(note, BurlRecipe::Kind::Rows).as(BurlRecipe::Rows).items[0]
      {row.note, PLAN[ids.index!(row.id)].includes?(row.key)}.should eq({note, true})
    end
  end

  it "stops for a thing that is gone" do
    finding(PLAN) do |host, note, ids|
      kept = ids.zip(PLAN).reject { |id, _| id == ids[2] }
      host.notes.set_body_lines(note, kept.map { |id, text| {id.as(String?), text} })
      expect_raises(BurlRecipe::Refused, "the heading Costs is no longer in Plan") do
        host.spot(BurlRecipe::HeadingItem.new(note, ids[2], "Costs", 2))
      end
    end
  end
end

describe "Find in a notebook" do
  # The rows of both tables, the things themselves, and a checkbox as a task
  # that is found again where it stands.
  it "gives the things a query finds, by the note's format" do
    finding(PLAN) do |host, note, ids|
      ask = ->(query : String) { host.things([note], BurlRecipe::Run::Ask.new(note, query: typed(query)))[note]? }
      rows = ask.call("h2[Costs] table").as(BurlRecipe::Rows)
      rows.columns.should eq ["Item", "Price"]
      rows.items.map(&.cells.values).should eq [["Pump", "12"], ["Hose", ""]]
      ask.call("h2").as(BurlRecipe::Headings).items.map { |h| {h.words, h.level, h.line} }
        .should eq [{"Costs", 2, ids[2]}, {"Log", 2, ids[12]}]
      ask.call("code[sh]").as(BurlRecipe::Codes).items.map(&.text).should eq ["Draft: two"]
      ask.call("h4").should be_nil
      tasks = ask.call("h2[Log] task").as(BurlRecipe::Tasks).items
      tasks.map { |t| {t.text, t.done} }.should eq [{"Call Ana +home", false}, {"Pay +home", true}]
      host.spot(tasks[1]).lines.should eq [ids[14]]
      BurlRecipe::TaskSets.part(tasks[0], "project").should eq "home"
      BurlRecipe::Task.from_json_any(tasks[1].to_json_any).should eq tasks[1]
    end
  end

  # SPEC 2, answer 1: Tasks of reads a markdown note's checkboxes, at the
  # top level, and a move of one stops, naming why.
  it "reads a markdown note's checkboxes as its tasks" do
    finding(["- [ ] Call Ana +home due:2026-12-24", "  - [ ] find her number", "- [x] Pay"]) do |host, note, _|
      tasks = host.collection(note, BurlRecipe::Kind::Tasks).as(BurlRecipe::Tasks)
      tasks.items.map { |t| {t.text, t.depth, t.done} }
        .should eq [{"Call Ana +home due:2026-12-24", 0, false}, {"find her number", 1, false}, {"Pay", 0, true}]
      host.matching(tasks, "due:2026-12-24", "2026-12-21").items.size.should eq 1
      todo = host.notes.create(nil, "Today", body: "", format: "todotxt")
      args = JSON.parse({"n" => todo.id, "t" => tasks.items[0].to_json_any}.to_json)
      expect_raises(BurlRecipe::Refused, "Plan is not a todo.txt note") do
        host.preview("tasks.move_one", args)
      end
    end
  end
end

describe "Find in a list of notes" do
  # burl-coordinator, 2026-12-21, from REVIEW 2890: contents built from
  # pages' headings read many notes, so a list is one read of their lines.
  it "reads each note's own things, and names a note whose format has none" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      one = notes.create(nil, "One", body: "## a\n## b")
      two = notes.create(nil, "Two", body: "text")
      raw = notes.create(nil, "Raw", body: "## a", format: "plain")
      host = Burl::Recipe::Run::VerbsHost.new(notes, Burl::Recipe::Vocabulary.of(notes))
      found = host.things([one.id, two.id], BurlRecipe::Run::Ask.new(one.id, "h2"))
      found.keys.should eq [one.id]
      found[one.id].as(BurlRecipe::Headings).item_labels.should eq ["a", "b"]
      expect_raises(BurlRecipe::Refused, "Raw is not a markdown note, so it has no headings") do
        host.things([one.id, raw.id], BurlRecipe::Run::Ask.new(one.id, "h2"))
      end
    end
  end
end

describe "An indented code block" do
  # Predicted: with no fence, its first line is inside it too.
  it "has all of its lines inside it" do
    lines_found(["a", "", "    ls", "    pwd", "", "end"], "code").should eq [{[2, 3], [2, 3]}]
    lines_found(["```sh", "ls", "```"], "code").should eq [{[0, 1, 2], [1]}]
  end
end

describe "Tasks of notes and Notes of tasks, in a notebook" do
  # Predicted: a todo.txt line and a markdown checkbox are both tasks; the
  # notes come in the order asked for, with whether each is archived.
  it "reads the tasks of each note, and names the notes" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      todo = notes.create(nil, "Inbox", body: "Buy stamps\nx 2026-12-20 Pay", format: "todotxt")
      page = notes.create(nil, "Page", body: "- [ ] Call\n\ntext")
      host = Burl::Recipe::Run::VerbsHost.new(notes, Burl::Recipe::Vocabulary.of(notes))
      found = host.things([page.id, todo.id], BurlRecipe::Run::Ask.new(page.id, "task"))
      found[page.id].as(BurlRecipe::Tasks).items.map(&.text).should eq ["Call"]
      found[todo.id].as(BurlRecipe::Tasks).items.map(&.text).should eq ["Buy stamps", "Pay"]
      notes.set_archived(page.id, true)
      host.notes([todo.id, page.id]).items.map { |n| {n.title, n.archived} }.should eq [{"Inbox", false}, {"Page", true}]
      expect_raises(BurlRecipe::Refused, "No note with id 999") { host.notes([999_i64]) }
    end
  end

  # Predicted: a note in Deleted says so here as it does from `Notes of`, so
  # `with status` picks it for neither word.
  it "says which of the notes are in Deleted" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      kept = notes.create(nil, "Kept", body: "text")
      gone = notes.create(nil, "Gone", body: "text")
      Burl::Deleted.trash!(notes, gone.id)
      host = Burl::Recipe::Run::VerbsHost.new(notes, Burl::Recipe::Vocabulary.of(notes))
      host.notes([gone.id, kept.id]).items.map { |n| {n.title, n.deleted} }.should eq [{"Gone", true}, {"Kept", false}]
    end
  end
end
