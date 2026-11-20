require "./spec_helper"
require "../src/burl"

# Paul, 2026-11-18 (REVIEW 1522): archived notes are left out of the
# Updates view's "since you looked" -- changed lines and remarks alike --
# and the bell counts what that list shows, so the two always agree.

private UA_AGENT = "burl-mcp on lenovo"

describe "Archived notes and 'since you looked' (REVIEW 1522)" do
  it "leaves an archived note's changes and remarks out of the list, the bell and Clear all, and keeps a live note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      live = notes.create(nil, "Live", body: "a")
      gone = notes.create(nil, "Gone", body: "b")
      quiet = notes.create(nil, "Quiet", body: "c")
      seen = Burl::Seen.new(db.db, notes)
      seen.enable!
      sleep 3.milliseconds
      [live, gone].each do |n|
        line = notes.blocks.of(n.id).first.stable_id
        notes.set_body_lines(n.id, [{line.as(String?), n.body}, {nil.as(String?), "more"}])
      end
      notes.annotate(quiet.id, notes.blocks.of(quiet.id).first.stable_id, "on a quiet note", UA_AGENT)
      notes.annotate(live.id, notes.blocks.of(live.id).first.stable_id, "on the live one", UA_AGENT)
      # The fixture fired: before the archive, all three are news.
      seen.unseen_ids.includes?(gone.id).should be_true
      Burl::Archive.archive!(notes, gone.id)
      Burl::Archive.archive!(notes, quiet.id)
      news = Burl::RemarkNews.new(db.db)

      rows = Burl::Updates.changes(db.db, notes, seen, Burl::Updates::Window::Looked, Time.utc,
        [] of {Int64, Array(Int32)}, news.lines)
      rows.map(&.title).should eq ["Live"]
      Burl::Updates.remarked(notes, news.lines, [] of {Int64, Array(Int32)}).map(&.title).should eq ["Live"]

      # The bell counts what the list shows.
      bell = Burl::Bell.new(db.db, notes).summary(seen, news: news)
      bell.changed.should eq(rows.size)
      bell.remarks.should eq(rows.sum(&.remarks))
      bell.remarking.map(&.title).should eq ["Live"]

      # Clear all clears what the list shows, and leaves the archived note's mark.
      before = seen.raw_mark(gone.stable_id)
      Burl::Verbs::SeenClearAll.new.run(notes, Burl::Verbs::Args.new(JSON.parse(%({"list": "both"}))))
      seen.raw_mark(gone.stable_id).should eq(before)
      Burl::Bell.live(db.db, seen.unseen_ids).should be_empty
    end
  end
end
