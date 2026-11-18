require "./spec_helper"
require "../src/burl"

# Plan 369, REVIEW 1522 S3 (item 3, frame 369-R2): new remarks in the
# Updates view. A note whose only news since you looked is remarks is
# listed and says so, any note with new remarks carries a count, and the
# remarks chip lists every note with new remarks.

private UR_DEVICE = "e" * 32
private UR_AGENT  = "burl-mcp on lenovo"

private def ur_fixture(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    seen = Burl::Seen.new(db.db, notes, UR_DEVICE)
    yield db, notes, seen, Burl::RemarkNews.new(db.db, UR_DEVICE)
  end
end

private def ur_changes(db, notes, seen, news, window = Burl::Updates::Window::Looked)
  Burl::Updates.changes(db.db, notes, seen, window, Time.utc, [] of {Int64, Array(Int32)}, news.lines)
end

describe "Burl::Updates with remarks (REVIEW 1522 S3)" do
  it "lists a note whose only news is remarks, at its newest remark, and counts remarks on a changed note" do
    ur_fixture do |db, notes, seen, news|
      quiet = notes.create(nil, "Welcome", body: "mine at the desk\nthird")
      edited = notes.create(nil, "Edited", body: "x")
      seen.enable!
      lines = notes.blocks.of(quiet.id).map(&.stable_id)
      notes.annotate(quiet.id, lines[0], "first", UR_AGENT, "2099-01-01T00:00:01.000Z")
      notes.annotate(quiet.id, lines[1], "newest", UR_AGENT, "2099-01-01T00:00:02.000Z")
      edit_line = notes.blocks.of(edited.id).first.stable_id
      sleep 3.milliseconds
      notes.set_body_lines(edited.id, [{edit_line.as(String?), "x"}, {nil.as(String?), "y"}])
      notes.annotate(edited.id, edit_line, "on the edit", UR_AGENT, "2000-01-01T00:00:00.000Z")

      rows = ur_changes(db, notes, seen, news)
      rows.map(&.title).should eq ["Welcome", "Edited"]
      welcome = rows[0]
      welcome.said.remarked?.should be_true
      welcome.remarks.should eq(2)
      welcome.remark_line.should eq(lines[1])
      welcome.remark_author.should eq(UR_AGENT)
      welcome.updated_at.should eq("2099-01-01T00:00:02.000Z")
      rows[1].said.counted?.should be_true
      rows[1].remarks.should eq(1)
      rows[1].added.should eq(1)
    end
  end

  it "marks remarks under a window but adds no row for them: a window lists by time" do
    ur_fixture do |db, notes, seen, news|
      a = notes.create(nil, "A", body: "a")
      b = notes.create(nil, "B", body: "b")
      notes.annotate(a.id, notes.blocks.of(a.id).first.stable_id, "r", UR_AGENT)
      rows = ur_changes(db, notes, seen, news, Burl::Updates::Window::All)
      rows.map(&.title).sort.should eq ["A", "B"]
      rows.find! { |r| r.title == "A" }.remarks.should eq(1)
      rows.find! { |r| r.title == "B" }.remarks.should eq(0)
      rows.none?(&.said.remarked?).should be_true
    end
  end

  it "lists every note with new remarks for the chip, newest first, and none once read (the control)" do
    ur_fixture do |db, notes, seen, news|
      a = notes.create(nil, "A", body: "a")
      b = notes.create(nil, "B", body: "b")
      notes.create(nil, "C", body: "c")
      la = notes.blocks.of(a.id).first.stable_id
      notes.annotate(a.id, la, "old", UR_AGENT, "2000-01-01T00:00:00.000Z")
      notes.annotate(b.id, notes.blocks.of(b.id).first.stable_id, "new", UR_AGENT, "2001-01-01T00:00:00.000Z")
      list = Burl::Updates.remarked(notes, news.lines, [] of {Int64, Array(Int32)})
      list.map(&.title).should eq ["B", "A"]
      list.all?(&.said.remarked?).should be_true
      news.read_line!(la)
      Burl::Updates.remarked(notes, news.lines, [] of {Int64, Array(Int32)}).map(&.title).should eq ["B"]
    end
  end
end
