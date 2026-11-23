require "./spec_helper"
require "../src/burl_ui/updates_who"

# Plan 369 slice 4, UPDATES-WHO (REVIEW 1587, W-1 to W-3): what a row names
# as its writers, and how "sort by who" groups them. What is drawn where is
# ui/spec/render's.

private def record_write(db, note_id : Int64, block_index : Int32, client : String, author : String, host : String, at : String) : Nil
  notes = Burl::Notes.new(db.db)
  block = notes.blocks.of(note_id)[block_index]
  write_id = "w-#{client}-#{author}-#{block_index}"
  db.db.using_connection do |conn|
    Burl::Attribution.record_lines!(conn, Burl::Attribution::Writer.new(author, client, host), write_id,
      [{block.stable_id, block.text, block.rich_spans}])
  end
  db.db.exec("UPDATE attribution_writes SET at = ? WHERE write_id = ?", at, write_id)
end

describe Burl::UI::UpdatesWho do
  who = Burl::UI::UpdatesWho
  here = Burl::Attribution.host

  it "names a note's writers newest first, each with only its own lines (W-2)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Getting started")
      notes.append_body(note.id, "one\ntwo\nthree\nfour\nfive")
      blocks = notes.blocks.of(note.id)
      record_write(db, note.id, 0, "ui", here, here, "2026-11-22T10:00:00.000Z")
      record_write(db, note.id, 1, "ui", here, here, "2026-11-22T10:00:01.000Z")
      record_write(db, note.id, 2, "mcp", "burl-44", here, "2026-11-22T11:00:00.000Z")
      record_write(db, note.id, 3, "mcp", "burl-44", here, "2026-11-22T11:00:01.000Z")
      record_write(db, note.id, 4, "mcp", "burl-44", here, "2026-11-22T11:00:02.000Z")
      changes = blocks.map { |b| Burl::Seen::Change.new(Burl::Seen::Kind::Added, b.stable_id, b.text) }
      shares = who.shares(db.db, notes, note.id, changes)
      shares.map(&.name).should eq ["burl-44 ?", "you . #{here}"]
      shares.map(&.added).should eq [3, 2]
      who.names(shares).should eq "burl-44 ?, you . #{here}"
    end
  end

  it "reads the ink from the author card: amber for an agent, ink for you, grey for no author (W-1)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "N")
      notes.append_body(note.id, "a\nb\nc")
      blocks = notes.blocks.of(note.id)
      record_write(db, note.id, 0, "ui", here, here, "2026-11-22T10:00:00.000Z")
      record_write(db, note.id, 1, "mcp", "burl-44", here, "2026-11-22T11:00:00.000Z")
      changes = blocks.map { |b| Burl::Seen::Change.new(Burl::Seen::Kind::Added, b.stable_id, b.text) }
      tones = who.shares(db.db, notes, note.id, changes).to_h { |s| {s.name, s.card.tone} }
      tones["burl-44 ?"].should eq Burl::UI::AuthorCard::Tone::Amber
      tones["you . #{here}"].should_not eq Burl::UI::AuthorCard::Tone::Amber
      tones["No author recorded"].should eq Burl::UI::AuthorCard::Tone::Grey
    end
  end

  it "counts a removed line for no writer: a removal-only note is the one No author recorded share, with no counts" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "N")
      notes.append_body(note.id, "a")
      removed = Burl::Seen::Change.new(Burl::Seen::Kind::Removed, "r" * 32, "gone")
      shares = who.shares(db.db, notes, note.id, [removed])
      shares.map(&.name).should eq ["No author recorded"]
      shares.map(&.lines).should eq [0]
    end
  end

  it "leaves a removal out of a writer's counts when the note also has lines that writer wrote" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "N")
      notes.append_body(note.id, "a")
      block = notes.blocks.of(note.id)[0]
      record_write(db, note.id, 0, "mcp", "burl-44", here, "2026-11-22T11:00:00.000Z")
      changes = [Burl::Seen::Change.new(Burl::Seen::Kind::Added, block.stable_id, block.text),
                 Burl::Seen::Change.new(Burl::Seen::Kind::Removed, "r" * 32, "gone")]
      shares = who.shares(db.db, notes, note.id, changes)
      shares.map(&.name).should eq ["burl-44 ?"]
      {shares[0].added, shares[0].removed}.should eq({1, 0})
    end
  end

  it "names the writer of the note's newest line where a row has no counts" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "N")
      notes.append_body(note.id, "a\nb")
      record_write(db, note.id, 0, "ui", here, here, "2026-11-22T10:00:00.000Z")
      record_write(db, note.id, 1, "mcp", "burl-44", here, "2026-11-22T11:00:00.000Z")
      who.newest(db.db, notes, note.id).map(&.name).should eq ["burl-44 ?"]
      empty = notes.create(nil, "Empty")
      who.newest(db.db, notes, empty.id).map(&.name).should eq ["No author recorded"]
    end
  end

  describe ".sections" do
    row = ->(id : Int64, title : String, at : String) do
      Burl::Updates::Row.new(note_id: id, title: title, updated_at: at, said: Burl::Updates::Said::Counted,
        added: 0, changed: 0, removed: 0, open: 0)
    end
    share = ->(name : String, at : String, added : Int32) do
      Burl::UI::UpdatesWho::Share.new(Burl::UI::AuthorCard::Card.new(Burl::UI::AuthorCard::Tone::Ink, [name]), added, 0, 0, at)
    end

    it "makes a heading per writer, ordered by their newest change, with No author recorded last" do
      rows = [row.call(1_i64, "Late note", "t3"), row.call(2_i64, "Getting started", "t2"), row.call(3_i64, "Welcome", "t1")]
      shares = {
        1_i64 => [share.call("burl-44 ?", "2026-11-22T12:00", 1)],
        2_i64 => [share.call("burl-44 ?", "2026-11-22T11:00", 3), share.call("you . lenovo", "2026-11-22T10:00", 2)],
        3_i64 => [share.call("No author recorded", "", 1)],
      }
      sections = who.sections(rows, shares)
      sections.map(&.name).should eq ["burl-44 ?", "you . lenovo", "No author recorded"]
      sections[0].entries.map { |(r, s)| {r.title, s.added} }.should eq [{"Late note", 1}, {"Getting started", 3}]
      sections[1].entries.map { |(r, s)| {r.title, s.added} }.should eq [{"Getting started", 2}]
    end

    it "puts a row with no shares under No author recorded" do
      sections = who.sections([row.call(9_i64, "Bare", "t")], {} of Int64 => Array(Burl::UI::UpdatesWho::Share))
      sections.map(&.name).should eq ["No author recorded"]
    end
  end
end
