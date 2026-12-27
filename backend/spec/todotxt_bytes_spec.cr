require "./spec_helper"
require "../src/burl/mcp"

# A todo.txt line that is not UTF-8 is no task, and the notebook's other
# tasks are listed and written. Helpers are prefixed `tb_`.

private def tb_with(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "Bytes", body: "a\xFF\nbuy milk +home", format: "todotxt")
    yield notes, Burl::MCP::Tools.new(notes, db), note, db
  end
end

describe "a todo.txt line that is not UTF-8" do
  it "is no task, and the lines beside it are" do
    Burl::Tasks.of_body(1_i64, "N", "a\xFF\nbuy milk\n(A) \xFF", "todotxt").map(&.line).should eq([1])
  end

  it "leaves the whole notebook's tasks listed" do
    tb_with do |_, tools, _, db|
      Burl::Tasks.new(db.db).all.map(&.line).should eq([1])
      tools.call("burl_task_list", JSON.parse("{}")).to_s.should contain("buy milk")
      tools.call("burl_search_vocabulary", JSON.parse("{}")).to_s.should contain("home")
    end
  end

  it "keeps its bytes when the next line is ticked" do
    tb_with do |notes, tools, note|
      tools.call("burl_task_complete", JSON.parse(%({"note_id":#{note.id},"line":1})))
      lines = notes.find(note.id).not_nil!.body.split('\n')
      lines[0].should eq("a\xFF")
      lines[1].should start_with("x ")
    end
  end
end
