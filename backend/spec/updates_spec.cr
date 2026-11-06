require "./spec_helper"
require "../src/burl"

# The full-page Updates view's rows (plan 369 slice 3, REVIEW 1135 items
# 4, 6 and 7; frames U6, U8, U9). The UI draws `Burl::Updates`; what it
# draws is ui/spec/render's.

private def updates_fixture(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    yield db, notes, Burl::Seen.new(db.db, notes, "device-a")
  end
end

# An agent's edit by line identity, every other line keeping its id, as
# `burl_note_insert_lines` writes it. The pause keeps two writes'
# millisecond stamps apart, so "newest first" is not a tie.
private def updates_append(notes : Burl::Notes, id : Int64, line : String) : Nil
  sleep 3.milliseconds
  lines = notes.blocks.of(id).map { |block| {block.stable_id.as(String?), block.text} }
  notes.set_body_lines(id, lines + [{nil.as(String?), line}])
end

private def updates_ask(notes : Burl::Notes, id : Int64, title : String) : Nil
  updates_append(notes, id, "")
  updates_append(notes, id, "## #{title} {single}")
  updates_append(notes, id, "")
  updates_append(notes, id, "- [ ] Yes")
  updates_append(notes, id, "- [ ] No")
end

# A note's stamps set by hand. The trigger that moves `updated_at` fires
# on an edit's columns, not on these, so what is written here stays.
private def updates_stamp(db, id : Int64, created : Time, updated : Time) : Nil
  db.db.exec("UPDATE notes SET created_at = ?, updated_at = ? WHERE id = ?",
    Burl::Updates.stamp(created), Burl::Updates.stamp(updated), id)
end

private def updates_open(db, notes) : Array({Int64, Array(Int32)})
  Burl::Bell.new(db.db, notes).open_questions
end

private def updates_rows(db, notes, seen, window : Burl::Updates::Window, now : Time = Time.utc)
  Burl::Updates.changes(db.db, notes, seen, window, now, updates_open(db, notes))
end

describe "Burl::Updates.changes, since you looked (U6)" do
  # The AC: by default the notes changed since he looked, newest first,
  # each with its time and lines added, changed and removed -- every one
  # of them, not the popup's five.
  it "lists every note changed since you looked, newest first, with its line counts and open marker" do
    updates_fixture do |db, notes, seen|
      older = notes.create(nil, "Older", body: "one\ntwo\nthree")
      ids = (1..6).map { |i| notes.create(nil, "N#{i}", body: "n#{i}").id }
      newer = notes.create(nil, "Newer", body: "alpha")
      seen.enable!
      blocks = notes.blocks.of(older.id).map(&.stable_id)
      sleep 3.milliseconds
      # "two" removed and "four" added in different places, so the diff
      # does not pair them into one changed line (bell_spec's {0, 2, 0}).
      notes.set_body_lines(older.id, [{blocks[0].as(String?), "ONE"}, {blocks[2].as(String?), "three"}, {nil.as(String?), "four"}])
      ids.each { |id| updates_append(notes, id, "more") }
      updates_ask(notes, newer.id, "Ship it?")

      rows = updates_rows(db, notes, seen, Burl::Updates::Window::Looked)
      rows.map(&.title).should eq ["Newer", "N6", "N5", "N4", "N3", "N2", "N1", "Older"]
      rows.all?(&.said.counted?).should be_true
      row = rows.last
      {row.added, row.changed, row.removed}.should eq({1, 1, 1})
      rows.first.open.should eq 1
      rows.last.open.should eq 0
    end
  end

  it "lists a note created since you looked, every line added, and drops a note once looked at" do
    updates_fixture do |db, notes, seen|
      notes.create(nil, "Old", body: "x")
      seen.enable!
      made = notes.create(nil, "Made", body: "a\nb")
      rows = updates_rows(db, notes, seen, Burl::Updates::Window::Looked)
      rows.map { |r| {r.title, r.added, r.said} }.should eq [{"Made", 2, Burl::Updates::Said::Counted}]
      seen.mark!(made.id)
      updates_rows(db, notes, seen, Burl::Updates::Window::Looked).should be_empty
    end
  end

  it "is the same set the bell counts on its left" do
    updates_fixture do |db, notes, seen|
      a = notes.create(nil, "A", body: "a")
      notes.create(nil, "B", body: "b")
      seen.enable!
      updates_append(notes, a.id, "more")
      rows = updates_rows(db, notes, seen, Burl::Updates::Window::Looked)
      rows.size.should eq Burl::Bell.summary(db.db, notes, seen).changed
    end
  end
end

describe "Burl::Updates.changes, a window (U9; plan 369 slice 3 rulings, 2026-11-06)" do
  it "lists every note changed in the last 24 hours or 7 days, read ones too, saying 'changed' or 'new note'" do
    updates_fixture do |db, notes, seen|
      now = Time.utc(2026, 11, 6, 15, 0, 0)
      hour = notes.create(nil, "Hour ago", body: "a")
      fresh = notes.create(nil, "Made today", body: "b")
      days = notes.create(nil, "Three days ago", body: "c")
      weeks = notes.create(nil, "Two weeks ago", body: "d")
      seen.enable! # every note seen: a window lists them anyway
      updates_stamp(db, hour.id, now - 30.days, now - 1.hour)
      updates_stamp(db, fresh.id, now - 2.hours, now - 2.hours)
      updates_stamp(db, days.id, now - 30.days, now - 3.days)
      updates_stamp(db, weeks.id, now - 30.days, now - 14.days)

      day = updates_rows(db, notes, seen, Burl::Updates::Window::Day, now)
      day.map { |r| {r.title, r.said} }.should eq [
        {"Hour ago", Burl::Updates::Said::Changed},
        {"Made today", Burl::Updates::Said::NewNote},
      ]
      week = updates_rows(db, notes, seen, Burl::Updates::Window::Week, now)
      week.map(&.title).should eq ["Hour ago", "Made today", "Three days ago"]
      week[2].said.changed?.should be_true
    end
  end

  # Ruled 2026-11-06 (P11): every note was created within 'all', so the
  # word there is "changed", never "new note".
  it "says 'changed' for every row under all, a note made today included" do
    updates_fixture do |db, notes, seen|
      now = Time.utc(2026, 11, 6, 15, 0, 0)
      old = notes.create(nil, "Old", body: "a")
      fresh = notes.create(nil, "Fresh", body: "b")
      updates_stamp(db, old.id, now - 400.days, now - 300.days)
      updates_stamp(db, fresh.id, now - 1.hour, now - 1.hour)
      rows = updates_rows(db, notes, seen, Burl::Updates::Window::All, now)
      rows.map { |r| {r.title, r.said} }.should eq [
        {"Fresh", Burl::Updates::Said::Changed},
        {"Old", Burl::Updates::Said::Changed},
      ]
    end
  end

  # Counts follow the tab, not the row (item 7): a note you have not
  # looked at says "changed" under a window although its counts are known.
  it "gives no line counts under a window, even for a note changed since you looked" do
    updates_fixture do |db, notes, seen|
      note = notes.create(nil, "Note", body: "a")
      seen.enable!
      updates_append(notes, note.id, "b")
      # Made long ago, so the row is "changed" rather than "new note".
      db.db.exec("UPDATE notes SET created_at = ? WHERE id = ?", Burl::Updates.stamp(Time.utc - 30.days), note.id)
      row = updates_rows(db, notes, seen, Burl::Updates::Window::Day).first
      {row.said, row.added, row.changed, row.removed}.should eq({Burl::Updates::Said::Changed, 0, 0, 0})
    end
  end

  it "leaves archived notes out, as search and the tree do, and works with tracking off" do
    updates_fixture do |db, notes, seen|
      kept = notes.create(nil, "Kept", body: "a")
      gone = notes.create(nil, "Gone", body: "b")
      notes.set_archived(gone.id, true)
      seen.enabled?.should be_false
      updates_rows(db, notes, seen, Burl::Updates::Window::All).map(&.note_id).should eq [kept.id]
    end
  end

  it "marks a row holding an open question with how many" do
    updates_fixture do |db, notes, seen|
      note = notes.create(nil, "Asks", body: "x")
      updates_ask(notes, note.id, "One?")
      updates_ask(notes, note.id, "Two?")
      updates_rows(db, notes, seen, Burl::Updates::Window::Day).first.open.should eq 2
    end
  end
end

describe "Burl::Updates::Window" do
  it "is rolling: day is the last 24 hours, week the last 7 days, and the others have no start" do
    now = Time.utc(2026, 11, 6, 15, 0, 0)
    Burl::Updates::Window::Day.since(now).should eq now - 24.hours
    Burl::Updates::Window::Week.since(now).should eq now - 7.days
    Burl::Updates::Window::All.since(now).should be_nil
    Burl::Updates::Window::Looked.since(now).should be_nil
  end

  it "parses what it writes, and refuses anything else" do
    Burl::Updates::Window.values.each { |w| Burl::Updates::Window.parse?(w.key).should eq w }
    Burl::Updates::Window.parse?("fortnight").should be_nil
  end
end

describe "Burl::Updates.asking, the open-questions filter (U8; rulings P2, P3)" do
  it "lists every note holding an open question, naming its FIRST open question, newest asked first" do
    updates_fixture do |db, notes, seen|
      early = notes.create(nil, "Early", body: "x")
      updates_ask(notes, early.id, "First of early?")
      late = notes.create(nil, "Late", body: "y")
      updates_ask(notes, late.id, "First of late?")
      updates_ask(notes, late.id, "Second of late?")
      sleep 3.milliseconds
      # Asked after Late's, so Early's newest is newer -- but its row is
      # ordered by the question it names, its first, which is older.
      updates_ask(notes, early.id, "Second of early?")

      rows = Burl::Updates.asking(notes, updates_open(db, notes))
      rows.map { |r| {r.title, r.question, r.open} }.should eq [
        {"Late", "First of late?", 2},
        {"Early", "First of early?", 2},
      ]
      line = notes.find(late.id).not_nil!.body.lines.index!("## First of late? {single}")
      rows.first.line.should eq line
      rows.first.asked_ms.should_not be_nil
    end
  end

  it "lists every open question however old, and none that is answered" do
    updates_fixture do |db, notes, seen|
      old = notes.create(nil, "Old", body: "## Old? {single}\n\n- [ ] a\n- [ ] b")
      notes.create(nil, "Answered", body: "## Done? {single}\n\n- [x] a\n- [ ] b")
      updates_stamp(db, old.id, Time.utc - 400.days, Time.utc - 400.days)
      Burl::Updates.asking(notes, updates_open(db, notes)).map(&.title).should eq ["Old"]
    end
  end
end

# burl-support's F3: a note changed 23 hours 59 minutes ago is under 'day';
# two minutes later, with nothing written, it is not. The window rolls with
# the clock the rows are asked at.
describe "Burl::Updates.changes, a window as the clock advances" do
  it "drops a note from 'day' once it is more than 24 hours old" do
    updates_fixture do |db, notes, seen|
      now = Time.utc(2026, 11, 6, 15, 0, 0)
      note = notes.create(nil, "Edge", body: "a")
      updates_stamp(db, note.id, now - 30.days, now - 23.hours - 59.minutes)
      updates_rows(db, notes, seen, Burl::Updates::Window::Day, now).map(&.title).should eq ["Edge"]
      updates_rows(db, notes, seen, Burl::Updates::Window::Day, now + 2.minutes).should be_empty
    end
  end
end

# burl-support's F4 on b155df4f (ruled by burl-coordinator, 2026-11-06): the
# open-questions rows are kept by each note's hash, the bell's own cache, so
# a refresh reads again only a note whose hash moved -- the way
# `Search.scan_note` is used there -- and answers what a fresh read would.
describe "Burl::Updates.asking with a memo" do
  it "reads only the notes whose hash moved, and answers as a fresh read does" do
    updates_fixture do |db, notes, seen|
      a = notes.create(nil, "A", body: "## One? {single}\n\n- [ ] x\n- [ ] y")
      notes.create(nil, "B", body: "## Two? {single}\n\n- [ ] x\n- [ ] y")
      bell = Burl::Bell.new(db.db, notes)
      memo = Burl::Updates::AskingMemo.new
      first = Burl::Updates.asking(notes, bell.open_questions, memo, ->bell.hash_of(Int64))
      memo.reads.should eq 2
      again = Burl::Updates.asking(notes, bell.open_questions, memo, ->bell.hash_of(Int64))
      memo.reads.should eq 0
      again.should eq first
      notes.set_body(a.id, "## One, renamed? {single}\n\n- [ ] x\n- [ ] y")
      moved = Burl::Updates.asking(notes, bell.open_questions, memo, ->bell.hash_of(Int64))
      memo.reads.should eq 1
      moved.should eq Burl::Updates.asking(notes, bell.open_questions)
      moved.map(&.question).should contain "One, renamed?"
    end
  end
end
