require "./spec_helper"
require "../src/burl/phone_views"

# `PhoneEngine#questions` answers for one note. The app asks it for each
# note with something open after every publish, so it scans that note
# alone.

private module Scanned
  class_property? counting = false
  class_getter ids = [] of Int64
end

module Burl::Search
  def self.scan_note(note : Burl::Note, query : Query) : Section?
    Scanned.ids << note.id if Scanned.counting?
    previous_def
  end
end

private OPEN_BODY = "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No\n"

private def scanned_by(&) : Array(Int64)
  Scanned.ids.clear
  Scanned.counting = true
  begin
    yield
  ensure
    Scanned.counting = false
  end
  Scanned.ids.dup
end

private def titles(engine : Burl::PhoneEngine, note_id : Int64) : Array(String)
  engine.questions(note_id).map(&.title)
end

describe "Burl::PhoneEngine#questions, for one note" do
  it "scans the asked note and no other" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "First", body: OPEN_BODY)
      asked = notes.create(nil, "Asked", body: OPEN_BODY)
      notes.create(nil, "Last", body: OPEN_BODY)
      engine = Burl::PhoneEngine.new(db)
      scanned_by { titles(engine, asked.id).should eq(["Ship it?"]) }.should eq([asked.id])
    end
  end

  it "answers open questions, and nothing for answered, stale or no questions, or an id not in the copy" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      open = notes.create(nil, "Open", body: OPEN_BODY)
      answered = notes.create(nil, "Answered", body: "## Done? {single}\n\n- [x] A\n- [ ] B\n")
      stale = notes.create(nil, "Stale", body: "## Gone? {single stale}\n\n- [ ] C\n- [ ] D\n")
      plain = notes.create(nil, "Plain", body: "no question here")
      engine = Burl::PhoneEngine.new(db)
      titles(engine, open.id).should eq(["Ship it?"])
      [answered.id, stale.id, plain.id, 999_999_i64].each { |id| titles(engine, id).should be_empty }
    end
  end

  it "answers nothing for an archived or a deleted note, or one under either, scanning none" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      archived = notes.create(nil, "Archived", body: OPEN_BODY)
      under_archived = notes.create(archived.id, "Under archived", body: OPEN_BODY)
      deleted = notes.create(nil, "Deleted one", body: OPEN_BODY)
      under_deleted = notes.create(deleted.id, "Under deleted", body: OPEN_BODY)
      Burl::Archive.archive!(notes, archived.id)
      Burl::Deleted.trash!(notes, deleted.id)
      engine = Burl::PhoneEngine.new(db)
      gone = [archived.id, under_archived.id, deleted.id, under_deleted.id]
      scanned_by { gone.each { |id| titles(engine, id).should be_empty } }.should be_empty
    end
  end
end
