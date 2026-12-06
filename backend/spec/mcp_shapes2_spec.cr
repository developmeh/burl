require "./spec_helper"
require "../src/burl/mcp"

# MCP-SHAPES-2, part A (plan 2270, note 2270's section C). Agents called
# burl_attachment_list, burl_attachment_add and burl_question_answers with
# `id` where the schema said `note_id` (52 calls, about 40 sessions), and
# burl_attachment_add with `file_path` where it said `path`. burl-mcp
# refused each with "Missing required argument: note_id" (its `arg_i64`;
# fleet-post failures.jsonl, where Claude Code appended the schema it had
# not loaded). The server now takes either name, or says first what it
# needs, and the schemas list both and require neither.
#
# Every call here goes through `shapes2_client_call`, which first checks
# the arguments against the schema a client is given, as a client that
# validates does, and only then calls the tool: a schema that still
# required `note_id` would refuse an `id` call before the server's alias
# could run.

# The client's check: each required property present, and each property
# given of a type the schema allows. Returns the client's refusal, or nil.
private def shapes2_client_refusal(tool : String, arguments : JSON::Any) : String?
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

# The tool's answer as the client delivers it: the client's refusal, the
# server's refusal, or the result.
private def shapes2_client_call(tools : Burl::MCP::Tools, tool : String, json : String) : String
  arguments = JSON.parse(json)
  if refusal = shapes2_client_refusal(tool, arguments)
    return "client: #{refusal}"
  end
  tools.call(tool, arguments)
rescue error : Burl::MCP::Tools::ToolFailure
  "server: #{error.message}"
end

private def with_shapes2_tools(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    yield Burl::MCP::Tools.new(notes, db), notes
  end
end

private def with_shapes2_file(&)
  dir = File.join(Dir.tempdir, "burl-shapes2-#{Random.rand(UInt32)}")
  Dir.mkdir_p(dir)
  path = File.join(dir, "hello.txt")
  File.write(path, "hello")
  begin
    yield path
  ensure
    FileUtils.rm_rf(dir)
  end
end

private SHAPES2_NOTE_REQUIRED = "note_id is required: the note's integer id, as burl_note_read or burl_tree gives it"

describe "MCP-SHAPES-2: note_id, id and path as agents send them" do
  it "lists a note's attachments by id, as an integer or the string agents send" do
    with_shapes2_tools do |tools, notes|
      note = notes.create(nil, "Has files")
      JSON.parse(shapes2_client_call(tools, "burl_attachment_list", %({"id":#{note.id}})))["note_id"].should eq(note.id)
      JSON.parse(shapes2_client_call(tools, "burl_attachment_list", %({"id":"#{note.id}"})))["note_id"].should eq(note.id)
      JSON.parse(shapes2_client_call(tools, "burl_attachment_list", %({"note_id":#{note.id}})))["note_id"].should eq(note.id)
    end
  end

  it "reads a note's questions by id" do
    with_shapes2_tools do |tools, notes|
      note = notes.create(nil, "REVIEW", body: "## Which one?\n\n- [ ] A\n- [ ] B\n", format: "markdown")
      answer = JSON.parse(shapes2_client_call(tools, "burl_question_answers", %({"id":"#{note.id}"})))
      answer["note_id"].should eq(note.id)
    end
  end

  it "attaches by id and file_path, the names agents reached for" do
    with_shapes2_tools do |tools, notes|
      note = notes.create(nil, "Has a file")
      with_shapes2_file do |path|
        added = JSON.parse(shapes2_client_call(tools, "burl_attachment_add", %({"id":"#{note.id}","file_path":#{path.to_json}})))
        added["filename"].should eq("hello.txt")
      end
    end
  end

  it "says first what it needs when neither name is given, from the server and not the client" do
    with_shapes2_tools do |tools, notes|
      note = notes.create(nil, "Has a file")
      shapes2_client_call(tools, "burl_attachment_list", %({})).should start_with("server: #{SHAPES2_NOTE_REQUIRED}")
      shapes2_client_call(tools, "burl_question_answers", %({})).should start_with("server: #{SHAPES2_NOTE_REQUIRED}")
      shapes2_client_call(tools, "burl_attachment_add", %({"path":"/x"})).should start_with("server: #{SHAPES2_NOTE_REQUIRED}")
      shapes2_client_call(tools, "burl_attachment_add", %({"note_id":#{note.id}}))
        .should start_with("server: path is required: the file's absolute path, on the machine running burl-mcp")
    end
  end

  it "refuses an id that is not a whole number, and two names that disagree" do
    with_shapes2_tools do |tools, notes|
      note = notes.create(nil, "Plain")
      shapes2_client_call(tools, "burl_attachment_list", %({"id":"12a"})).should start_with("server: note_id must be an integer")
      shapes2_client_call(tools, "burl_attachment_list", %({"id":#{note.id},"note_id":#{note.id + 1}}))
        .should start_with("server: note_id and id name different notes")
    end
  end
end
