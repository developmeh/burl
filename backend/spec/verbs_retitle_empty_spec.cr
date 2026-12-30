require "./spec_helper"
require "../src/burl/mcp"

# `Rename` given an empty title stops and says so, writing nothing, as the
# steps that make a note do (bug EMPTY-TITLE).

private ET_BODY   = "Recipe: R\n  Declare \"\" as e\n  Destructure e as none\n  Rename [[Log]] to \"{none}\""
private ET_REASON = "there is no title to give Log"

describe "Rename with an empty title" do
  it "stops the preview and the run, and Log keeps its title" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      log = notes.create(nil, "Log").id
      recipe = notes.create(nil, "R", body: ET_BODY, format: "recipe")
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      plan = Burl::Recipe::Run.plan(ET_BODY, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
      day = Time.utc(2026, 12, 30)
      preview = Burl::Recipe::Run.new(notes, plan, vocabulary, day).preview.last
      preview.reason.should eq "would fail: #{ET_REASON}"
      preview.changes.should be_empty
      run = Burl::Recipe::Run.new(notes, plan, vocabulary, day)
      run.run!
      run.records.compact_map(&.reason).should eq [ET_REASON]
      notes.find(log).not_nil!.title.should eq "Log"
    end
  end

  it "rejects burl_note_rename the same way" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      log = notes.create(nil, "Log").id
      line = %({"jsonrpc":"2.0","id":1,"method":"tools/call",) +
             %("params":{"name":"burl_note_rename","arguments":{"id":#{log},"title":""}}})
      result = JSON.parse(Burl::MCP::Protocol.new(Burl::MCP::Tools.new(notes, db)).handle_line(line).not_nil!)["result"]
      result["isError"].as_bool.should be_true
      result["content"][0]["text"].as_s.should contain ET_REASON
      notes.find(log).not_nil!.title.should eq "Log"
    end
  end
end
