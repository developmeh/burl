require "./spec_helper"

# Epic RECIPES 2 (note 2883), slice 1: finding the thing a place names in a
# notebook (SPEC 2, *Finding things in a note* and *Places*). Each example
# gives the 0-based lines it predicted.

private PLAN = [
  "# Plan",                       # 0
  "Draft: one",                   # 1
  "## Costs",                     # 2
  "| Item | Price |",             # 3
  "|---|---|",                    # 4
  "| Pump | 12 |",                # 5
  "",                             # 6
  "### Old",                      # 7
  "| Item |",                     # 8
  "|---|",                        # 9
  "| Hose |",                     # 10
  "",                             # 11
  "## Log",                       # 12
  "- [ ] Call Ana +home",         # 13
  "- [x] Pay +home",              # 14
  "```sh",                        # 15
  "Draft: two",                   # 16
  "```",                          # 17
  "",                             # 18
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
