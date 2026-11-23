require "./spec_helper"
require "../src/burl_ui/updates_convert"

# Plan 369 slice 5, CONVERT (REVIEW 1587, C-1 to C-3): the words and the
# choices behind "Convert to task..." on an Updates row. What is drawn
# where is ui/spec/render's.

describe Burl::UI::UpdatesConvert do
  convert = Burl::UI::UpdatesConvert

  it "writes one dated todo.txt line, 'Answer: <question>', ending in a link to the question's heading line (C4)" do
    convert.line("Ship after the check is green?", "n" * 32, "l" * 32, Time.utc(2026, 11, 22))
      .should eq "2026-11-22 Answer: Ship after the check is green? burl://note/#{"n" * 32}##{"l" * 32}"
  end

  it "keeps the line to one line, whatever the heading holds" do
    convert.line("two\nlines", "n" * 32, "l" * 32, Time.utc(2026, 11, 22)).should_not contain "\n"
  end

  it "lists only todo.txt notes, most recently edited first, and typing filters them (C3)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      older = notes.create(nil, "Release tasks", format: "todotxt")
      newer = notes.create(nil, "Inbox", format: "todotxt")
      notes.create(nil, "Release notes")
      db.db.exec("UPDATE notes SET updated_at = '2026-11-01T00:00:00.000Z' WHERE id = ?", older.id)
      db.db.exec("UPDATE notes SET updated_at = '2026-11-02T00:00:00.000Z' WHERE id = ?", newer.id)
      convert.todo_notes(notes, "").map(&.title).should eq ["Inbox", "Release tasks"]
      convert.todo_notes(notes, "rel").map(&.title).should eq ["Release tasks"]
      convert.todo_notes(notes, "zzz").should be_empty
    end
  end

  it "remembers the last note converted into, per notebook (C-1)" do
    s = Burl::UI::Settings.new
    convert.remember(s, "/a.burl", "stable-a")
    convert.remember(s, "/b.burl", "stable-b")
    convert.remembered(s, "/a.burl").should eq "stable-a"
    convert.remembered(s, "/b.burl").should eq "stable-b"
    convert.remembered(s, "/c.burl").should be_nil
  end
end
