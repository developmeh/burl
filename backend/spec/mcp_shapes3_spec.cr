require "./spec_helper"
require "../src/burl/mcp"

# MCP-SHAPES-3 (plan 2270, section C's "missing id, text or stable_id").
# Agents gave these tools the names other burl tools use, and burl-mcp
# refused each with "Missing required argument" (fleet-post
# failures.jsonl, 2026-10-30 to 2026-12-06):
#
# - burl_note_append: {body, id} 10, {note_id, text} 5, {note_id} 1
# - burl_note_read: {note_id} 6, {note} 2
# - burl_guidance_read: {note_id} 4, {note} 3
# - burl_note_set_line: `line` or `line_id` for stable_id 7, note_id for id 1
#
# Each now takes the alias, its schema lists both names and requires
# neither, and a call with neither says first what it needs. As in
# mcp_shapes2_spec.cr, every call is checked against the schema a client
# is given before the tool runs, so a schema that still required the
# canonical name would fail here.

private def shapes3_client_refusal(tool : String, arguments : JSON::Any) : String?
  definition = Burl::MCP::Tools::DEFINITIONS.find { |d| d.name == tool } || raise "no tool #{tool}"
  schema = JSON.parse(definition.input_schema)
  (schema["required"]?.try(&.as_a) || [] of JSON::Any).each do |key|
    return "Missing required argument: #{key.as_s}" unless arguments.as_h.has_key?(key.as_s)
  end
  properties = schema["properties"].as_h
  arguments.as_h.each do |key, value|
    declared = properties[key]?.try(&.["type"]?) || next
    types = declared.as_a? ? declared.as_a.map(&.as_s) : [declared.as_s]
    ok = types.any? do |type|
      case type
      when "integer" then !value.as_i64?.nil?
      when "string"  then !value.as_s?.nil?
      when "boolean" then !value.as_bool?.nil?
      else                true
      end
    end
    return "#{key} has the wrong type for the schema" unless ok
  end
  nil
end

private def shapes3_call(tools : Burl::MCP::Tools, tool : String, json : String) : String
  arguments = JSON.parse(json)
  if refusal = shapes3_client_refusal(tool, arguments)
    return "client: #{refusal}"
  end
  tools.call(tool, arguments)
rescue error : Burl::MCP::Tools::ToolFailure
  "server: #{error.message}"
end

private def with_shapes3_tools(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    yield Burl::MCP::Tools.new(notes, db), notes
  end
end

private SHAPES3_ID_REQUIRED = "id is required: the note's integer id"

describe "MCP-SHAPES-3: id, text and stable_id under the names agents use" do
  it "appends with note_id for id, and body for text" do
    with_shapes3_tools do |tools, notes|
      note = notes.create(nil, "Log", body: "first")
      shapes3_call(tools, "burl_note_append", %({"note_id":#{note.id},"text":"second"})).should_not start_with("server:")
      shapes3_call(tools, "burl_note_append", %({"id":#{note.id},"body":"third"})).should_not start_with("server:")
      notes.find(note.id).not_nil!.body.should eq("first\n\nsecond\n\nthird")
    end
  end

  it "reads a note, and its guidance, by note_id or note" do
    with_shapes3_tools do |tools, notes|
      note = notes.create(nil, "Plain", body: "one line")
      JSON.parse(shapes3_call(tools, "burl_note_read", %({"note_id":#{note.id}})))["id"].should eq(note.id)
      JSON.parse(shapes3_call(tools, "burl_note_read", %({"note":#{note.id}})))["id"].should eq(note.id)
      shapes3_call(tools, "burl_guidance_read", %({"note_id":#{note.id}})).should_not start_with("server:")
      shapes3_call(tools, "burl_guidance_read", %({"note":#{note.id}})).should_not start_with("server:")
    end
  end

  it "sets a line by line_id or line when it is a stable id, and by note_id for id" do
    with_shapes3_tools do |tools, notes|
      note = notes.create(nil, "Lines", body: "alpha\nbeta")
      read = JSON.parse(shapes3_call(tools, "burl_note_read", %({"id":#{note.id}})))
      second = read["blocks"].as_a[1].as_s
      hash = read["hash"].as_s
      result = shapes3_call(tools, "burl_note_set_line",
        %({"note_id":#{note.id},"line_id":"#{second}","text":"gamma","base":"#{hash}"}))
      result.should_not start_with("server:")
      notes.find(note.id).not_nil!.body.should eq("alpha\ngamma")
    end
  end

  it "refuses a line number given as line, naming where stable ids come from" do
    with_shapes3_tools do |tools, notes|
      note = notes.create(nil, "Lines", body: "alpha\nbeta")
      hash = JSON.parse(shapes3_call(tools, "burl_note_read", %({"id":#{note.id}})))["hash"].as_s
      shapes3_call(tools, "burl_note_set_line", %({"id":#{note.id},"line":2,"text":"gamma","base":"#{hash}"}))
        .should start_with("server: stable_id takes a line's stable_id, not its number")
    end
  end

  it "says first what it needs when no name for it is given" do
    with_shapes3_tools do |tools, notes|
      note = notes.create(nil, "Plain")
      shapes3_call(tools, "burl_note_read", %({})).should start_with("server: #{SHAPES3_ID_REQUIRED}")
      shapes3_call(tools, "burl_guidance_read", %({})).should start_with("server: #{SHAPES3_ID_REQUIRED}")
      shapes3_call(tools, "burl_note_append", %({"text":"x"})).should start_with("server: #{SHAPES3_ID_REQUIRED}")
      shapes3_call(tools, "burl_note_append", %({"id":#{note.id}})).should start_with("server: text is required")
      shapes3_call(tools, "burl_note_set_line", %({"id":#{note.id},"text":"x","force":true}))
        .should start_with("server: stable_id is required")
    end
  end

  it "refuses two names that disagree" do
    with_shapes3_tools do |tools, notes|
      note = notes.create(nil, "Plain")
      shapes3_call(tools, "burl_note_read", %({"id":#{note.id},"note_id":#{note.id + 1}}))
        .should start_with("server: id and note_id name different notes")
    end
  end
end
