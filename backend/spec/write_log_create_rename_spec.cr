require "./spec_helper"
require "../src/burl/mcp"

# WLOG-6 (plan 2320, ADR-0070 sections 1 and 4): a note created or
# renamed on a file a newer burl upgraded is kept in the write log, and a
# burl that can write replays it. A created note keeps the stable_id its
# writer minted; a rename is applied whatever the title is by then.

private def wcr_raw(path : String, &)
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") { |raw| yield raw }
end

private def wcr_entries(path : String) : Array({String, String, String?, String})
  wcr_raw(path) { |raw| raw.query_all("SELECT kind, note, base, change FROM write_log ORDER BY seq", as: {String, String, String?, String}) }
end

# A file with a parent note "Folder" and a child "Alpha", closed. Yields
# its path and the two notes.
private def wcr_file(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    notes = Burl::Notes.new(db.db)
    folder = notes.create(nil, "Folder", body: "a folder")
    alpha = notes.create(folder.id, "Alpha", body: "one")
    db.save
    db.close
    yield path, folder, alpha
  end
end

# Opens the file, makes it a newer burl's (an unknown table), yields,
# then closes it and takes the table away again, as a newer burl that
# knows its own table would read it.
private def wcr_on_newer(path : String, &)
  db = Burl::Database.open(path)
  begin
    wcr_raw(path) { |raw| raw.exec "CREATE TABLE from_a_newer_burl (x INTEGER)" }
    yield db, Burl::Notes.new(db.db)
  ensure
    db.close
  end
  wcr_raw(path) { |raw| raw.exec "DROP TABLE from_a_newer_burl" }
end

private def wcr_open(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db, Burl::Notes.new(db.db)
  ensure
    db.close
  end
end

describe "a note created or renamed on a file a newer burl upgraded (WLOG-6)" do
  # Predicted: a recipe's Make note makes its note and its record in one
  # window, which a newer burl's file does not open. The make is kept, once,
  # as a create outside a recipe is.
  it "keeps a note that a recipe's step makes" do
    wcr_file do |path, folder, _alpha|
      wcr_on_newer(path) do |_db, notes|
        args = Burl::Verbs::Args.new(JSON.parse(%({"title":"Page","parent":#{folder.id}})))
        expect_raises(Burl::KeptInLog) { Burl::Verbs.find("note.make_markdown").not_nil!.run(notes, args) }
      end
      wcr_entries(path).map(&.[0]).should eq(["create"])
      wcr_open(path) do |db, notes|
        Burl::WriteLog.replay!(db.db).should eq(1)
        notes.all.find! { |n| n.title == "Page" }.parent_id.should eq(folder.id)
      end
    end
  end

  it "keeps a create, and replay makes the note whole under the stable_id it was minted with" do
    wcr_file do |path, folder, _alpha|
      minted = ""
      wcr_on_newer(path) do |_db, notes|
        kept = expect_raises(Burl::KeptInLog) do
          notes.create(folder.id, "Script", body: "puts 1\nputs 2", icon: "gear", format: "code", extension: ".cr")
        end
        minted = kept.note
        notes.all.map(&.title).should_not contain("Script")
      end
      kind, note, base, change = wcr_entries(path)[0]
      {kind, note, base}.should eq({"create", minted, nil})
      made = Burl::WriteLog::Created.from_json(change)
      {made.title, made.format, made.parent, made.icon, made.extension, made.lines}.should eq(
        {"Script", "code", folder.stable_id, "gear", ".cr", ["puts 1", "puts 2"]})

      wcr_open(path) do |db, notes|
        Burl::WriteLog.replay!(db.db).should eq(1)
        script = notes.all.find { |n| n.title == "Script" }.not_nil!
        script.stable_id.should eq(minted)
        script.parent_id.should eq(folder.id)
        {script.body, script.icon, script.format, script.extension}.should eq({"puts 1\nputs 2", "gear", "code", ".cr"})
        wcr_entries(path).should be_empty
        via = wcr_raw(path) do |raw|
          raw.query_one("SELECT kind, via FROM note_log WHERE note = ? ORDER BY seq DESC LIMIT 1", minted, as: {String, String?})
        end
        via.should eq({"create", "log"})
      end
    end
  end

  it "puts a created note whose parent was deleted meanwhile at the top of the tree" do
    wcr_file do |path, folder, _alpha|
      wcr_on_newer(path) do |_db, notes|
        expect_raises(Burl::KeptInLog) { notes.create(folder.id, "Orphan", body: "x") }
      end
      wcr_open(path) do |db, notes|
        Burl::Deleted.trash!(notes, folder.id)
        Burl::WriteLog.replay!(db.db).should eq(1)
        notes.all.find { |n| n.title == "Orphan" }.not_nil!.parent_id.should be_nil
      end
    end
  end

  it "replays a create once: a note already made under its id is left as it is" do
    wcr_file do |path, _folder, _alpha|
      wcr_on_newer(path) do |_db, notes|
        expect_raises(Burl::KeptInLog) { notes.create(nil, "Once", body: "x") }
      end
      wcr_open(path) do |db, notes|
        Burl::WriteLog.replay!(db.db).should eq(1)
        Burl::WriteLog.replay!(db.db).should eq(0)
        notes.all.count { |n| n.title == "Once" }.should eq(1)
      end
    end
  end

  it "keeps a rename, with the old title as its base, and replay applies it" do
    wcr_file do |path, _folder, alpha|
      wcr_on_newer(path) do |_db, notes|
        expect_raises(Burl::KeptInLog) { notes.rename(alpha.id, "Beta") }
        notes.find(alpha.id).not_nil!.title.should eq("Alpha")
      end
      wcr_entries(path).should eq([{"rename", alpha.stable_id, "Alpha".to_json, "Beta".to_json}])
      wcr_open(path) do |db, notes|
        Burl::WriteLog.replay!(db.db).should eq(1)
        notes.find(alpha.id).not_nil!.title.should eq("Beta")
        wcr_entries(path).should be_empty
      end
    end
  end

  it "applies a kept rename even when the title changed meanwhile, as a second rename would" do
    wcr_file do |path, _folder, alpha|
      wcr_on_newer(path) do |_db, notes|
        expect_raises(Burl::KeptInLog) { notes.rename(alpha.id, "Beta") }
      end
      wcr_open(path) do |db, notes|
        notes.rename(alpha.id, "Gamma")
        Burl::WriteLog.replay!(db.db).should eq(1)
        notes.find(alpha.id).not_nil!.title.should eq("Beta")
        last = wcr_raw(path) do |raw|
          raw.query_one("SELECT kind, via FROM note_log WHERE note = ? ORDER BY seq DESC LIMIT 1", alpha.stable_id, as: {String, String?})
        end
        last.should eq({"rename", "log"})
      end
    end
  end

  it "answers burl-mcp's burl_note_create as kept" do
    wcr_file do |path, _folder, _alpha|
      wcr_on_newer(path) do |db, notes|
        tools = Burl::MCP::Tools.new(notes, db)
        line = %({"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"burl_note_create","arguments":{"title":"Kept"}}})
        result = JSON.parse(Burl::MCP::Protocol.new(tools).handle_line(line).not_nil!)["result"]
        result["isError"].as_bool.should be_false
        JSON.parse(result["content"][0]["text"].as_s)["advice"].as_s.should eq(Burl::MCP::Tools::KEPT_ADVICE)
      end
      wcr_entries(path).map(&.[0]).should eq(["create"])
    end
  end
end
