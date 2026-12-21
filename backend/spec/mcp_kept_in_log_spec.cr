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

  # A remark, which the write log never keeps: a rename is kept since
  # WLOG-6b (the example below).
  it "still refuses a remark, as a failure with today's text, and keeps nothing" do
    mkl_newer do |tools, notes, db, note, _todo|
      line = notes.blocks.of(note.id).first.stable_id
      result = mkl_call(tools, "burl_annotation_add", %({"id":#{note.id},"line_stable_id":#{line.to_json},"text":"a remark"}))
      result["isError"].as_bool.should be_true
      mkl_text(result).should contain("this build does not recognize")
      mkl_text(result).should_not contain("kept")
      mkl_entries(db).should eq(0)
    end
  end

  # WLOG-6b: burl_note_rename runs in one window with its undo record, which
  # a newer file refuses before the rename; the rename is then asked alone,
  # and kept.
  it "answers burl_note_rename as kept, with the old title as its base, and changes no title" do
    mkl_newer do |tools, notes, db, note, _todo|
      result = mkl_call(tools, "burl_note_rename", %({"id":#{note.id},"title":"Beta"}))
      mkl_kept!(result, note, 1)
      notes.find(note.id).not_nil!.title.should eq("Alpha")
      row = DB.open("sqlite3://#{URI.encode_path(db.path)}") do |raw|
        raw.query_one("SELECT kind, base, change FROM write_log", as: {String, String?, String})
      end
      row.should eq({"rename", "Alpha".to_json, "Beta".to_json})
    end
  end

  it "replays a rename burl-mcp kept, once this build may write again" do
    mkl_newer do |tools, _notes, db, note, _todo|
      mkl_call(tools, "burl_note_rename", %({"id":#{note.id},"title":"Beta"}))
      path = db.path
      db.close
      DB.open("sqlite3://#{URI.encode_path(path)}") { |raw| raw.exec "DROP TABLE from_a_newer_burl" }
      reopened = Burl::Database.open(path)
      begin
        Burl::WriteLog.replay!(reopened.db).should eq(1)
        Burl::Notes.new(reopened.db).find(note.id).not_nil!.title.should eq("Beta")
        via = DB.open("sqlite3://#{URI.encode_path(path)}") do |raw|
          raw.query_one("SELECT via FROM note_log WHERE kind = 'rename' ORDER BY seq DESC LIMIT 1", as: String?)
        end
        via.should eq("log")
      ensure
        reopened.close
      end
    end
  end

  # WLOG-7 on burl-mcp's side (Paul, REVIEW 2781 item 1; burl-coordinator,
  # 2026-12-21): a kept move replayed by a tool call's outside-change
  # replay (`Tools#replay_outside_entries!`) follows the same rules as the
  # window's: not made under a parent deleted since, and the entry leaves
  # the log. burl-mcp has no footer: the tool answers as usual, and nothing
  # raises.
  it "does not make a move it kept under a parent archived since, when a tool call replays it" do
    mkl_newer do |tools, _notes, db, note, todo|
      mkl_call(tools, "burl_note_move", %({"id":#{note.id},"parent_id":#{todo.id}}))
      mkl_entries(db).should eq(1)
      # A server replays only on a file this build may write, opened as such:
      # within the open that found it newer it does not (as the rename
      # example above reopens it).
      path = db.path
      db.close
      DB.open("sqlite3://#{URI.encode_path(path)}") { |raw| raw.exec "DROP TABLE from_a_newer_burl" }
      reopened = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(reopened.db)
        server = Burl::MCP::Tools.new(notes, reopened)
        # Another program archives Todo: an outside commit, which the next
        # tool call replays after (`Tools#replay_outside_entries!`).
        elsewhere = Burl::Database.open(path)
        begin
          Burl::Archive.archive!(Burl::Notes.new(elsewhere.db), todo.id)
        ensure
          elsewhere.close
        end
        result = mkl_call(server, "burl_tree", %({}))
        result["isError"].as_bool.should be_false
        mkl_entries(reopened).should eq(0)
        notes.find(note.id).not_nil!.parent_id.should be_nil
      ensure
        reopened.close
      end
    end
  end
end
