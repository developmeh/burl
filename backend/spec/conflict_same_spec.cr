require "./spec_helper"
require "../src/burl/mcp"

# Plan 2052, CONFLICTSAME. A write conflict asks a person to choose
# between the line and an incoming version. Once a later write makes the
# line say exactly what the incoming version says, there is nothing left
# to choose, and the row is closed as answered "mine": the line already
# holds that text.
#
# Measured on a `.backup` of burl.burl (2026-12-05): rows 11-13 on note
# 1814 were queued by a forced write, and 5-11 s later the same lane wrote
# the same text with a base. The rows stayed open until Paul answered
# them by hand.

private def with_tools(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    yield Burl::MCP::Tools.new(notes, db), notes, db
  end
end

private def answer(tools : Burl::MCP::Tools, name : String, arguments : String) : JSON::Any
  line = %({"jsonrpc":"2.0","id":1,"method":"tools/call",) +
         %("params":{"name":#{name.to_json},"arguments":#{arguments}}})
  result = JSON.parse(Burl::MCP::Protocol.new(tools).handle_line(line).not_nil!)["result"]
  text = result["content"][0]["text"].as_s
  fail "#{name} refused: #{text}" if result["isError"]?.try(&.as_bool)
  JSON.parse(text)
end

# A note whose second line, "beta", carries one open conflict whose
# incoming version is "BETA", filed the way the measured rows were: a
# forced set_line.
private def forced(tools, notes, db) : {Burl::Note, String}
  note = notes.create(nil, "same", body: "alpha\nbeta\ngamma")
  id = notes.blocks.of(note.id)[1].stable_id
  answer(tools, "burl_note_set_line",
    %({"id":#{note.id},"stable_id":#{id.to_json},"text":"BETA","force":true}))
  Burl::WriteConflicts.pending_for_note(db, note.id).map(&.theirs_text).should eq ["BETA"]
  {note, id}
end

private def hash_of(tools, note) : String
  answer(tools, "burl_note_read", %({"id":#{note.id}}))["hash"].as_s
end

private def resolutions(db : Burl::Database) : Array({String, String?})
  db.db.query_all("SELECT theirs_text, resolution FROM write_conflicts ORDER BY id", as: {String, String?})
end

describe "CONFLICTSAME: a line that comes to equal an incoming version closes it" do
  it "burl_note_set_line with a base" do
    with_tools do |tools, notes, db|
      note, id = forced(tools, notes, db)
      answer(tools, "burl_note_set_line",
        %({"id":#{note.id},"stable_id":#{id.to_json},"text":"BETA","base":#{hash_of(tools, note).to_json}}))

      notes.find(note.id).not_nil!.body.should eq "alpha\nBETA\ngamma"
      Burl::WriteConflicts.pending_for_note(db, note.id).should be_empty
      resolutions(db).should eq [{"BETA", "mine"}]
    end
  end

  it "burl_note_set_body lines with a base" do
    with_tools do |tools, notes, db|
      note, _ = forced(tools, notes, db)
      ids = notes.blocks.of(note.id).map(&.stable_id)
      lines = [{ids[0], "alpha"}, {ids[1], "BETA"}, {ids[2], "gamma"}]
        .map { |(i, text)| {stable_id: i, text: text} }.to_json
      answer(tools, "burl_note_set_body",
        %({"id":#{note.id},"lines":#{lines},"base":#{hash_of(tools, note).to_json}}))

      Burl::WriteConflicts.pending_for_note(db, note.id).should be_empty
      resolutions(db).should eq [{"BETA", "mine"}]
    end
  end

  it "a whole body with no base (Notes#set_body, which re-mints the line)" do
    with_tools do |_tools, notes, db|
      note, _ = forced(_tools, notes, db)
      notes.set_body(note.id, "alpha\nBETA\ngamma")

      Burl::WriteConflicts.pending_for_note(db, note.id).should be_empty
      resolutions(db).should eq [{"BETA", "mine"}]
    end
  end

  it "the editor's flush (Notes#merge_body_lines, Side::Mine)" do
    with_tools do |tools, notes, db|
      note, _ = forced(tools, notes, db)
      base = notes.blocks.of(note.id)
      buffer = base.map { |block| {block.stable_id.as(String?), block.text == "beta" ? "BETA" : block.text} }
      notes.merge_body_lines(note.id, buffer, base, Burl::Blocks::Side::Mine)

      Burl::WriteConflicts.pending_for_note(db, note.id).should be_empty
      resolutions(db).should eq [{"BETA", "mine"}]
    end
  end

  it "one block's text (Blocks#set_text)" do
    with_tools do |tools, notes, db|
      note, id = forced(tools, notes, db)
      notes.blocks.set_text(id, "BETA")

      Burl::WriteConflicts.pending_for_note(db, note.id).should be_empty
      resolutions(db).should eq [{"BETA", "mine"}]
    end
  end

  it "one block's text and spans (Blocks#set_text with rich_spans)" do
    with_tools do |tools, notes, db|
      note, id = forced(tools, notes, db)
      notes.blocks.set_text(id, "BETA", nil)

      Burl::WriteConflicts.pending_for_note(db, note.id).should be_empty
      resolutions(db).should eq [{"BETA", "mine"}]
    end
  end

  it "a task tool (burl_task_edit)" do
    with_tools do |tools, notes, db|
      note = notes.create(nil, "todo", body: "buy milk\nbuy eggs", format: "todotxt")
      id = notes.blocks.of(note.id)[1].stable_id
      answer(tools, "burl_note_set_line",
        %({"id":#{note.id},"stable_id":#{id.to_json},"text":"buy eggs +shop","force":true}))
      answer(tools, "burl_task_edit",
        %({"note_id":#{note.id},"line":1,"raw":"buy eggs","text":"buy eggs +shop"}))

      Burl::WriteConflicts.pending_for_note(db, note.id).should be_empty
      resolutions(db).should eq [{"buy eggs +shop", "mine"}]
    end
  end

  it "the closed row is an answer that travels home" do
    with_tools do |tools, notes, db|
      note, id = forced(tools, notes, db)
      notes.blocks.set_text(id, "BETA")

      Burl::WriteConflicts.unsent_count(db.db).should eq 1
    end
  end

  it "control: a write that leaves the line different keeps the row open" do
    with_tools do |tools, notes, db|
      note, id = forced(tools, notes, db)
      notes.blocks.set_text(id, "Beta")
      answer(tools, "burl_note_set_line",
        %({"id":#{note.id},"stable_id":#{notes.blocks.of(note.id)[0].stable_id.to_json},"text":"ALPHA","base":#{hash_of(tools, note).to_json}}))

      Burl::WriteConflicts.pending_for_note(db, note.id).map(&.theirs_text).should eq ["BETA"]
      resolutions(db).should eq [{"BETA", nil}]
    end
  end

  it "control: of two incoming versions only the one the line now says closes" do
    with_tools do |tools, notes, db|
      note, id = forced(tools, notes, db)
      answer(tools, "burl_note_set_line",
        %({"id":#{note.id},"stable_id":#{id.to_json},"text":"BETA2","force":true}))
      notes.blocks.set_text(id, "BETA")

      Burl::WriteConflicts.pending_for_note(db, note.id).map(&.theirs_text).should eq ["BETA2"]
      resolutions(db).should eq [{"BETA", "mine"}, {"BETA2", nil}]
    end
  end
end

describe "CONFLICTSAME: rows already queued are closed when the file opens" do
  it "closes a row whose incoming version equals the line, as mine, and leaves the rest" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "old rows", body: "alpha\nbeta")
      sid = notes.find(note.id).not_nil!.stable_id
      blocks = notes.blocks.of(note.id)
      # As a build before this one left them: queued, then the line
      # written to the same text by a path that did not look.
      Burl::WriteConflicts.queue!(db.db, sid, blocks[0].stable_id, nil, "alpha", Burl::WriteConflicts::Origin::Submitted)
      Burl::WriteConflicts.queue!(db.db, sid, blocks[1].stable_id, nil, "BETA", Burl::WriteConflicts::Origin::Submitted)
      db.close

      reopened = Burl::Database.open(path)
      begin
        resolutions(reopened).should eq [{"alpha", "mine"}, {"BETA", nil}]
        Burl::WriteConflicts.unsent_count(reopened.db).should eq 1
      ensure
        reopened.close
      end
    end
  end
end
