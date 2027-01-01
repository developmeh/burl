require "./spec_helper"
require "../src/burl/mcp"

# What burl-mcp's schemas and refusals tell an agent about the other names
# an argument may go by, and about writing `body` without a base.

private def tw_tools(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "Note", body: "one\ntwo\nthree")
    yield Burl::MCP::Tools.new(notes, db), db, note.id
  end
end

private def tw_property(tool : String, name : String) : String
  said = ""
  tw_tools do |tools, _, _|
    protocol = Burl::MCP::Protocol.new(tools, server_version: "spec")
    listed = JSON.parse(protocol.handle_line(%({"jsonrpc":"2.0","id":1,"method":"tools/list"})).not_nil!)
    found = listed["result"]["tools"].as_a.find! { |one| one["name"].as_s == tool }
    said = found["inputSchema"]["properties"][name]["description"].as_s
  end
  said
end

private def tw_refusal(tools : Burl::MCP::Tools, tool : String, args : String) : String
  expect_raises(Burl::MCP::Tools::ToolFailure) { tools.call(tool, JSON.parse(args)) }.message.to_s
end

describe "the other names the schemas give an argument" do
  {
    {"burl_guidance_read", "id", "Note id. Also accepted as note_id or note."},
    {"burl_note_read", "id", "Note id. Also accepted as note_id or note."},
    {"burl_note_set_line", "id", "Note id. Also accepted as note_id or note."},
    {"burl_note_append", "id", "Note id. Also accepted as note_id or note."},
    {"burl_note_grep", "id", "Note id. Also accepted as note_id or note."},
    {"burl_note_set_line", "stable_id",
     "The id of the line to replace, from burl_note_read's blocks field for this note. Also accepted as line_id or line."},
    {"burl_note_append", "text", "Text to add at the end of the note. Also accepted as body."},
    {"burl_attachment_list", "note_id", "Note whose attachments to list. Also accepted as id."},
    {"burl_attachment_add", "note_id", "Note to attach the file to. Also accepted as id."},
    {"burl_attachment_add", "path", "Path to the file, on the machine running burl-mcp. Also accepted as file_path."},
    {"burl_question_answers", "note_id", "Note whose questions to read. Also accepted as id."},
  }.each do |(tool, name, words)|
    it "says #{tool}'s #{name}" do
      tw_property(tool, name).should eq(words)
    end
  end
end

describe "burl_note_grep's note" do
  {"note_id", "note"}.each do |key|
    it "is also taken as #{key}" do
      tw_tools do |tools, _, id|
        found = JSON.parse(tools.call("burl_note_grep", JSON.parse(%({"#{key}": "#{id}", "pattern": "three"}))))
        found["match_count"].as_i.should eq(1)
      end
    end
  end

  it "is refused when two names disagree" do
    tw_tools do |tools, _, id|
      refusal = tw_refusal(tools, "burl_note_grep", %({"id": #{id}, "note_id": #{id + 1}, "pattern": "three"}))
      refusal.should start_with("id and note_id name different notes")
    end
  end
end

describe "the refusals that name a way out" do
  it "says what force does with body and no base" do
    tw_tools do |tools, _, id|
      base = JSON.parse(tools.call("burl_note_read", JSON.parse(%({"id": #{id}}))))["hash"].as_s
      refusal = tw_refusal(tools, "burl_note_set_body", %({"id": #{id}, "body": "four", "base": "#{base}"}))
      refusal.should end_with("To send body without a base, pass force: true instead. That does not " \
                              "overwrite: a line that already has text keeps it, and yours is filed " \
                              "for the owner to pick.")
    end
  end

  it "names every other name of stable_id" do
    tw_tools do |tools, _, id|
      refusal = tw_refusal(tools, "burl_note_set_line", %({"id": #{id}, "text": "four", "force": true}))
      refusal.should end_with("line_id and line are taken as the same thing.")
    end
  end
end
