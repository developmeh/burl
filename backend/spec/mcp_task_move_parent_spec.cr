require "./spec_helper"
require "../src/burl/mcp"

# `burl_task_move` said it never re-parents and compared only depths, so a
# subtask moved in front of another parent's subtask changed parent (audit,
# note 3045). The window has no task move to follow: the tool's own words
# are the rule.

private def move_args(value) : JSON::Any
  JSON.parse(value.to_json)
end

private def with_two_parents(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "T", body: "p1\n  a\n  c\np2\n  b", format: Burl::Tasks::FORMAT)
    yield Burl::MCP::Tools.new(notes, db), notes, note.id
  end
end

describe "burl_task_move and the parent" do
  it "does not move a subtask under another parent" do
    with_two_parents do |tools, notes, id|
      expect_raises(Burl::MCP::Tools::ToolFailure, /never re-parents/) do
        tools.call("burl_task_move", move_args({note_id: id, line: 4, before_line: 1}))
      end
      notes.find(id).not_nil!.body.should eq("p1\n  a\n  c\np2\n  b")
    end
  end

  it "still moves a subtask among its own parent's subtasks" do
    with_two_parents do |tools, notes, id|
      tools.call("burl_task_move", move_args({note_id: id, line: 2, before_line: 1}))
      notes.find(id).not_nil!.body.should eq("p1\n  c\n  a\np2\n  b")
    end
  end

  it "still moves a task with no parent, its subtasks with it" do
    with_two_parents do |tools, notes, id|
      tools.call("burl_task_move", move_args({note_id: id, line: 3, before_line: 0}))
      notes.find(id).not_nil!.body.should eq("p2\n  b\np1\n  a\n  c")
    end
  end
end
