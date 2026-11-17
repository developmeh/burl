require "./spec_helper"
require "../src/burl"

# Plan 1303, slice 1: a question closed as stale is read as stale by the
# search, its completion, a saved view, the task list and the bell.
#
# `?open`, `?done` and `?stale` are three disjoint sets (Paul,
# 2026-11-16). The questions kind with no chip lists all three (Paul,
# REVIEW 1306 item 4), and a negated chip is literal, so `-?done` lists
# open and stale questions (coordinator, 2026-11-16).
#
# The fixture holds one question in each state, so every example that
# asks for one state has two others to wrongly include.

private alias Search = Burl::Search
private alias Q = Burl::Search::Query
private alias Kind = Burl::Search::Kind
private alias SV = Burl::SmartView
private alias QState = Burl::Search::QuestionState
private alias Vocabulary = Burl::Search::Vocabulary

private STALE_TITLE = "Asks"
private STALE_BODY  = <<-BODY
  ## Still open? {single}

  - [ ] Yes
  - [ ] No

  ## Already answered? {single}

  - [x] Yes
  - [ ] No

  ## Rename the tag row? {single stale}

  - [ ] Yes
  - [ ] No

  ## Closed with a tick? {multi stale}

  - [x] Linux
  - [ ] macOS
  BODY

# The heading lines of STALE_BODY, by what each reads as.
private OPEN_LINE     =  0
private ANSWERED_LINE =  5
private STALE_LINE    = 10
private TICKED_LINE   = 15

private def chip(state : QState, exclude = false) : Burl::Search::Question
  Burl::Search::Question.new(state: state, exclude: exclude)
end

private def with_stale(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, STALE_TITLE, format: "markdown", body: STALE_BODY)
    yield notes, note, db
  end
end

private def hit_numbers(notes : Burl::Notes, query : Q) : Array(Int32)
  Search.run(notes, query).sections.flat_map(&.hit_lines).map(&.number)
end

describe "a stale question in the search (plan 1303)" do
  it "lists it under ?stale and under neither ?open nor ?done" do
    with_stale do |notes, _, _|
      hit_numbers(notes, Q.questions(QState::Stale)).should eq([STALE_LINE])
      hit_numbers(notes, Q.questions(QState::Open)).should eq([OPEN_LINE])
      hit_numbers(notes, Q.questions(QState::Done)).should eq([ANSWERED_LINE, TICKED_LINE])
    end
  end

  it "puts every question in exactly one of the three states" do
    with_stale do |notes, _, _|
      every = hit_numbers(notes, Q.questions)
      each = QState.values.flat_map { |state| hit_numbers(notes, Q.questions(state)) }
      each.sort.should eq(every.sort)
      each.uniq.size.should eq(each.size)
    end
  end

  it "lists all three states under the questions kind with no chip" do
    with_stale do |notes, _, _|
      hit_numbers(notes, Q.questions).should eq([OPEN_LINE, ANSWERED_LINE, STALE_LINE, TICKED_LINE])
    end
  end

  it "finds it by its title with the questions kind on and no chip, and never by the word stale" do
    with_stale do |notes, _, _|
      hit_numbers(notes, Q.new(text: "rename", kinds: [Kind::Questions])).should eq([STALE_LINE])
      hit_numbers(notes, Q.new(text: "stale", kinds: [Kind::Questions])).should be_empty
    end
  end

  it "reads a negated chip literally: -?done lists open and stale" do
    with_stale do |notes, _, _|
      not_done = Q.new(kinds: [Kind::Questions], tags: [chip(QState::Done, exclude: true)] of Burl::Search::Term)
      hit_numbers(notes, not_done).should eq([OPEN_LINE, STALE_LINE])
      not_stale = Q.new(kinds: [Kind::Questions], tags: [chip(QState::Stale, exclude: true)] of Burl::Search::Term)
      hit_numbers(notes, not_stale).should eq([OPEN_LINE, ANSWERED_LINE, TICKED_LINE])
    end
  end

  it "moves a question between ?open and ?stale as the word is typed and deleted" do
    with_stale do |notes, note, _|
      notes.set_body(note.id, note.body.sub("## Still open? {single}", "## Still open? {single stale}"))
      hit_numbers(notes, Q.questions(QState::Open)).should be_empty
      hit_numbers(notes, Q.questions(QState::Stale)).should eq([OPEN_LINE, STALE_LINE])

      notes.set_body(note.id, note.body)
      hit_numbers(notes, Q.questions(QState::Open)).should eq([OPEN_LINE])
    end
  end

  it "moves a stale question to ?done when one of its boxes is ticked" do
    with_stale do |notes, note, _|
      ticked = note.body.sub("{single stale}\n\n- [ ] Yes", "{single stale}\n\n- [x] Yes")
      ticked.should_not eq(note.body)
      notes.set_body(note.id, ticked)
      hit_numbers(notes, Q.questions(QState::Stale)).should be_empty
      hit_numbers(notes, Q.questions(QState::Done)).should eq([ANSWERED_LINE, STALE_LINE, TICKED_LINE])
    end
  end

  it "says ?stale in the header, the chip's label and the default title" do
    with_stale do |notes, _, _|
      Search.run(notes, Q.questions(QState::Stale)).header.should eq("Searching 1 note for ?stale")
    end
    chip(QState::Stale).label.should eq("?stale")
    chip(QState::Open).label.should eq("?open")
    chip(QState::Done).label.should eq("?done")
  end
