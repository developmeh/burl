require "./spec_helper"

# Plan 369, REVIEW 1522 S2, the backend half: the bell counts remarks new
# to you and lists their lines for the Remarks tab (item 1, frame
# 369-R1).

private BR_DEVICE = "d" * 32
private BR_AGENT  = "burl-mcp on lenovo"

private def br_fixture(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    yield db, notes, Burl::Seen.new(db.db, notes, BR_DEVICE), Burl::RemarkNews.new(db.db, BR_DEVICE)
  end
end

describe "Burl::Bell remarks (REVIEW 1522 S2)" do
  it "counts new remarks and lists one row per line, newest first, with its newest remark's words" do
    br_fixture do |db, notes, seen, news|
      a = notes.create(nil, "Welcome", body: "mine at the desk\nthird line")
      ids = notes.blocks.of(a.id).map(&.stable_id)
      notes.annotate(a.id, ids[1], "older", BR_AGENT, "2026-08-23T14:30:00.000Z")
      notes.annotate(a.id, ids[0], "first", BR_AGENT, "2026-08-23T14:33:00.000Z")
      notes.annotate(a.id, ids[0], "then note it in HANDOFF", BR_AGENT, "2026-08-23T14:34:00.000Z")
      bell = Burl::Bell.new(db.db, notes).summary(seen, news: news)
      bell.remarks.should eq(3)
      bell.remarked.should eq(2)
      bell.idle?.should be_false
      rows = bell.remarking
      rows.map(&.line_text).should eq(["mine at the desk", "third line"])
      rows[0].title.should eq("Welcome")
      rows[0].words.should eq("then note it in HANDOFF")
      rows[0].author.should eq(BR_AGENT)
      rows[0].new_count.should eq(2)
      rows[0].line_id.should eq(ids[0])
    end
  end

  it "counts remarks with changes tracking off too: a remark is not a change" do
    br_fixture do |db, notes, seen, news|
      seen.enabled?.should be_false
      a = notes.create(nil, "Welcome", body: "x")
      notes.annotate(a.id, notes.blocks.of(a.id).first.stable_id, "r", BR_AGENT)
      bell = Burl::Bell.new(db.db, notes).summary(seen, news: news)
      bell.tracking.should be_false
      bell.remarks.should eq(1)
      bell.remarking.size.should eq(1)
    end
  end

  it "is idle and lists nothing once the line is read (the control: no news, no rows)" do
    br_fixture do |db, notes, seen, news|
      a = notes.create(nil, "Welcome", body: "x")
      line = notes.blocks.of(a.id).first.stable_id
      notes.annotate(a.id, line, "r", BR_AGENT)
      news.read_line!(line)
      bell = Burl::Bell.new(db.db, notes).summary(seen, news: news)
      bell.remarks.should eq(0)
      bell.remarking.should be_empty
      bell.idle?.should be_true
    end
  end

  it "stops at five rows and still counts every line" do
    br_fixture do |db, notes, seen, news|
      a = notes.create(nil, "Many", body: (1..7).map { |i| "line #{i}" }.join("\n"))
      notes.blocks.of(a.id).each { |b| notes.annotate(a.id, b.stable_id, "r", BR_AGENT) }
      bell = Burl::Bell.new(db.db, notes).summary(seen, news: news)
      bell.remarked.should eq(7)
      bell.remarking.size.should eq(Burl::Bell::ROWS)
    end
  end
end
