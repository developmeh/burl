require "./spec_helper"
require "../src/burl_ui/name_card"

# Plan 430, slice NAMES (note 2884): the words of the card a name shows
# (frames names-03 to names-08). The card is made from the name's place
# and what the pass knows of it, with no window and no notebook.
private alias Card = Burl::UI::NameCard
private alias Known = BurlRecipe::Run::Known

private def place(name : String, kind : BurlRecipe::Kind, bound : Int32, slot = false, verb = false) : BurlRecipe::Names::Place
  BurlRecipe::Names::Place.new(name: name, line: 9, start: 2, stop: 6, kind: kind, bound: bound, block: 1, binds: false, slot: slot, verb: verb)
end

private def tasks(*lines : String) : BurlRecipe::Tasks
  BurlRecipe::Tasks.new(lines.to_a.compact_map { |raw| BurlRecipe::TaskSets.task(1_i64, raw) })
end

private STEP = %(Tasks of [[Inbox]] with status "open")

private def card(place : BurlRecipe::Names::Place, known : Known?, from = Card::From.preview("14:32"), marked : Int32? = nil, failed = false,
                 paused = false, read = false) : Card
  Card.of(place, known, from, step: STEP, marked: marked, failed: failed, paused: paused, read: read)
end

# What the pass knows of a name that holds one item. The pass reads the
# fields from the notebook; here there is none, so a note's title is empty.
private def one_known(name : String, line : Int32, value : BurlRecipe::Run::Value) : Known
  Known.new(name, line, value, fields: Known.fields_of(value))
end

private LATE = place("late", BurlRecipe::Kind::Tasks, 3)