end

describe "a stale question in a saved view (plan 1303)" do
  it "writes question:?stale and reads it back" do
    q = Q.questions(QState::Stale)
    SV.serialize(q).should eq(["kind:questions", "question:?stale"])
    parsed = SV.parse(SV.serialize(q).join('\n'))
    parsed.query.should eq(q)
    parsed.refused.should be_empty
  end

  it "reads ?stale and -?stale as tokens, and still refuses other ? words" do
    SV.term_of("?stale").should eq(chip(QState::Stale))
    SV.term_of("-?stale").should eq(chip(QState::Stale, exclude: true))
    SV.term_of("?Stale").should be_nil
    SV.term_of("?closed").should be_nil
  end
end

describe "a stale question in the completion (plan 1303)" do
  it "counts the three states apart, and their counts add up to the questions" do
    with_stale do |_, _, db|
      entries = Vocabulary.of(db.db).select(&.family.question?)
      entries.map { |e| {e.label, e.count} }.sort.should eq([{"?done", 2}, {"?open", 1}, {"?stale", 1}])
      entries.sum(&.count).should eq(4)
      stale = entries.find!(&.name.==("stale"))
      stale.term.should eq(chip(QState::Stale))
      Vocabulary.matching(Vocabulary.of(db.db), "?s").map(&.label).should eq(["?stale"])
    end
  end

  it "offers no ?stale when no question is stale" do
    with_test_db do |db|
      Burl::Notes.new(db.db).create(nil, "Asks", format: "markdown", body: "## Open? {single}\n\n- [ ] a\n- [ ] b")
      Vocabulary.of(db.db).select(&.family.question?).map(&.label).should eq(["?open"])
    end
  end
end

describe "a stale question as a task (plan 1303)" do
  it "is done, labelled stale, and its options are still not tasks" do
    tasks = Burl::Tasks.of_body(7_i64, STALE_TITLE, STALE_BODY, "markdown")
    tasks.map(&.line).should eq([OPEN_LINE, ANSWERED_LINE, STALE_LINE, TICKED_LINE])
    tasks.map(&.done).should eq([false, true, true, true])
    stale = tasks[2]
    stale.question.not_nil!.question.state.should eq(BurlMd::State::Stale)
    stale.text.should eq("Rename the tag row?")
    stale.raw.should eq("## Rename the tag row? {single stale}")
    JSON.parse(stale.to_json)["question"]["state"].should eq("stale")
  end
end

describe "a stale question and the bell (plan 1303)" do
  it "is not counted, and its note is not listed for it" do
    with_stale do |notes, note, db|
      seen = Burl::Seen.new(db.db, notes, "device-a")
      summary = Burl::Bell.summary(db.db, notes, seen)
      summary.open.should eq(1)
      summary.asking.map { |row| {row.title, row.question, row.open} }.should eq([{STALE_TITLE, "Still open?", 1}])

      notes.set_body(note.id, note.body.sub("## Still open? {single}", "## Still open? {single stale}"))
      after = Burl::Bell.summary(db.db, notes, seen)
      after.open.should eq(0)
      after.asking.should be_empty
      after.idle?.should be_true
    end
  end
end
