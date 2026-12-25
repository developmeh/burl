require "./spec_helper"
require "../src/burl/mcp"

# A `burl_task_edit` with new text drops every key:value pair the text does
# not carry, and its answer did not say which (audit, note 3045). The
# answer names what an edit removed, in `dropped`.

private def dropped_args(value) : JSON::Any
  JSON.parse(value.to_json)
end

private def dropped(line : String, edit) : Array(String)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    tools = Burl::MCP::Tools.new(notes, db)
    note = notes.create(nil, "T", body: line, format: Burl::Tasks::FORMAT)
    args = {note_id: note.id, line: 0}.merge(edit)
    answer = JSON.parse(tools.call("burl_task_edit", dropped_args(args)))
    return answer["dropped"].as_a.map(&.as_s)
  end
  raise "unreachable"
end

private LINE = "(A) 2026-01-01 pay rent due:2026-02-01 est:3h"

describe "burl_task_edit and what an edit removed" do
  it "names the pairs new text left out" do
    dropped(LINE, {text: "pay the rent"}).should eq(["due:2026-02-01", "est:3h"])
  end

  it "does not name a pair the same call passes again" do
    dropped(LINE, {text: "pay the rent", due: "2026-03-01"}).should eq(["est:3h"])
    dropped(LINE, {text: "pay the rent", kv: "est:4h"}).should eq(["due:2026-02-01"])
  end

  it "names a due date or a priority cleared with null" do
    dropped(LINE, {due: nil}).should eq(["due:2026-02-01"])
    dropped(LINE, {priority: nil}).should eq(["(A)"])
  end

  it "is empty where nothing was removed" do
    empty = [] of String
    dropped(LINE, {priority: "B"}).should eq(empty)
    dropped(LINE, {kv: "est:4h"}).should eq(empty)
    dropped(LINE, {done: true}).should eq(empty)
    dropped(LINE, {text: "pay rent", kv: "est:3h", due: "2026-02-01"}).should eq(empty)
  end

  it "says so" do
    with_test_db do |db|
      tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db), db)
      tool = tools.definitions.find! { |definition| definition.name == "burl_task_edit" }
      tool.description.should contain("dropped names")
      Burl::MCP::Tools::HELP_TOPICS["task-writes"].should contain("dropped")
    end
  end
end
