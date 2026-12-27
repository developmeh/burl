require "./spec_helper"
require "../src/burl/mcp"

# Whether a markdown task is done is what the box on its line says, and
# nothing later in the line or under it. Helpers are prefixed `mtb_`.

private def mtb_done(body : String) : Array({Int32, Bool})
  Burl::Tasks.of_body(1_i64, "N", body, "markdown").map { |task| {task.line, task.done} }
end

describe "a markdown task's done mark" do
  {"- [ ] mark it [x]", "- [ ] [X] marks the spot", "- [ ] see [x](http://x)"}.each do |body|
    it "is open for #{body.inspect}" do
      mtb_done(body).should eq([{0, false}])
    end
  end

  it "is open where a later line holds a ticked box" do
    mtb_done("- [ ] a\n      - [x] b").should eq([{0, false}])
  end

  it "is done for a ticked box" do
    mtb_done("- [x] a\n- [X] b [ ]").should eq([{0, true}, {1, true}])
  end

  it "ticks and reopens a line whose words hold [x]" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "N", body: "- [ ] mark it [x]", format: "markdown")
      tools = Burl::MCP::Tools.new(notes, db)
      tools.call("burl_task_complete", JSON.parse(%({"note_id":#{note.id},"line":0})))
      notes.find(note.id).not_nil!.body.should start_with("- [x] ")
      tools.call("burl_task_complete", JSON.parse(%({"note_id":#{note.id},"line":0,"done":false})))
      mtb_done(notes.find(note.id).not_nil!.body).should eq([{0, false}])
    end
  end
end
