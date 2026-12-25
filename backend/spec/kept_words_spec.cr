require "./spec_helper"
require "../src/burl/mcp"

# A save kept in the write log said "a newer burl upgraded this file while
# it was open here" also when the file was newer from the start (note 3035,
# KEPT-WORDS). Each case says what is true. Helpers are prefixed `kw_`.

private KW_UPGRADED = "a newer burl upgraded this file while it was open here, so " \
                      "this change was kept in the file's write log for that burl " \
                      "to add. Nothing else was written."
private KW_WROTE = "this file was written by a newer burl than this one, so this " \
                   "change was kept in the file's write log for that burl to add. " \
                   "Nothing else was written."
private KW_ADVICE = "kept: a newer burl than this burl-mcp wrote this notebook, so " \
                    "this change was saved in the notebook's write log. The newer " \
                    "burl adds it to the note when its window or its burl-mcp next " \
                    "opens the notebook. Do not send it again. To write normally, " \
                    "upgrade burl and restart this burl-mcp."

private def kw_newer(path : String) : Nil
  DB.open("sqlite3://#{URI.encode_path(path)}") { |other| other.exec "CREATE TABLE from_a_newer_burl (x INTEGER)" }
end

# A notebook that is newer before it is opened, or becomes so while open.
private def kw_file(from_the_start : Bool, &)
  with_scratch_path do |path|
    seed = Burl::Database.create(path)
    note = Burl::Notes.new(seed.db).create(nil, "Alpha", body: "one")
    seed.close
    kw_newer(path) if from_the_start
    db = Burl::Database.open(path)
    begin
      kw_newer(path) unless from_the_start
      yield db, Burl::Notes.new(db.db), note
    ensure
      db.close
    end
  end
end

private def kw_answer(db, notes, note) : JSON::Any
  tools = Burl::MCP::Tools.new(notes, db)
  JSON.parse(tools.call("burl_note_append", JSON.parse({id: note.id, text: "two"}.to_json)))
end

describe "a change kept for a newer burl, in words" do
  it "says the file was upgraded while open, where it was" do
    kw_file(false) do |_db, notes, note|
      expect_raises(Burl::KeptInLog) { notes.set_body(note.id, "two") }.message.should eq(KW_UPGRADED)
    end
  end

  it "says a newer burl wrote the file, where it was newer from the start" do
    kw_file(true) do |_db, notes, note|
      expect_raises(Burl::KeptInLog) { notes.set_body(note.id, "two") }.message.should eq(KW_WROTE)
    end
  end

  it "tells an assistant the same of a file newer from the start" do
    kw_file(true) do |db, notes, note|
      kw_answer(db, notes, note)["advice"].as_s.should eq(KW_ADVICE)
    end
  end

  it "keeps the assistant's words for a file upgraded while open" do
    kw_file(false) do |db, notes, note|
      advice = kw_answer(db, notes, note)["advice"].as_s
      advice.should contain("while this server had it open")
      advice.should contain("The newer burl adds it to the note when its window or " \
                            "its burl-mcp next opens the notebook.")
    end
  end
end
