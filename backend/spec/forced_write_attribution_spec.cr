require "./spec_helper"
require "../src/burl/mcp"

# Plan 411 backlog (burl-support, 2026-11-05, on lane-id1names' 372bdab2):
# "a whole-body forced write re-attributes every line after the edit".
# Then, `burl_note_set_body` with `body` and `force` went through
# `Notes#set_body` and `Blocks#replace_all`, which matches lines by index:
# a line inserted at the top re-minted the id of every line below it, so
# each read as new and took the agent's name. Plan 284 slice 1
# (`785ee6733`) moved forced MCP writes onto `Notes#force_body`, which
# keeps a line that has text and files the forced text as a proposal.
# These examples are the backlog line's probe, kept as a guard: a forced
# write names the agent on no line the person wrote.

private def forced_tools(db : Burl::Database) : Burl::MCP::Tools
  agent = Burl::Attribution::Writer.new("burl-44", "mcp", "lenovo")
  Burl::MCP::Tools.new(Burl::Notes.new(db.db, writer: agent), db)
end

private def forced_call(tools : Burl::MCP::Tools, name : String, arguments : String) : JSON::Any
  line = %({"jsonrpc":"2.0","id":1,"method":"tools/call",) +
         %("params":{"name":#{name.to_json},"arguments":#{arguments}}})
  result = JSON.parse(Burl::MCP::Protocol.new(tools).handle_line(line).not_nil!)["result"]
  text = result["content"][0]["text"].as_s
  fail "#{name} refused: #{text}" if result["isError"]?.try(&.as_bool)
  JSON.parse(text)
end

# How many of the note's lines read as written by the agent: the
# backlog line's own probe. A count over the person's ids alone would be
# blind, since a re-minted line no longer has one.
private def agent_lines(db : Burl::Database, note_id : Int64) : Int32
  Burl::Blocks.new(db.db).of(note_id).count do |line|
    author = Burl::Attribution.line_author(db.db, line.stable_id, line.text, line.rich_spans)
    author.try(&.name) == "burl-44"
  end
end

describe "a forced whole-body write and who each line names" do
  it "names the agent on no line the person wrote when a forced body inserts a line at the top" do
    with_test_db do |db|
      person = Burl::Attribution::Writer.new("lenovo", "ui", "lenovo")
      note = Burl::Notes.new(db.db, writer: person).create(nil, "Forced", body: "alpha\nbeta\ngamma\ndelta")
      ids = Burl::Blocks.new(db.db).of(note.id).map(&.stable_id)

      forced_call(forced_tools(db), "burl_note_set_body",
        %({"id":#{note.id},"body":"inserted\\nalpha\\nbeta\\ngamma\\ndelta","force":true}))

      # Every line the person wrote keeps its id and its text...
      Burl::Blocks.new(db.db).of(note.id).last(4).map(&.stable_id).should eq(ids)
      Burl::Notes.new(db.db).find(note.id).not_nil!.body.should eq("inserted\nalpha\nbeta\ngamma\ndelta")
      # ...and the agent names one line: the one it inserted, which since
      # FORCEALIGN (plan 2052) lines up as new at the top, with nothing
      # filed. Before it, the four lines paired by position were filed as
      # proposals and the last was appended; before 785ee6733 the agent
      # was named on all five.
      Burl::WriteConflicts.pending_for_note(db, note.id).should be_empty
      agent_lines(db, note.id).should eq(1)
    end
  end

  it "names the agent on no line the person wrote when forced lines insert one at the top" do
    with_test_db do |db|
      person = Burl::Attribution::Writer.new("lenovo", "ui", "lenovo")
      note = Burl::Notes.new(db.db, writer: person).create(nil, "Forced", body: "alpha\nbeta\ngamma")
      ids = Burl::Blocks.new(db.db).of(note.id).map(&.stable_id)
      lines = [%({"stable_id":null,"text":"inserted"})] +
              ids.zip(["alpha", "beta", "gamma"]).map { |(id, text)| %({"stable_id":#{id.to_json},"text":#{text.to_json}}) }

      forced_call(forced_tools(db), "burl_note_set_body",
        %({"id":#{note.id},"lines":[#{lines.join(",")}],"force":true}))

      body = Burl::Blocks.new(db.db).of(note.id)
      body.map(&.text).should eq(["inserted", "alpha", "beta", "gamma"])
      body.last(3).map(&.stable_id).should eq(ids)
      # The agent names exactly the line it inserted.
      agent_lines(db, note.id).should eq(1)
    end
  end
end
