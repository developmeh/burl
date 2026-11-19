require "./spec_helper"

# Plan 369, REVIEW 1522 (Paul, 2026-11-18), slice S1: which remarks are
# new to the person at this machine.

private DEVICE = "a" * 32
private OTHER  = "b" * 32
private AGENT  = "burl-mcp on lenovo"

private def rn_setup(& : Burl::Database, Burl::Notes, Burl::Note, Array(String) ->)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "Host", body: "one\ntwo\nthree")
    yield db, notes, note, notes.blocks.of(note.id).map(&.stable_id)
  end
end

describe Burl::RemarkNews do
  it "lists an agent's remark as new, one row per line, and never the person's own" do
    rn_setup do |db, notes, note, ids|
      notes.annotate(note.id, ids[0], "mine", DEVICE)
      notes.annotate(note.id, ids[1], "first", AGENT)
      notes.annotate(note.id, ids[1], "reply", AGENT)
      news = Burl::RemarkNews.new(db.db, DEVICE)
      lines = news.lines
      lines.size.should eq(1)
      lines[0].line_stable_id.should eq(ids[1])
      lines[0].line_text.should eq("two")
      lines[0].new_count.should eq(2)
      lines[0].newest.text.should eq("reply")
      news.count.should eq(2)
    end
  end

  it "stops listing a line once its card has been open, and a later reply is new again" do
    rn_setup do |db, notes, note, ids|
      notes.annotate(note.id, ids[1], "first", AGENT)
      news = Burl::RemarkNews.new(db.db, DEVICE)
      news.read_line!(ids[1]).marked.should be_true
      news.lines.should be_empty
      notes.annotate(note.id, ids[1], "reply", AGENT)
      news.lines.map(&.newest.text).should eq(["reply"])
      news.lines[0].new_count.should eq(1)
    end
  end

  it "reads one line only: another line's remarks stay new" do
    rn_setup do |db, notes, note, ids|
      notes.annotate(note.id, ids[0], "a", AGENT)
      notes.annotate(note.id, ids[2], "c", AGENT)
      news = Burl::RemarkNews.new(db.db, DEVICE)
      news.read_line!(ids[0])
      news.lines.map(&.line_stable_id).should eq([ids[2]])
    end
  end

  it "keeps the person's marks per device: read here is still new on another machine" do
    rn_setup do |db, notes, note, ids|
      notes.annotate(note.id, ids[1], "r", AGENT)
      Burl::RemarkNews.new(db.db, DEVICE).read_line!(ids[1])
      Burl::RemarkNews.new(db.db, DEVICE).count.should eq(0)
      Burl::RemarkNews.new(db.db, OTHER).count.should eq(1)
    end
  end

  it "keeps the person's marks outside the merkle hash, as every note_seen row is (ADR-0053)" do
    rn_setup do |db, notes, note, ids|
      notes.annotate(note.id, ids[1], "r", AGENT)
      root = db.merkle.root_hash
      Burl::RemarkNews.new(db.db, DEVICE).read_line!(ids[1]).wrote.should be_true
      db.merkle.root_hash.should eq(root)
    end
  end

  it "never collides with an agent's or a session's marks, nor with Seen's device rows" do
    rn_setup do |db, notes, note, ids|
      remark = notes.annotate(note.id, ids[1], "r", AGENT)
      person = Burl::SeenMarks.person(DEVICE)
      Burl::SeenMarks.reader?(person).should be_true
      person.should_not eq(Burl::SeenMarks.reader(AGENT, nil))
      person.should_not eq(Burl::SeenMarks.reader(AGENT, "s1"))
      # An agent whose author is shaped like the person's key still gets
      # a key of its own, under its own prefix.
      Burl::SeenMarks.reader(person, nil).should_not eq(person)
      # An agent reading the remark does not read it for the person.
      Burl::SeenMarks.new(db.db, Burl::SeenMarks.reader(AGENT, nil)).mark!([{remark.stable_id, Burl::SeenMarks::REMARK}])
      Burl::RemarkNews.new(db.db, DEVICE).count.should eq(1)
      # And Seen refuses the person's key as a device.
      expect_raises(ArgumentError) { Burl::Seen.new(db.db, notes, person) }
    end
  end

  it "leaves out a removed remark (the control lists the live one)" do
    rn_setup do |db, notes, note, ids|
      gone = notes.annotate(note.id, ids[0], "removed", AGENT)
      notes.remove_annotation(gone.stable_id)
      notes.annotate(note.id, ids[2], "live", AGENT)
      Burl::RemarkNews.new(db.db, DEVICE).lines.map(&.newest.text).should eq(["live"])
    end
  end
end
