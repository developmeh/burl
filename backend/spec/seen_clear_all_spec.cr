require "./spec_helper"
require "../src/burl"

# Plan 369, REVIEW 1522 S4 (items 4 and 5; Paul, 2026-11-18): Clear all,
# the verb `seen.clear_all`, and its undo, which puts back every mark the
# clear replaced, even over a look taken since.

private SC_AGENT = "burl-mcp on lenovo"

# A refusal partway through the clear's one write (burl-support2's F1):
# while `refuse_mark_of` names a note, marking it raises as a busy file
# would. Off by default, so every other caller marks as before.
class Burl::Seen
  class_property refuse_mark_of : String? = nil

  def mark_on(conn : DB::Connection, note_stable_id : String, hash : String) : Nil
    if note_stable_id == Burl::Seen.refuse_mark_of
      raise Exception.new("refused for the spec")
    end
    previous_def
  end
end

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

  # burl-support2's F1: the clear is one write. Another writer refusing it
  # partway -- here a trigger refusing the second note's mark -- leaves
  # NOTHING cleared, never some notes cleared with no Undo for them.
  it "clears all or nothing: a write refused partway leaves every note and remark as it was" do
    sc_fixture do |_db, notes, seen, news, _old, made|
      Burl::Seen.refuse_mark_of = made.stable_id
      begin
        expect_raises(Exception, "refused for the spec") { verb.run(notes, sc_args("both")) }
      ensure
        Burl::Seen.refuse_mark_of = nil
      end
      seen.unseen_ids.size.should eq(2)
      news.count.should eq(1)
    end
  end

  it "gives no mark back to a note deleted since the clear, leaving no orphan row" do
    sc_fixture do |db, notes, seen, _news, old, _made|
      # Old had a mark before the clear (enable! gave it one), which is the
      # case where an undo would write a row back.
      seen.raw_mark(old.stable_id).should_not be_nil
      done = verb.run(notes, sc_args("changes"))
      notes.delete(old.id)
      db.db.exec("DELETE FROM note_seen WHERE note_stable_id = ?", old.stable_id)
      verb.undo(notes, done.undo)
      db.db.query_one("SELECT COUNT(*) FROM note_seen WHERE note_stable_id = ?", old.stable_id, as: Int64).should eq(0)
    end
  end
end
