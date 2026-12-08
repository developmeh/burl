require "./spec_helper"
require "../src/burl/mcp"

# WLOG-3 (plan 2320, ADR-0070): a tool call whose save went to the write
# log is answered as kept, not as a failure and not with retry advice,
# so an assistant does not send the same change twice. Driven through
# the protocol, as a client sees it.

# A notebook with one markdown note and one todo.txt note, moved past
# this build while burl-mcp has it open: a newer burl added a table.
private def mkl_newer(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "Alpha", body: "one\ntwo")
    todo = notes.create(nil, "Todo", body: "a task", format: "todotxt")
    tools = Burl::MCP::Tools.new(notes, db)
    DB.open("sqlite3://#{URI.encode_path(db.path)}") { |other| other.exec "CREATE TABLE from_a_newer_burl (x INTEGER)" }
    yield tools, notes, db, note, todo
  end
end

private def mkl_call(tools : Burl::MCP::Tools, name : String, arguments : String) : JSON::Any
  line = %({"jsonrpc":"2.0","id":1,"method":"tools/call",) +
         %("params":{"name":#{name.to_json},"arguments":#{arguments}}})
  JSON.parse(Burl::MCP::Protocol.new(tools).handle_line(line).not_nil!)["result"]
end

private def mkl_text(result : JSON::Any) : String
  result["content"][0]["text"].as_s
end

private def mkl_entries(db : Burl::Database) : Int64
  DB.open("sqlite3://#{URI.encode_path(db.path)}") { |raw| raw.scalar("SELECT COUNT(*) FROM write_log").as(Int64) }
end

# What a kept answer holds, and what it must not.
private def mkl_kept!(result : JSON::Any, note : Burl::Note, seq : Int64) : Nil
  result["isError"].as_bool.should be_false
  text = mkl_text(result)
  answer = JSON.parse(text)
  answer["kept"]["seq"].as_i64.should eq(seq)
  answer["kept"]["note"].as_s.should eq(note.stable_id)
  answer["kept"]["link"].as_s.should eq("burl://note/#{note.stable_id}")
  answer.as_h.has_key?("hash").should be_false
  answer["merge"].raw.should be_nil
  answer["advice"].as_s.should eq(Burl::MCP::Tools::KEPT_ADVICE)
  text.should_not contain(Burl::MCP::Tools::RETRY_ADVICE)
  text.downcase.should_not contain("again with")
end

describe "burl-mcp on a notebook a newer burl upgraded (WLOG-3)" do
  it "answers a forced burl_note_set_body as kept" do
    mkl_newer do |tools, _notes, db, note, _todo|
      result = mkl_call(tools, "burl_note_set_body", %({"id":#{note.id},"body":"one\\nTWO","force":true}))
      mkl_kept!(result, note, 1)
      mkl_entries(db).should eq(1)
    end
  end

  it "answers a merged burl_note_set_body as kept" do
    mkl_newer do |tools, notes, db, note, _todo|
      read = JSON.parse(mkl_text(mkl_call(tools, "burl_note_read", %({"id":#{note.id}}))))
      hash = read["hash"].as_s
      ids = read["blocks"].as_a.map(&.as_s)
      lines = [{"stable_id" => ids[0], "text" => "ONE"}, {"stable_id" => ids[1], "text" => "two"}].to_json
      result = mkl_call(tools, "burl_note_set_body", %({"id":#{note.id},"lines":#{lines},"base":#{hash.to_json}}))
      mkl_kept!(result, note, 1)
      notes.find(note.id).not_nil!.body.should eq("one\ntwo")
    end
  end

  it "answers burl_note_append as kept" do
    mkl_newer do |tools, _notes, db, note, _todo|
      result = mkl_call(tools, "burl_note_append", %({"id":#{note.id},"text":"three"}))
      mkl_kept!(result, note, 1)
      mkl_entries(db).should eq(1)
    end
  end

  it "answers burl_task_complete as kept" do
    mkl_newer do |tools, _notes, db, _note, todo|
      result = mkl_call(tools, "burl_task_complete", %({"note_id":#{todo.id},"line":0,"raw":"a task"}))
      mkl_kept!(result, todo, 1)
      mkl_entries(db).should eq(1)
    end
  end

  it "still refuses a rename, as a failure with today's text, and keeps nothing" do
    mkl_newer do |tools, _notes, db, note, _todo|
      result = mkl_call(tools, "burl_note_rename", %({"id":#{note.id},"title":"Beta"}))
      result["isError"].as_bool.should be_true
      mkl_text(result).should contain("this build does not recognize")
      mkl_text(result).should_not contain("kept")
      mkl_entries(db).should eq(0)
    end
  end
end
