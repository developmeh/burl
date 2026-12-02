require "./spec_helper"
require "../src/burl_ui/search_results"
require "../src/burl_ui/search_drawer"

# Plan 369, slice 1: a question hit as a result row (frame Q2-r2), and
# the drawer's questions toggle.

private alias SQResults = Burl::UI::SearchResults
private alias SQQ = Burl::Search::Query
private alias SQKind = Burl::Search::Kind
private alias SQState = Burl::Search::QuestionState

# A UUIDv7-shaped line id for 2026-10-06 16:41:00 UTC.
private SQ_ASKED_MS = Time.utc(2026, 10, 6, 16, 41).to_unix_ms
private SQ_ASKED_ID = SQ_ASKED_MS.to_s(16).rjust(12, '0') + "7" + "0" * 19

private def sq_rows(body : String, query : SQQ, ids : Hash(Int32, String) = {} of Int32 => String, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "A nested note", format: "markdown", body: body)
    line_ids = Burl::Blocks.split(body).map_with_index { |_, i| ids[i]? || "" }
    document = Burl::Search.run(notes, query)
    yield SQResults.rows(document, asked: SQResults.asked_of(note.id, note.body, line_ids))
  end
end

describe "Burl::UI::SearchResults, question rows" do
  it "draws the title without its ## and marker, with the reading view's tag and when it was asked" do
    body = "## Ship it? {single}\n\n- [ ] Yes\n- [ ] Not yet"
    sq_rows(body, SQQ.questions, {0 => SQ_ASKED_ID}) do |rows|
      row = rows.find!(&.asked?)
      row.kind.should eq(SQResults::Kind::Hit)
      row.gutter.should eq("1:")
      row.text.should eq("Ship it?")
      asked = Burl::UI::BellFace.stamp(Time.unix_ms(SQ_ASKED_MS))
      row.tag.should eq("pick one - asked #{asked}")
      # The address keeps the raw line: it is what re-resolution finds.
      row.address.not_nil!.text.should eq("## Ship it? {single}")
    end
  end

  it "says answered or invalid between the kind word and the time (Paul, 2026-11-05)" do
    body = "## Which platforms? {multi}\n\n- [x] Linux\n- [ ] macOS\n\n## Both? {single}\n\n- [x] A\n- [x] B"
    sq_rows(body, SQQ.questions(SQState::Done), {0 => SQ_ASKED_ID, 5 => SQ_ASKED_ID}) do |rows|
      tags = rows.select(&.asked?).map(&.tag)
      tags.map(&.split(" - asked ").first).should eq(["pick any - answered", "pick one - invalid"])
    end
  end

  # Plan 1303, slice 1. The plain question beside it is the control: its
  # tag carries no state word.
  it "says stale between the kind word and the time, on a stale question only" do
    body = "## Ship it? {single stale}\n\n- [ ] Yes\n- [ ] No\n\n## Which? {multi}\n\n- [ ] A\n- [ ] B"
    sq_rows(body, SQQ.questions, {0 => SQ_ASKED_ID, 5 => SQ_ASKED_ID}) do |rows|
      asked = rows.select(&.asked?)
      asked.map(&.tag.split(" - asked ").first).should eq(["pick one - stale", "pick any"])
      asked.map(&.text).should eq(["Ship it?", "Which?"])
    end
    stale = BurlMd.questions(body).first
    Burl::UI::QuestionTag.text(stale).should eq("pick one - stale")
    Burl::UI::QuestionTag.longest(stale).should eq("pick one - answered")
  end

  # Plan 369's backlog: the asked time takes the bell's one form,
  # `BellFace.stamp`, rather than the short "10-06 16:41" it printed first.
  it "prints when it was asked in the bell's full form, from the line id" do
    sq_rows("## Ship it? {single}\n\n- [ ] Yes\n- [ ] No", SQQ.questions, {0 => SQ_ASKED_ID}) do |rows|
      stamp = Burl::UI::BellFace.stamp(Time.unix_ms(SQ_ASKED_MS))
      rows.find!(&.asked?).tag.should eq("pick one - asked #{stamp}")
    end
    Burl::UI::QuestionTag.asked_label(SQ_ASKED_ID).should match(/\A06Oct2026 \d\d:41 \S+\z/)
  end

  it "says nothing about when for a line id that is not a UUIDv7" do
    sq_rows("## Ship it? {single}\n\n- [ ] Yes\n- [ ] No", SQQ.questions, {0 => "0" * 32}) do |rows|
      rows.find!(&.asked?).tag.should eq("pick one")
    end
    Burl::UI::QuestionTag.asked_label("0" * 32).should be_nil
  end

  it "moves a match's box onto the title, and drops one on the marker" do
    sq_rows("## Ship it? {single}\n\n- [ ] Yes", SQQ.new(text: "ship", kinds: [SQKind::Questions])) do |rows|
      row = rows.find!(&.asked?)
      row.spans.map { |s| row.text[s.to_range] }.should eq(["Ship"])
    end
  end

  it "leaves a task hit on the same note as an ordinary row" do
    body = "## Ship it? {single}\n\n- [ ] Yes\n\n- [ ] ship the build"
    sq_rows(body, SQQ.new(text: "ship", kinds: SQQ::ALL_KINDS)) do |rows|
      hits = rows.select(&.kind.hit?)
      hits.map(&.asked?).should eq([true, false])
      hits.last.text.should eq("- [ ] ship the build")
    end
  end
end

describe "Burl::UI::SearchDrawer, the questions toggle" do
  it "is labelled questions, after tags" do
    Burl::UI::SearchDrawer::TOGGLE_KINDS.map { |k| Burl::UI::SearchDrawer.kind_label(k) }
      .should eq(["titles", "body", "tasks", "tags", "questions"])
  end

  it "takes ?open with it when switched off, and keeps other chips" do
    prio = Burl::Search::Priority.new(letter: 'A')
    open = Burl::Search::Question.new(state: SQState::Open)
    q = SQQ.new(kinds: [SQKind::Body, SQKind::Questions], tags: [open, prio] of Burl::Search::Term)
    off = Burl::UI::SearchDrawer.toggle_kind(q, SQKind::Questions)
    off.kinds.should eq([SQKind::Body])
    off.terms.should eq([prio] of Burl::Search::Term)
  end
end
