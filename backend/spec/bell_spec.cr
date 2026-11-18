require "./spec_helper"
require "../src/burl"

# The footer bell's numbers and its popup's rows (plan 369 slice 2,
# REVIEW 1135 items 2, 3, 4 and 9b). The UI draws `Burl::Bell.summary`;
# what it draws is ui/spec/render's.

private def bell_fixture(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    yield db, notes, Burl::Seen.new(db.db, notes, "device-a")
  end
end

# An agent's edit by line identity: `line` appended, every other line
# keeping its id, as `burl_note_insert_lines` writes it. The pause keeps
# two writes' millisecond stamps apart, so "newest first" is not a tie.
private def bell_append(notes : Burl::Notes, id : Int64, line : String) : Nil
  sleep 3.milliseconds
  lines = notes.blocks.of(id).map { |block| {block.stable_id.as(String?), block.text} }
  notes.set_body_lines(id, lines + [{nil.as(String?), line}])
end

private def bell_ask(notes : Burl::Notes, id : Int64, title : String) : Nil
  bell_append(notes, id, "")
  bell_append(notes, id, "## #{title} {single}")
  bell_append(notes, id, "")
  bell_append(notes, id, "- [ ] Yes")
  bell_append(notes, id, "- [ ] No")
end

private def bell_summary(db, notes, seen) : Burl::Bell::Summary
  Burl::Bell.summary(db.db, notes, seen)
end

describe "Burl::Bell.summary, changes tracking on" do
  # The AC's own sentence: an agent changes two notes and asks one
  # question, and the bell reads "2 | 1".
  it "counts notes changed since you looked and open questions: an agent changes two notes and asks one question" do
    bell_fixture do |db, notes, seen|
      first = notes.create(nil, "First", body: "alpha")
      second = notes.create(nil, "Second", body: "beta")
      notes.create(nil, "Third", body: "gamma")
      seen.enable!
      bell_summary(db, notes, seen).idle?.should be_true # the fixture starts idle

      bell_append(notes, first.id, "more")
      bell_ask(notes, second.id, "Ship it?")

      summary = bell_summary(db, notes, seen)
      summary.tracking.should be_true
      {summary.changed, summary.open}.should eq({2, 1})
      summary.idle?.should be_false
    end
  end

  it "counts open questions, not the notes that hold them, and not an answered one" do
    bell_fixture do |db, notes, seen|
      seen.enable!
      note = notes.create(nil, "Asks", body: "## One? {single}\n\n- [ ] a\n- [ ] b\n\n## Two? {single}\n\n- [ ] c\n- [ ] d\n\n## Done? {single}\n\n- [x] e\n- [ ] f")
      seen.mark!(note.id)
      summary = bell_summary(db, notes, seen)
      {summary.changed, summary.open}.should eq({0, 2})
      summary.idle?.should be_false # an open question keeps the bell from idle
    end
  end

  it "lists notes changed since you looked, newest first, with lines added, changed and removed" do
    bell_fixture do |db, notes, seen|
      older = notes.create(nil, "Older", body: "one\ntwo\nthree")
      newer = notes.create(nil, "Newer", body: "alpha")
      seen.enable!
      ids = notes.blocks.of(older.id).map(&.stable_id)
      sleep 3.milliseconds
      notes.set_body_lines(older.id, [{ids[0].as(String?), "ONE"}, {ids[1].as(String?), "two"}, {nil.as(String?), "four"}])
      bell_ask(notes, newer.id, "Ship it?")

      rows = bell_summary(db, notes, seen).updates
      rows.map(&.title).should eq ["Newer", "Older"]
      older_row = rows[1]
      {older_row.added, older_row.changed, older_row.removed}.should eq({0, 2, 0}) # "four" took "three"'s slot
      {rows[0].added, rows[0].open}.should eq({5, 1})
      older_row.open.should eq 0
    end
  end

  it "lists at most five notes, dropping the oldest" do
    bell_fixture do |db, notes, seen|
      made = (1..6).map { |i| notes.create(nil, "Note #{i}", body: "x") }
      seen.enable!
      made.each { |note| bell_append(notes, note.id, "more") }
      summary = bell_summary(db, notes, seen)
      summary.changed.should eq 6 # the count is every note; only the list stops at five
      summary.updates.map(&.title).should eq ["Note 6", "Note 5", "Note 4", "Note 3", "Note 2"]
    end
  end

  # REVIEW 1135 item 4: a note created since you looked is an update, every
  # line added.
  it "counts and lists a note created since you looked, every line added" do
    bell_fixture do |db, notes, seen|
      seen.enable!
      sleep 3.milliseconds
      notes.create(nil, "Brand new", body: "a\nb\nc")
      summary = bell_summary(db, notes, seen)
      summary.changed.should eq 1
      row = summary.updates.first
      {row.title, row.added, row.changed, row.removed}.should eq({"Brand new", 3, 0, 0})
    end
  end

  it "drops a note from the list once it is looked at" do
    bell_fixture do |db, notes, seen|
      note = notes.create(nil, "Doc", body: "alpha")
      seen.enable!
      bell_append(notes, note.id, "more")
      bell_summary(db, notes, seen).changed.should eq 1
      seen.mark!(note.id)
      bell_summary(db, notes, seen).idle?.should be_true
    end
  end
end

describe "Burl::Bell.summary, changes tracking off (REVIEW 1135 item 9b)" do
  it "counts only open questions and lists the notes holding them, newest asked first" do
    bell_fixture do |db, notes, seen|
      quiet = notes.create(nil, "Quiet", body: "nothing asked")
      early = notes.create(nil, "Early", body: "intro")
      late = notes.create(nil, "Late", body: "intro")
      bell_ask(notes, early.id, "First asked?")
      bell_ask(notes, late.id, "Asked later?")
      bell_append(notes, quiet.id, "edited, but tracking is off")

      summary = bell_summary(db, notes, seen)
      summary.tracking.should be_false
      {summary.changed, summary.open}.should eq({0, 2})
      summary.updates.should be_empty
      summary.asking.map { |row| {row.title, row.question, row.open} }
        .should eq [{"Late", "Asked later?", 1}, {"Early", "First asked?", 1}]
      summary.asking.all?(&.asked_ms).should be_true
    end
  end

  it "shows the newest open question of a note, and leaves out a note whose questions are all answered" do
    bell_fixture do |db, notes, seen|
      two = notes.create(nil, "Two open", body: "intro")
      bell_ask(notes, two.id, "Older one?")
      bell_ask(notes, two.id, "Newer one?")
      notes.create(nil, "Answered", body: "## Done? {single}\n\n- [x] Yes\n- [ ] No")
      rows = bell_summary(db, notes, seen).asking
      rows.map { |row| {row.title, row.question, row.open} }.should eq [{"Two open", "Newer one?", 2}]
    end
  end

  # BELLCARET: a row click finds the question by this id, so it must be the
  # NEWEST question's heading line -- the one the row names -- and not the
  # older one, nor a line beside it.
  it "carries the stable id of the heading line of the question the row names" do
    bell_fixture do |db, notes, seen|
      two = notes.create(nil, "Two open", body: "intro")
      bell_ask(notes, two.id, "Older one?")
      bell_ask(notes, two.id, "Newer one?")
      row = bell_summary(db, notes, seen).asking.first
      row.question.should eq "Newer one?"
      heading = notes.blocks.of(two.id).find! { |b| b.text == "## Newer one? {single}" }
      row.line_id.should eq heading.stable_id
    end
  end

  it "is idle with no open question" do
    bell_fixture do |db, notes, seen|
      notes.create(nil, "Doc", body: "alpha")
      bell_summary(db, notes, seen).idle?.should be_true
    end
  end
end

describe "Burl::Bell.asked_ms" do
  it "reads a UUIDv7's milliseconds, and nothing from an id that is not one" do
    Burl::Bell.asked_ms("0199a1b2c3d47e8f9a0b1c2d3e4f5a6b").should eq 0x0199a1b2c3d4_i64
    Burl::Bell.asked_ms("0199a1b2c3d44e8f9a0b1c2d3e4f5a6b").should be_nil # a v4
    Burl::Bell.asked_ms("short").should be_nil
  end
end

# The open questions are kept per note by its hash, because scanning all
# of burl.burl took about 300 ms at every refresh. The memo may only save
# work: its answer is `Search.run`'s `?open`, note for note.
describe "Burl::Bell#open_questions, kept by note hash" do
  it "scans every note once, then only a note whose hash moved, and follows an answer" do
    bell_fixture do |db, notes, seen|
      asks = notes.create(nil, "Asks", body: "## One? {single}\n\n- [ ] a\n- [ ] b")
      notes.create(nil, "Prose", body: "nothing asked")
      bell = Burl::Bell.new(db.db, notes)
      bell.open_questions.map { |(id, lines)| {id, lines.size} }.should eq [{asks.id, 1}]
      bell.scans.should eq 2
      bell.open_questions
      bell.scans.should eq 0 # nothing moved: nothing scanned
      notes.set_body(asks.id, "## One? {single}\n\n- [x] a\n- [ ] b")
      bell.open_questions.should be_empty # answered
      bell.scans.should eq 1
    end
  end

  it "answers what the search's ?open answers, and leaves archived notes out as it does" do
    bell_fixture do |db, notes, seen|
      live = notes.create(nil, "Live", body: "## Live? {single}\n\n- [ ] a\n- [ ] b\n\n## Also? {single}\n\n- [ ] c\n- [ ] d")
      gone = notes.create(nil, "Gone", body: "## Archived? {single}\n\n- [ ] a\n- [ ] b")
      notes.set_archived(gone.id, true)
      bell = Burl::Bell.new(db.db, notes)
      search = Burl::Search.run(notes, Burl::Search::Query.questions(Burl::Search::QuestionState::Open))
      expected = search.sections.map { |s| {s.note_id, s.hit_lines.map(&.number)} }
      expected.should eq [{live.id, [0, 5]}] # the fixture fired: the archived one is not in the search either
      bell.open_questions.should eq expected
    end
  end
end

# The first scan after a file opens is the expensive one (about 560 ms on
# burl.burl), so the app scans at most a budget of notes on the frame and
# the rest off it: `.scan_notes` on a connection of its own, then
# `#absorb` (plan 196's jobs).
describe "Burl::Bell#open_questions with a budget" do
  it "scans at most the budget, names the rest, and absorbs a scan made elsewhere" do
    bell_fixture do |db, notes, seen|
      made = (1..3).map { |i| notes.create(nil, "Asks #{i}", body: "## Q#{i}? {single}\n\n- [ ] a\n- [ ] b") }
      bell = Burl::Bell.new(db.db, notes)
      bell.open_questions(1).size.should eq 1
      {bell.scans, bell.unscanned.size}.should eq({1, 2})

      bell.absorb(Burl::Bell.scan_notes(db.db, bell.unscanned))
      bell.open_questions(1).map(&.[0]).should eq made.map(&.id)
      {bell.scans, bell.unscanned.size}.should eq({0, 0}) # nothing left to scan
    end
  end

  # An absorbed scan whose note has moved since is scanned again, so a
  # late answer never stands for text it did not read.
  it "scans again a note that moved after the scan it absorbed" do
    bell_fixture do |db, notes, seen|
      asks = notes.create(nil, "Asks", body: "## Q? {single}\n\n- [ ] a\n- [ ] b")
      bell = Burl::Bell.new(db.db, notes)
      bell.open_questions(0)
      scanned = Burl::Bell.scan_notes(db.db, bell.unscanned)
      notes.set_body(asks.id, "## Q? {single}\n\n- [x] a\n- [ ] b")
      bell.absorb(scanned)
      bell.open_questions.should be_empty
      bell.scans.should eq 1
    end
  end
end

# Paul, 2026-11-05 ("List the open questions"), then BELLTABS (2026-11-06,
# REVIEW 1165): the popup's Questions tab lists the notes holding open
# questions whatever changed, so the summary carries them with tracking on
# too -- with nothing changed, and with notes changed.
describe "Burl::Bell.summary, tracking on: the Questions tab's rows" do
  it "lists the notes holding open questions, before and after a note has changed" do
    bell_fixture do |db, notes, seen|
      asks = notes.create(nil, "Asks", body: "## Q? {single}\n\n- [ ] a\n- [ ] b")
      other = notes.create(nil, "Other", body: "x")
      seen.enable!
      summary = bell_summary(db, notes, seen)
      {summary.changed, summary.open}.should eq({0, 1})
      summary.asking.map(&.title).should eq ["Asks"]
      bell_append(notes, other.id, "more")
      changed = bell_summary(db, notes, seen)
      changed.updates.map(&.title).should eq ["Other"]
      changed.asking.map(&.title).should eq ["Asks"]
      changed.holding.should eq 1 # the Questions tab's "in 1 note"
    end
  end
end
