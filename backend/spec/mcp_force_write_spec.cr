require "./spec_helper"
require "../src/burl/mcp"

# Plan 284 slice 1: a forced MCP write does not overwrite a person's text.
#
# Paul, 2026-11-22, on the question "does the forced text land?": *"A.
# No: your text stays, the forced lines are filed as 'sent'"*. Before
# this, `force: true` ran `Notes#set_body`/`#set_body_lines` directly:
# the person's flushed text was gone, no conflict was queued and
# `awaiting_resolution` stayed false.

private def with_tools(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    yield Burl::MCP::Tools.new(notes, db), notes, db
  end
end

private def call(tools : Burl::MCP::Tools, name : String, arguments : String) : JSON::Any
  line = %({"jsonrpc":"2.0","id":1,"method":"tools/call",) +
         %("params":{"name":#{name.to_json},"arguments":#{arguments}}})
  JSON.parse(Burl::MCP::Protocol.new(tools).handle_line(line).not_nil!)["result"]
end

# The tool's JSON answer. An `isError` answer fails here, with its text,
# so a refusal cannot pass for the behavior under test.
private def answer(tools : Burl::MCP::Tools, name : String, arguments : String) : JSON::Any
  result = call(tools, name, arguments)
  text = result["content"][0]["text"].as_s
  fail "#{name} refused: #{text}" if result["isError"]?.try(&.as_bool)
  JSON.parse(text)
end

private def note_with(notes : Burl::Notes, body : String) : Burl::Note
  notes.create(nil, "forced", body: body)
end

private def body_of(notes : Burl::Notes, note : Burl::Note) : String
  notes.find(note.id).not_nil!.body
end

private def pending(db : Burl::Database, note : Burl::Note)
  Burl::WriteConflicts.pending_for_note(db, note.id)
end

describe "plan 284 slice 1: a forced write keeps the person's text" do
  it "burl_note_set_body body+force: the line keeps its text, the forced one is filed as sent" do
    with_tools do |tools, notes, db|
      note = note_with(notes, "alpha\nbeta\ngamma")
      reply = answer(tools, "burl_note_set_body",
        %({"id":#{note.id},"body":"alpha\\nBETA\\ngamma","force":true}))

      body_of(notes, note).should eq "alpha\nbeta\ngamma"
      rows = pending(db, note)
      rows.size.should eq 1
      rows[0].mine_text.should eq "beta"
      rows[0].theirs_text.should eq "BETA"
      rows[0].origin.label.should eq "sent"
      rows[0].base_text.should be_nil

      reply["merge"]["conflicts"].as_i.should eq 1
      reply["merge"]["awaiting_resolution"].as_bool.should be_true
      reply["merge"]["diverged"].as_bool.should be_true
      reply["merge"]["base"].raw.should be_nil
      reply["write_conflicts"].as_i.should eq 1
    end
  end

  it "burl_note_set_body lines+force: the same, by id" do
    with_tools do |tools, notes, db|
      note = note_with(notes, "alpha\nbeta")
      ids = notes.blocks.of(note.id).map(&.stable_id)
      lines = [{ids[0], "alpha"}, {ids[1], "BETA"}].map { |(id, text)| {stable_id: id, text: text} }.to_json
      answer(tools, "burl_note_set_body", %({"id":#{note.id},"lines":#{lines},"force":true}))

      body_of(notes, note).should eq "alpha\nbeta"
      pending(db, note).map(&.theirs_text).should eq ["BETA"]
    end
  end

  it "burl_note_set_line force: the same" do
    with_tools do |tools, notes, db|
      note = note_with(notes, "alpha\nbeta")
      id = notes.blocks.of(note.id)[1].stable_id
      reply = answer(tools, "burl_note_set_line",
        %({"id":#{note.id},"stable_id":#{id.to_json},"text":"BETA","force":true}))

      body_of(notes, note).should eq "alpha\nbeta"
      pending(db, note).map(&.theirs_text).should eq ["BETA"]
      reply["merge"]["awaiting_resolution"].as_bool.should be_true
    end
  end

  it "burl_note_replace_lines force: the run's text stays, and the merge says it diverged" do
    with_tools do |tools, notes, db|
      note = note_with(notes, "alpha\nbeta\ngamma")
      ids = notes.blocks.of(note.id).map(&.stable_id)
      reply = answer(tools, "burl_note_replace_lines",
        %({"id":#{note.id},"from":#{ids[1].to_json},"to":#{ids[1].to_json},"lines":["BETA"],"force":true}))

      body_of(notes, note).should contain "beta"
      reply["merge"]["diverged"].as_bool.should be_true
      pending(db, note).should be_empty
    end
  end

  it "burl_note_insert_lines force: the lines are added, nothing is filed" do
    with_tools do |tools, notes, db|
      note = note_with(notes, "alpha\nbeta")
      first = notes.blocks.of(note.id)[0].stable_id
      reply = answer(tools, "burl_note_insert_lines",
        %({"id":#{note.id},"after":#{first.to_json},"lines":["between"],"force":true}))

      body_of(notes, note).should eq "alpha\nbetween\nbeta"
      pending(db, note).should be_empty
      reply["merge"]["awaiting_resolution"].as_bool.should be_false
    end
  end

  # The control for every example above: with nothing to protect, a
  # forced write still writes. Without it, a force that refused or
  # ignored everything would pass all of them.
  it "a forced write into an empty note lands, with no question" do
    with_tools do |tools, notes, db|
      note = note_with(notes, "")
      reply = answer(tools, "burl_note_set_body", %({"id":#{note.id},"body":"x\\ny","force":true}))

      body_of(notes, note).should eq "x\ny"
      pending(db, note).should be_empty
      reply["merge"]["awaiting_resolution"].as_bool.should be_false
    end
  end

  it "a forced body with more lines adds them, and keeps the person's lines" do
    with_tools do |tools, notes, db|
      note = note_with(notes, "alpha\nbeta")
      answer(tools, "burl_note_set_body", %({"id":#{note.id},"body":"alpha\\nBETA\\nnew","force":true}))

      body_of(notes, note).should eq "alpha\nbeta\nnew"
      pending(db, note).map(&.theirs_text).should eq ["BETA"]
    end
  end

  it "a forced body that drops lines with text keeps them" do
    with_tools do |tools, notes, db|
      note = note_with(notes, "alpha\nbeta\ngamma")
      reply = answer(tools, "burl_note_set_body", %({"id":#{note.id},"body":"alpha","force":true}))

      body_of(notes, note).should eq "alpha\nbeta\ngamma"
      reply["merge"]["diverged"].as_bool.should be_true
      reply["merge"]["conflicts"].as_i.should eq 0
    end
  end

  it "a forced body equal to the note changes nothing and files nothing" do
    with_tools do |tools, notes, db|
      note = note_with(notes, "alpha\nbeta")
      reply = answer(tools, "burl_note_set_body", %({"id":#{note.id},"body":"alpha\\nbeta","force":true}))

      body_of(notes, note).should eq "alpha\nbeta"
      pending(db, note).should be_empty
      reply["merge"]["diverged"].as_bool.should be_false
    end
  end

  it "burl_write_conflict_list shows the forced line to the person" do
    with_tools do |tools, notes, db|
      note = note_with(notes, "alpha\nbeta")
      answer(tools, "burl_note_set_body", %({"id":#{note.id},"body":"alpha\\nBETA","force":true}))

      listed = call(tools, "burl_write_conflict_list", %({"id":#{note.id}}))
      listed["content"][0]["text"].as_s.should contain "BETA"
    end
  end

  # The paragraph is the live contract an assistant reads at connect.
  it "the server instructions say force files a proposal, and no longer say it discards" do
    text = Burl::MCP::Protocol::INSTRUCTIONS
    text.should contain("force: true")
    text.should contain("keeps it")
    text.should_not contain("silently discard")
    text.should_not contain("throw away concurrent")
    # The full account moved to the "editing" help topic (plan 1689).
    topic = Burl::MCP::Tools::HELP_TOPICS["editing"]
    topic.should contain("keeps it")
    topic.should contain("sent")
    topic.should_not contain("silently discard")
    topic.should_not contain("throw away concurrent")
  end

  it "no tool description still calls force an unconditional overwrite" do
    with_tools do |tools, _, _|
      tools.definitions.each do |tool|
        tool.description.should_not contain("overwrites unconditionally")
        tool.description.should_not contain("silently discard")
      end
    end
  end
end