describe Burl::UI::NameCard do
  # Frame names-03.
  it "shows a list as its count, its line and its first items" do
    c = card(LATE, Known.new("late", 3, tasks("Buy stamps +home due:2026-08-18", "Call the plumber due:2026-08-19", "Read a book")))
    c.name.should eq "late"
    c.detail.should eq "3 tasks, set on line 3"
    c.rows.should eq [["1", "Buy stamps", "due 2026-08-18"], ["2", "Call the plumber", "due 2026-08-19"], ["3", "Read a book", ""]]
    c.footer.should eq ["from the preview, 14:32"]
  end

  it "says how many items it leaves out" do
    c = card(LATE, Known.new("late", 3, tasks("a", "b", "c", "d", "e")))
    c.detail.should eq "5 tasks, set on line 3"
    c.rows.map(&.[1]).should eq ["a", "b", "c", "and 2 more"]
  end

  # Frame names-04, as burl-coordinator changed it: one of `project` and
  # `projects`, never both, and the empty fields said to be empty.
  it "shows one task's fields, each once" do
    one = tasks("Call the plumber +home @phone due:2026-08-19").items.first
    c = card(place("next", BurlRecipe::Kind::Task, 7), one_known("next", 7, one))
    c.detail.should eq "a task, set on line 7"
    c.rows.map(&.first).should eq %w[text words project context due priority status created completed note]
    c.rows.find!(&.first.== "due")[1].should eq "2026-08-19"
    c.rows.find!(&.first.== "priority")[1].should eq "empty"
  end

  it "names the plural field when a task has several" do
    one = tasks("Fix the tap +home +repair").items.first
    fields = card(place("next", BurlRecipe::Kind::Task, 7), one_known("next", 7, one)).rows
    fields.find!(&.first.== "projects")[1].should eq "home, repair"
    fields.map(&.first).should_not contain "project"
    fields.find!(&.first.== "context")[1].should eq "empty"
  end

  # The names come from the one declared list, so a field added there
  # shows here.
  it "takes its field names from the declared list" do
    names = card(place("next", BurlRecipe::Kind::Task, 7), one_known("next", 7, tasks("a").items.first)).rows.map(&.first)
    (BurlRecipe::Fields::OF[BurlRecipe::Kind::Task].keys - names).should eq %w[projects contexts]
  end

  it "shows a row by its columns" do
    row = BurlRecipe::Row.new({"Who" => "Ana", "Due date" => ""})
    c = card(place("call", BurlRecipe::Kind::Row, 4), one_known("call", 4, row))
    c.rows.should eq [["Who", "Ana"], ["Due date", "empty"]]
  end

  # A note's fields come with its value, since only the notebook has them.
  it "shows a note by its fields and text by its words" do
    box = Known.new("box", 2, 1_i64, fields: [{"title", "Inbox"}, {"icon", ""}])
    card(place("box", BurlRecipe::Kind::Note, 2), box).rows.should eq [["title", "Inbox"], ["icon", "empty"]]
    c = card(place("n", BurlRecipe::Kind::Text, 4), Known.new("n", 4, "3"))
    {c.detail, c.rows}.should eq({"text, set on line 4", [["3"]]})
  end

  it "shows the first line of a text of several" do
    code = BurlRecipe::CodeItem.new(1_i64, "id", "sql", "select 1\nfrom t")
    rows = card(place("q", BurlRecipe::Kind::Code, 4), one_known("q", 4, code)).rows
    rows.first(2).should eq [["language", "sql"], ["text", "select 1 ..."]]
  end

  # Frame names-05.
  it "says when a name is not known yet, with no time under it" do
    c = card(place("page", BurlRecipe::Kind::Note, 5), Known.new("page", 5, waits_on: 5))
    c.detail.should eq "a note, set on line 5"
    c.rows.should eq [["known once line 5 has run"]]
    c.footer.should be_empty
  end

  # Frame names-06.
  it "says an empty list is empty, and the step that found nothing" do
    c = card(LATE, Known.new("late", 3, BurlRecipe::Tasks.new([] of BurlRecipe::Task)))
    c.detail.should eq "no tasks, set on line 3"
    c.rows.should eq [["line 3 found nothing:"], [STEP]]
  end

  it "says why a step would fail" do
    card(LATE, Known.new("late", 3, reason: "would fail: Team has no table")).rows.should eq [["would fail: Team has no table"]]
  end

  # burl-coordinator, 2026-12-21: date words are names, with the day.
  it "gives a date word's day" do
    c = card(place("today", BurlRecipe::Kind::Date, 0), Known.new("today", 0, "2026-08-23"))
    {c.detail, c.rows}.should eq({"a date word", [["2026-08-23"]]})
  end

  it "says who gives a verb's slot its value" do
    c = card(place("x", BurlRecipe::Kind::Note, 1, slot: true), nil)
    {c.detail, c.rows}.should eq({"a note, a slot of this verb", [["given by the step that calls it"]]})
    c.footer.should be_empty
  end

  # `{name}` in a step given a table is that column of each row, so it has
  # no one value and no step sets it.
  it "says a column is filled in from each row" do
    column = BurlRecipe::Names::Place.new("due", 3, 7, 12, BurlRecipe::Kind::Text, 4, 1, column: true)
    c = card(column, nil)
    {c.detail, c.rows, c.footer}.should eq({"a column, named on line 4", [["filled in from each row"]], [] of String})
  end

  # No value yet: the pass has not landed, or it stopped at a marked line
  # above the step that sets the name.
  it "says why there is no value" do
    card(LATE, nil).rows.should eq [["counting..."]]
    c = card(LATE, nil, marked: 2)
    {c.rows, c.footer}.should eq({[["not read: line 2 has a problem"]], [] of String})
  end

  # burl-coordinator, 2026-12-21: a pass that fails must not leave the card
  # counting forever. What it did read is still shown, and a slot has no
  # value of its own to fail.
  it "says the preview could not run, in the place of the value" do
    c = card(LATE, nil, failed: true)
    {c.detail, c.rows, c.footer}.should eq({"tasks, set on line 3", [["the preview could not run"]], [] of String})
    card(place("today", BurlRecipe::Kind::Date, 0), nil, failed: true).rows.should eq [["the preview could not run"]]
    card(place("x", BurlRecipe::Kind::Note, 1, slot: true), nil, failed: true).rows.should eq [["given by the step that calls it"]]
  end

  # BUG NAMECARD-VERB (note 3171). No pass goes into a verb, so a name set
  # in one has no value whatever the pass has done.
  it "says a verb's own name is known when a step calls the verb" do
    c = card(place("kids", BurlRecipe::Kind::Notes, 9, verb: true), nil, read: true)
    {c.detail, c.rows, c.footer}.should eq({"notes, set on line 9", [["known when a step calls this verb"]], [] of String})
    card(place("x", BurlRecipe::Kind::Note, 1, slot: true, verb: true), nil).rows.should eq [["given by the step that calls it"]]
    card(place("today", BurlRecipe::Kind::Date, 0, verb: true), Known.new("today", 0, "2026-08-23")).rows.should eq [["2026-08-23"]]
  end

  # `counting...` is for a pass that is due or running, and no other way to
  # have no value.
  it "says why when no pass is coming" do
    card(LATE, nil, paused: true).rows.should eq [["not read while a run is paused"]]
    card(LATE, nil, read: true).rows.should eq [["the preview did not read it"]]
    card(LATE, nil, paused: true, read: true).rows.should eq [["the preview did not read it"]]
    card(LATE, nil, marked: 2, paused: true).rows.should eq [["not read: line 2 has a problem"]]
    card(place("today", BurlRecipe::Kind::Date, 0), nil, paused: true).rows.should eq [["not read while a run is paused"]]
  end

  # Frame names-08, and after a run.
  it "says where the value is from" do
    known = Known.new("late", 3, tasks("a"))
    card(LATE, known, Card::From.before_change).footer.should eq ["from before your last change"]
    card(LATE, known, Card::From.run).footer.should eq ["from this run"]
  end
end
