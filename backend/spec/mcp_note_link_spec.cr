require "./spec_helper"
require "../src/burl/mcp"

# Plan 187: burl-mcp could not hand the person a link. The address was
# built and burl followed it, but no tool emitted one and the
# instructions never named the format, so a model could not learn it.

describe "burl-mcp hands out burl://note links (plan 187)" do
  it "names the note form and the line form in the instructions" do
    instructions = Burl::MCP::Protocol::INSTRUCTIONS
    instructions.should contain("burl://note/<stable_id>")
    instructions.should contain("burl://note/<stable_id>#<line stable_id>")
    instructions.should contain("never the integer `id`")
  end

  it "returns the note's link on burl_note_read's first page, built from its stable_id" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Linked", body: "one\ntwo")
      tools = Burl::MCP::Tools.new(notes, db)
      read = JSON.parse(tools.call("burl_note_read", JSON.parse(%({"id":#{note.id}}))))
      read["link"].as_s.should eq("burl://note/#{note.stable_id}")
    end
  end

  it "leaves it off a later page, which belongs to the same read" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Long", body: (1..10).map { |n| "line #{n}" }.join("\n"))
      tools = Burl::MCP::Tools.new(notes, db)
      first = JSON.parse(tools.call("burl_note_read", JSON.parse(%({"id":#{note.id},"limit":3}))))
      first.as_h.has_key?("link").should be_true
      later = JSON.parse(tools.call("burl_note_read",
        JSON.parse(%({"id":#{note.id},"limit":3,"after":#{first["next"].as_s.to_json}}))))
      later.as_h.has_key?("link").should be_false
    end
  end
end
