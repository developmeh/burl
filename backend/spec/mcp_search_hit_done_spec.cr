require "./spec_helper"
require "../src/burl/mcp"

# Plan 284's backlog, from #539: without include_done, burl_search_query
# and burl_view_run list a completed task in done.count only, and their
# hit lines used to carry its line anyway. Now the lines withhold it too,
# with the context lines that were there only for it, and count it in
# lines.done_count.

# Hits on lines 0, 2 (the completed task) and 5. With one context line,
# line 1 neighbours 0 and 2, line 3 neighbours only 2, line 4 only 5.
private BODY = "open alpha one\nfiller one\nx 2026-01-01 alpha done\nfiller two\nfiller three\nopen alpha two"

private def with_alpha(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "Alpha", body: BODY, format: "todotxt")
    yield Burl::MCP::Tools.new(notes, db), notes, note.id
  end
end

private def query(tools : Burl::MCP::Tools, extra : String = "") : JSON::Any
  JSON.parse(tools.call("burl_search_query",
    JSON.parse(%({"find":"alpha","lines":1,"include_lines":true#{extra}}))))
end

private def line_numbers(answer : JSON::Any) : Array(Int32)
  answer["lines"]["lines"].as_a.map(&.["line"].as_i)
end

describe "burl_search_query's hit lines follow include_done (plan 284, from #539)" do
  it "withholds a completed task's line, and the context only it had, when include_done is omitted" do
    with_alpha do |tools, _, _|
      answer = query(tools)
      # The control: the task lists already withhold it.
      answer["done"]["count"].as_i.should eq(1)
      answer["done"]["tasks"].as_a.should be_empty
      line_numbers(answer).should eq([0, 1, 4, 5])
      answer["lines"]["count"].as_i.should eq(4)
      answer["lines"]["done_count"].as_i.should eq(1)
    end
  end

  it "keeps every line, and counts nothing withheld, when include_done is true" do
    with_alpha do |tools, _, _|
      answer = query(tools, %(,"include_done":true))
      answer["done"]["tasks"].as_a.size.should eq(1)
      line_numbers(answer).should eq([0, 1, 2, 3, 4, 5])
      answer["lines"]["done_count"].as_i.should eq(0)
    end
  end

  it "reports done_count even when the rows are not requested" do
    with_alpha do |tools, _, _|
      answer = JSON.parse(tools.call("burl_search_query", JSON.parse(%({"find":"alpha","lines":1}))))
      answer["lines"]["count"].as_i.should eq(4)
      answer["lines"]["done_count"].as_i.should eq(1)
    end
  end

  it "gives burl_view_run the same lines as the query it saves" do
    with_alpha do |tools, notes, _|
      view = notes.create(nil, "Alpha view", body: "find:alpha\nlines:1",
        format: Burl::Note::VIEW_FORMAT)
      ran = JSON.parse(tools.call("burl_view_run",
        JSON.parse(%({"id":#{view.id},"include_lines":true}))))
      line_numbers(ran).should eq([0, 1, 4, 5])
      ran["lines"].should eq(query(tools)["lines"])
    end
  end
end
