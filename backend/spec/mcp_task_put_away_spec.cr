require "./spec_helper"
require "../src/burl/mcp"

# `burl_task_list` over the whole notebook used to list the tasks of
# archived and Deleted notes as open, unmarked, and an assistant worked on
# them (audit, note 3045). It follows the app's search: archived notes are
# left out unless asked for, and Deleted ones are never listed.

private def put_away_args(value) : JSON::Any
  JSON.parse(value.to_json)
end

private def listed(tools, arguments) : Array(String)
  answer = JSON.parse(tools.call("burl_task_list", put_away_args(arguments)))
  answer["open"]["tasks"].as_a.map(&.["text"].as_s).sort!
end

private def with_put_away(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    tools = Burl::MCP::Tools.new(notes, db)
    notes.create(nil, "Live", body: "live task +p", format: Burl::Tasks::FORMAT)
    old = notes.create(nil, "Old", body: "archived task +p", format: Burl::Tasks::FORMAT)
    gone = notes.create(nil, "Gone", body: "deleted task +p", format: Burl::Tasks::FORMAT)
    tools.call("burl_note_archive", put_away_args({id: old.id}))
    tools.call("burl_note_delete", put_away_args({id: gone.id}))
    yield tools, old.id, gone.id, db
  end
end

describe "burl_task_list and notes that are put away" do
  it "leaves out archived and Deleted notes' tasks" do
    with_put_away do |tools|
      listed(tools, NamedTuple.new).should eq(["live task +p"])
      listed(tools, {project: "p"}).should eq(["live task +p"])
      answer = JSON.parse(tools.call("burl_task_list", put_away_args(NamedTuple.new)))
      answer["open"]["count"].as_i.should eq(1)
    end
  end

  it "lists archived ones when asked, and still no Deleted one" do
    with_put_away do |tools|
      listed(tools, {archived: true}).should eq(["archived task +p", "live task +p"])
    end
  end

  it "lists a note named by its id, put away or not" do
    with_put_away do |tools, old, gone|
      listed(tools, {note_id: old}).should eq(["archived task +p"])
      listed(tools, {note_id: gone}).should eq(["deleted task +p"])
    end
  end

  it "says so" do
    with_put_away do |tools|
      tool = tools.definitions.find! { |definition| definition.name == "burl_task_list" }
      tool.description.should contain("Deleted ones never")
      tool.input_schema.should contain(%("archived":))
    end
  end

  # The window's task list and `burl tasks` read this scan too, and they
  # answer as before.
  it "leaves the scan itself as it was for its other readers" do
    with_put_away do |_tools, _old, _gone, db|
      Burl::Tasks.new(db.db).all.size.should eq(3)
    end
  end
end
