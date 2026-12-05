require "./spec_helper"

# The history panel's list and Roll back (plan 285 HV2, REVIEW 2138),
# read off the note log (ADR-0067).

# "Welcome" with a child "Start", and "Examples" at the top, in a fresh
# notebook. `since` is the log's last row once they exist, so an example
# can look at its own rows while the `create` rows stay to be read.
private def nh_world(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    welcome = notes.create(nil, "Welcome", "one")
    start = notes.create(welcome.id, "Start", "body")
    examples = notes.create(nil, "Examples", "body")
    since = db.db.scalar("SELECT MAX(seq) FROM note_log").as(Int64)
    yield db, notes, welcome, start, examples, since
  end
end

private def nh_list(db : Burl::Database, stable_id : String, since : Int64, with_children = true)
  Burl::NoteHistory.list(db.db, db.merkle, stable_id, with_children, now: Time.utc, location: Time::Location::UTC)
    .select { |i| i.entry.seq > since }
end

private def nh_words(items) : Array({String, String, Bool, Bool})
  items.map { |i| {i.title, i.detail, i.roll_back, i.restore} }
end

private def nh_last_seq(db : Burl::Database) : Int64
  db.db.scalar("SELECT MAX(seq) FROM note_log").as(Int64)
end

describe Burl::NoteHistory do
  it "words a note's own and its children's changes as the panel draws them, newest first" do
    nh_world do |db, notes, welcome, start, examples, since|
      notes.rename(start.id, "Getting started")
      notes.move(examples.id, welcome.id, "z")
      notes.set_body(welcome.id, "one\ntwo")
      Burl::NoteLog.by = "mcp:claude"
      begin
        notes.set_body(welcome.id, "one\ntwo\nthree\nfour")
      ensure
        Burl::NoteLog.by = nil
      end
      notes.set_body(welcome.id, "one\nTWO\nthree")
      notes.set_body(welcome.id, "ONE\nTWO\nthree")
      items = nh_list(db, welcome.stable_id, since)
      nh_words(items).should eq([
        {"Welcome edited", "1 line changed", true, false},
        {"Welcome edited", "-1 line", true, false},
        {"Welcome edited", "+2 lines -- claude", true, false},
        {"Welcome edited", "+1 line", true, false},
        {"\"Examples\" moved here", "from the top", false, false},
        {"\"Getting started\"", "renamed, was \"Start\"", true, false},
      ])
      items.map(&.day).uniq.should eq(["TODAY"])
      items.first.time.should match(/\A\d\d:\d\d\z/)

      # Without the notes under it, only Welcome's own rows.
      nh_list(db, welcome.stable_id, since, with_children: false).map(&.title).uniq.should eq(["Welcome edited"])
      # And its creation, before them all.
      Burl::NoteHistory.list(db.db, db.merkle, welcome.stable_id, false).last.title.should eq("Welcome created")
    end
  end

  it "finds a deleted child under its old parent, with Restore, and only with the notes under it" do
    nh_world do |db, notes, welcome, start, _examples, since|
      Burl::Deleted.trash!(notes, start.id)
      nh_words(nh_list(db, welcome.stable_id, since)).should eq([{"\"Start\" deleted", "was under Welcome", false, true}])
      nh_list(db, welcome.stable_id, since, with_children: false).should be_empty

      Burl::Deleted.restore!(notes, start.id)
      nh_words(nh_list(db, welcome.stable_id, since)).should eq([
        {"\"Start\" restored", "", true, false},
        {"\"Start\" deleted", "was under Welcome", false, false},
      ])
    end
  end

  it "lists an entry whose version thinning cleared as not kept, without Roll back" do
    nh_world do |db, notes, welcome, _start, _examples, since|
      notes.set_body(welcome.id, "two")
      db.db.exec "UPDATE note_log SET version = NULL"
      nh_words(nh_list(db, welcome.stable_id, since)).should eq([{"Welcome edited", "version not kept", false, false}])
    end
  end

  it "heads each day TODAY, YESTERDAY, then its date, with the year only in another year" do
    zone = Time::Location.fixed("spec", -5 * 3600)
    now = Time.local(2026, 12, 4, 0, 30, location: zone)
    Burl::NoteHistory.day(now, now).should eq("TODAY")
    Burl::NoteHistory.day(now - 1.hour, now).should eq("YESTERDAY")
    Burl::NoteHistory.day(Time.local(2026, 11, 30, 23, 0, location: zone), now).should eq("MON 30 NOV")
    Burl::NoteHistory.day(Time.local(2025, 11, 30, 9, 0, location: zone), now).should eq("SUN 30 NOV 2025")
  end
end

describe "Burl::Notes#roll_back!" do
  it "sets the lines back to an entry's version, keeps the later entries, and logs a rollback naming it" do
    nh_world do |db, notes, welcome, _start, _examples, since|
      notes.set_body(welcome.id, "one\ntwo")
      target = nh_last_seq(db)
      line = notes.blocks.of(welcome.id).first.stable_id
      notes.set_body(welcome.id, "one\ntwo\nthree")

      notes.roll_back!(welcome.id, target).should be_true
      notes.find(welcome.id).not_nil!.body.should eq("one\ntwo")
      notes.blocks.of(welcome.id).first.stable_id.should eq(line)
      rows = db.db.query_all("SELECT kind, from_sort_key FROM note_log WHERE seq > ? ORDER BY seq", since,
        as: {String, String?})
      rows.should eq([{"save", nil}, {"save", nil}, {"rollback", target.to_s}])

      items = nh_list(db, welcome.stable_id, since)
      items.first.title.should eq("Welcome rolled back")
      items.first.detail.should match(/\Ato \d\d:\d\d today\z/)
      items.size.should eq(3)
    end
  end

  it "keeps a rollback's label after a later rename, and leaves the title as it is" do
    nh_world do |db, notes, welcome, _start, _examples, since|
      notes.set_body(welcome.id, "first")
      target = nh_last_seq(db)
      at = db.db.query_one("SELECT at FROM note_log WHERE seq = ?", target, as: String)
      notes.rename(welcome.id, "Renamed")
      notes.set_body(welcome.id, "second")
      notes.roll_back!(welcome.id, target)
      notes.rename(welcome.id, "Renamed again")

      notes.find(welcome.id).not_nil!.title.should eq("Renamed again")
      notes.find(welcome.id).not_nil!.body.should eq("first")
      rolled = nh_list(db, welcome.stable_id, since).find! { |i| i.entry.kind == "rollback" }
      rolled.detail.should eq("to #{Time.parse_rfc3339(at).to_s("%H:%M")} today")
    end
  end

  it "writes nothing when the lines are already that version's, and refuses a version not kept" do
    nh_world do |db, notes, welcome, _start, _examples, since|
      notes.set_body(welcome.id, "two")
      target = nh_last_seq(db)
      notes.roll_back!(welcome.id, target).should be_false
      nh_last_seq(db).should eq(target)
      nh_last_seq(db).should be > since

      db.db.exec "UPDATE note_log SET version = NULL"
      expect_raises(Burl::Notes::RollBackError, /not kept/) { notes.roll_back!(welcome.id, target) }
    end
  end
end
