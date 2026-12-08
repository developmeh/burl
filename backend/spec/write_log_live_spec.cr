require "./spec_helper"
require "../src/burl/mcp"

# WLOG-9 (plan 2320, ADR-0070 section 4): with an older burl and a newer
# one both open on a notebook, what the older one keeps in the write log
# reaches the note while both are open. burl-mcp replays at its first tool
# call after another process's commit; two servers that both see it apply
# each entry once, and the second finds it gone without an error. An empty
# log costs one query.

private def wll_raw(path : String, &)
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") { |raw| yield raw }
end

private def wll_entries(path : String) : Int64
  wll_raw(path) { |raw| raw.scalar("SELECT COUNT(*) FROM write_log").as(Int64) }
end

# What an older window's log window appends: a save of note `note` whose
# base is `base` and whose change is `change`.
private def wll_keep(raw : DB::Database, stable_id : String, base : Array(Burl::Blocks::Block),
                     change : Array({String?, String})) : Nil
  raw.exec "INSERT INTO write_log (at, note, kind, base, change, writer) VALUES (?, ?, 'save', ?, ?, 'older')",
    "2026-12-08T09:00:00.000Z", stable_id, Burl::WriteLog.base_of(base), change.to_json
end

private def wll_file(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    note = Burl::Notes.new(db.db).create(nil, "Alpha", body: "one\ntwo")
    db.save
    db.close
    yield path, note
  end
end

private def wll_read(tools : Burl::MCP::Tools, id : Int64) : String
  JSON.parse(tools.call("burl_note_read", JSON.parse(%({"id":#{id}}))))["body"].as_s
end

describe "the write log replayed while both burls are open (WLOG-9)" do
  it "is replayed by burl-mcp's first tool call after another process's commit" do
    wll_file do |path, note|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        tools = Burl::MCP::Tools.new(notes, db)
        blocks = notes.blocks.of(note.id)
        wll_raw(path) { |raw| wll_keep(raw, note.stable_id, blocks, [{blocks[0].stable_id.as(String?), "ONE"}, {blocks[1].stable_id.as(String?), "two"}]) }
        wll_read(tools, note.id).should eq("ONE\ntwo")
        wll_entries(path).should eq(0)
      ensure
        db.close
      end
    end
  end

  it "does not replay on a call when no other process committed" do
    wll_file do |path, note|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        tools = Burl::MCP::Tools.new(notes, db)
        blocks = notes.blocks.of(note.id)
        # Through this server's own pool: its own commit does not move its
        # `data_version`, so nothing says another burl wrote.
        wll_keep(db.db, note.stable_id, blocks, [{blocks[0].stable_id.as(String?), "ONE"}, {blocks[1].stable_id.as(String?), "two"}])
        wll_read(tools, note.id).should eq("one\ntwo")
        wll_entries(path).should eq(1)
      ensure
        db.close
      end
    end
  end

  it "applies an entry once when two servers both see it, and the second finds it gone without an error" do
    wll_file do |path, note|
      first = Burl::Database.open(path)
      second = Burl::Database.open(path)
      begin
        one = Burl::MCP::Tools.new(Burl::Notes.new(first.db), first)
        two = Burl::MCP::Tools.new(Burl::Notes.new(second.db), second)
        blocks = Burl::Notes.new(first.db).blocks.of(note.id)
        wll_raw(path) do |raw|
          wll_keep(raw, note.stable_id, blocks, [{blocks[0].stable_id.as(String?), "one"}, {blocks[1].stable_id.as(String?), "two"}, {nil.as(String?), "three"}])
        end
        wll_read(one, note.id).should eq("one\ntwo\nthree")
        wll_read(two, note.id).should eq("one\ntwo\nthree")
        wll_entries(path).should eq(0)
        replayed = wll_raw(path) { |raw| raw.scalar("SELECT COUNT(*) FROM note_log WHERE via = 'log'").as(Int64) }
        replayed.should eq(1)
      ensure
        first.close
        second.close
      end
    end
  end

  it "answers an empty log, and a file without the table, with no entry and no error" do
    wll_file do |path, _note|
      db = Burl::Database.open(path)
      begin
        Burl::WriteLog.any?(db.db).should be_false
        Burl::WriteLog.replay!(db.db).should eq(0)
      ensure
        db.close
      end
    end
    with_test_db do |db|
      db.db.exec "DROP TABLE write_log"
      Burl::WriteLog.any?(db.db).should be_false
    end
  end
end
