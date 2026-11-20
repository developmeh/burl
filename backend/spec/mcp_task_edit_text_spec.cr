require "./spec_helper"
require "../src/burl/mcp"

# #396 (plan 284 slice 2, shape A): burl_task_edit put `text` in the
# sentence slot and read nothing back, so on a line with no priority and
# no dates `text: "(A) ..."` wrote an (A) task and `text: "x ..."` a
# completed one, while the reply said priority null and done false, and
# the priority-order check never ran. Now the line is read back and the
# edit refused when the reading disagrees with what the tool models.

private def with_list(body : String, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "List", body: body, format: "todotxt")
    yield Burl::MCP::Tools.new(notes, db), notes, note.id
  end
end

private def edit(tools : Burl::MCP::Tools, id : Int64, extra : String) : JSON::Any
  JSON.parse(tools.call("burl_task_edit", JSON.parse(%({"note_id":#{id},"line":2,#{extra}}))))
end

# The row burl_task_list gives for line 2, open or done.
private def listed(tools : Burl::MCP::Tools, id : Int64) : JSON::Any
  answer = JSON.parse(tools.call("burl_task_list", JSON.parse(%({"note_id":#{id},"include_done":true}))))
  %w[open done].flat_map { |list| answer[list]["tasks"].as_a }
    .find! { |task| task["line"].as_i == 2 }
end

describe "burl_task_edit's text cannot set what its fields model (#396)" do
  body = "(A) First\n(B) Second\nThird"

  it "refuses text that would make a priority, names the priority argument, and writes nothing" do
    with_list(body) do |tools, notes, id|
      expect_raises(Burl::MCP::Tools::ToolFailure, /text begins with "\(A\)", which todo.txt reads as this line's priority.*priority argument \("A"\)/) do
        edit(tools, id, %("text":"(A) Promoted by text"))
      end
      notes.find(id).not_nil!.body.should eq(body)
    end
  end

  it "refuses text that would make a done mark, names done, and writes nothing" do
    with_list(body) do |tools, notes, id|
      expect_raises(Burl::MCP::Tools::ToolFailure, /text begins with "x ", which todo.txt reads as this line's done mark.*done: true/) do
        edit(tools, id, %("text":"x Done by text"))
      end
      notes.find(id).not_nil!.body.should eq(body)
    end
  end

  it "takes the same words as words where the line's dates keep them out of those slots" do
    with_list("(A) First\n(B) Second\n2026-01-01 Third") do |tools, _, id|
      reply = edit(tools, id, %("text":"(A) literal words"))
      reply["changed"].as_bool.should be_true
      row = listed(tools, id)
      row["priority"].raw.should be_nil
      reply["task"]["priority"].raw.should be_nil
      row["done"].as_bool.should be_false
    end
  end

  it "still sets a priority through the priority argument, and the reply agrees with the listing" do
    with_list(body) do |tools, _, id|
      reply = edit(tools, id, %("text":"Third renamed","priority":"C"))
      row = listed(tools, id)
      {reply["task"]["priority"].as_s, reply["task"]["text"].as_s}.should eq({"C", "Third renamed"})
      {row["priority"].as_s, row["text"].as_s}.should eq({"C", "Third renamed"})
    end
  end

  it "still completes through done: true with new text" do
    with_list(body) do |tools, _, id|
      reply = edit(tools, id, %("text":"Third done","done":true))
      reply["task"]["done"].as_bool.should be_true
      listed(tools, id)["done"].as_bool.should be_true
    end
  end
end
