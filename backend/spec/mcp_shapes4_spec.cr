require "./spec_helper"
require "../src/burl/mcp"

# MCP-SHAPES-4 (plan 2270, section C's last three rows). What agents sent,
# from fleet-post failures.jsonl (2026-10-30 to 2026-12-06):
#
# - burl_note_set_body with base and body, 6 calls in 6 sessions. The
#   refusal ended "omit base", which Part B has since made a second
#   refusal: a write with neither base nor force is refused too.
# - burl_note_read with blocks "false", the string, 8 of 8 rows. Nobody
#   sent true, which spec 511 refuses on purpose and still does.
# - burl_task_complete kv, 5 rows: four values with a colon in them
#   (burl://note/... links, a file:line) and one bare word. The todo.txt
#   format cannot hold a colon in a value, so there is no second form
#   to accept; the refusal says first where that text goes instead.
#
# As in mcp_shapes3_spec.cr, each call is checked against the schema a
# client is given before the tool runs.

private def shapes4_client_refusal(tool : String, arguments : JSON::Any) : String?
  definition = Burl::MCP::Tools::DEFINITIONS.find { |d| d.name == tool } || raise "no tool #{tool}"
  schema = JSON.parse(definition.input_schema)
  (schema["required"]?.try(&.as_a) || [] of JSON::Any).each do |key|
    return "Missing required argument: #{key.as_s}" unless arguments.as_h.has_key?(key.as_s)
  end
  nil
end

private def shapes4_call(tools : Burl::MCP::Tools, tool : String, json : String) : String
  arguments = JSON.parse(json)
  if refusal = shapes4_client_refusal(tool, arguments)
    return "client: #{refusal}"
  end
  tools.call(tool, arguments)
rescue error : Burl::MCP::Tools::ToolFailure
  "server: #{error.message}"
end

private def with_shapes4_tools(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    yield Burl::MCP::Tools.new(notes, db), notes
  end
end

describe "MCP-SHAPES-4: set_body's base with body, blocks \"false\", and kv values" do
  it "answers base with body by saying first to send lines, and that force replaces without a base" do
    with_shapes4_tools do |tools, notes|
      note = notes.create(nil, "Log", body: "alpha\nbeta")
      read = JSON.parse(tools.call("burl_note_read", JSON.parse(%({"id":#{note.id}}))))
      base = read["hash"].as_s
      message = shapes4_call(tools, "burl_note_set_body",
        %({"id":#{note.id},"base":#{base.to_json},"body":#{"alpha\nBETA".to_json}}))
      message.should start_with("server: Send lines instead of body when you pass base:")
      message.should contain("force: true")
      message.should_not contain("omit base")
      notes.find(note.id).not_nil!.body.should eq("alpha\nbeta")

      # Both ways out the message names work as it says.
      ids = read["blocks"].as_a.map(&.as_s)
      lines = [{stable_id: ids[0], text: "alpha"}, {stable_id: ids[1], text: "BETA"}]
      shapes4_call(tools, "burl_note_set_body",
        %({"id":#{note.id},"base":#{base.to_json},"lines":#{lines.to_json}})).should_not start_with("server:")
      notes.find(note.id).not_nil!.body.should eq("alpha\nBETA")
      shapes4_call(tools, "burl_note_set_body",
        %({"id":#{note.id},"force":true,"body":"gamma"})).should_not start_with("server:")
    end
  end

  it "reads blocks \"false\" as false, and still refuses true and \"true\"" do
    with_shapes4_tools do |tools, notes|
      note = notes.create(nil, "Plain", body: "one\ntwo")
      read = JSON.parse(shapes4_call(tools, "burl_note_read", %({"id":#{note.id},"blocks":"false"})))
      read["blocks"].raw.should be_nil
      read["body"].should eq("one\ntwo")
      {"true", %("true")}.each do |bad|
        shapes4_call(tools, "burl_note_read", %({"id":#{note.id},"blocks":#{bad}}))
          .should start_with("server: blocks must be")
      end
    end
  end

  it "says first to put a value with a colon in the task's text, and that text takes it" do
    with_shapes4_tools do |tools, notes|
      note = notes.create(nil, "Todo", body: "Write the review", format: "todotxt")
      link = "review:burl://note/01a24ac73eef78df8ac45897b34059b6"
      message = shapes4_call(tools, "burl_task_complete",
        %({"note_id":#{note.id},"line":0,"kv":#{link.to_json}}))
      message.should start_with("server: Put #{link.inspect} in the task's text (burl_task_edit's text), not in kv:")
      message.should contain("colon")
      shapes4_call(tools, "burl_task_complete",
        %({"note_id":#{note.id},"line":0,"kv":"found:spec.cr:74"})).should start_with("server: Put \"found:spec.cr:74\"")
      notes.find(note.id).not_nil!.body.should eq("Write the review")

      shapes4_call(tools, "burl_task_edit",
        %({"note_id":#{note.id},"line":0,"text":"Write the review burl://note/01a24ac73eef78df8ac45897b34059b6"})).should_not start_with("server:")
    end
  end

  it "says first to put a bare word in the task's text, and keeps the general rule after it" do
    with_shapes4_tools do |tools, notes|
      note = notes.create(nil, "Todo", body: "Check the diff", format: "todotxt")
      message = shapes4_call(tools, "burl_task_complete",
        %({"note_id":#{note.id},"line":0,"kv":"dr:bbc36ceee5a9 nothing-else-moved"}))
      message.should start_with("server: Put \"nothing-else-moved\" in the task's text (burl_task_edit's text), not in kv:")
      message.should contain("kv must be whitespace-delimited key:value pairs")
      # A pair with an empty side has nothing to move: the general rule alone.
      shapes4_call(tools, "burl_task_complete", %({"note_id":#{note.id},"line":0,"kv":"due:"}))
        .should start_with("server: kv must be whitespace-delimited")
      notes.find(note.id).not_nil!.body.should eq("Check the diff")
    end
  end
end
