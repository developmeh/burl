require "./spec_helper"
require "../src/burl"

# Plan 369, REVIEW 1522 S4 (items 4 and 5; Paul, 2026-11-18): Clear all,
# the verb `seen.clear_all`, and its undo, which puts back every mark the
# clear replaced, even over a look taken since.

private SC_AGENT = "burl-mcp on lenovo"

private def sc_args(list : String) : Burl::Verbs::Args
  Burl::Verbs::Args.new(JSON.parse(%({"list": "#{list}"})))
end

private def sc_fixture(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    old = notes.create(nil, "Old", body: "a")
    seen = Burl::Seen.new(db.db, notes)
    seen.enable!
    old_line = notes.blocks.of(old.id).first.stable_id
    sleep 3.milliseconds
    notes.set_body_lines(old.id, [{old_line.as(String?), "a"}, {nil.as(String?), "b"}])
    made = notes.create(nil, "Made", body: "new")
    notes.annotate(old.id, old_line, "a remark", SC_AGENT)
    news = Burl::RemarkNews.new(db.db)
    # The fixture fired: two notes read as changed, one remark as new.
    seen.unseen_ids.sort.should eq([old.id, made.id].sort)
    news.count.should eq(1)
    yield db, notes, seen, news, old, made
  end
end

describe Burl::Verbs::SeenClearAll do
  verb = Burl::Verbs::SeenClearAll.new

  it "clears changes and leaves remarks; its undo makes the same notes changed again, a new note included" do
    sc_fixture do |_db, notes, seen, news, old, made|
      done = verb.run(notes, sc_args("changes"))
      seen.unseen_ids.should be_empty
      news.count.should eq(1)
      verb.undo(notes, done.undo)
      seen.unseen_ids.sort.should eq([old.id, made.id].sort)
      # The note never looked at has no row again, as before the clear.
      seen.raw_mark(made.stable_id).should be_nil
    end
  end

  it "clears remarks and leaves changes; its undo makes them new again" do
    sc_fixture do |_db, notes, seen, news, old, made|
      done = verb.run(notes, sc_args("remarks"))
      news.count.should eq(0)
      seen.unseen_ids.sort.should eq([old.id, made.id].sort)
      verb.undo(notes, done.undo)
      news.count.should eq(1)
    end
  end

  it "clears both for the Updates view, and undoes both" do
    sc_fixture do |_db, notes, seen, news, _old, _made|
      done = verb.run(notes, sc_args("both"))
      seen.unseen_ids.should be_empty
      news.count.should eq(0)
      verb.undo(notes, done.undo)
      seen.unseen_ids.size.should eq(2)
      news.count.should eq(1)
    end
  end

  it "puts every mark back on undo, even over a look taken since (Paul's ruling)" do
    sc_fixture do |_db, notes, seen, _news, old, _made|
      done = verb.run(notes, sc_args("changes"))
      seen.mark!(old.id)
      verb.undo(notes, done.undo)
      seen.unseen_ids.includes?(old.id).should be_true
    end
  end

  it "previews what it would clear and changes nothing doing so" do
    sc_fixture do |_db, notes, seen, news, old, made|
      preview = verb.preview(notes, sc_args("both"))
      preview.changes.map { |c| {c.note_id, c.field} }.sort.should eq([{old.id, "remarks"}, {old.id, "seen"}, {made.id, "seen"}].sort)
      seen.unseen_ids.size.should eq(2)
      news.count.should eq(1)
    end
  end

  it "refuses a list it does not know" do
    sc_fixture do |_db, notes, _seen, _news, _old, _made|
      expect_raises(Burl::Verbs::Refused, /changes, remarks or both/) { verb.run(notes, sc_args("all")) }
    end
  end
end
