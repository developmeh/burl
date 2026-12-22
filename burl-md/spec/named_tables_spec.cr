require "./spec_helper"

# Plan 430, RL9 (Paul, 2026-12-10, REVIEW 2479 item 2: the name is the
# heading's text; 2026-12-21, REVIEW 2867 Q6: the heading carries no mark):
# a heading names the first table in its section, which runs to the next
# heading of its level or higher. Each example says what was predicted.

private CALLS = body(
  "| Above |",
  "|---|",
  "| any heading |",
  "",
  "## This week",
  "| Task | Date |",
  "|---|---|",
  "| Call the plumber @calls | 2026-12-09 |",
  "",
  "## Filed calls",
  "Calls already filed.",
  "",
  "| Task | Date |",
  "|---|---|",
  "| Call the bank @calls | 2026-12-08 |",
  "",
  "### Older",
  "| Task | Date |",
  "|---|---|",
  "| Call the school | 2026-11-30 |",
  "",
  "## Empty",
  "Nothing yet.",
  "",
  "## Elsewhere",
  "### Lower",
  "| A |",
  "|---|",
  "| 1 |",
)

private def named(*lines : String) : Array({String, Int32?})
  BurlMd.named_tables(body(*lines)).map { |t| {t.name, t.table.try(&.line)} }
end

describe "BurlMd.named_tables (plan 430, RL9)" do
  # Predicted: every heading, at its own line, with the line of the first
  # table in its section. Filed calls has the table under its prose and not
  # Older's; Empty has none; Elsewhere has the one under its lower heading;
  # the table above any heading is nobody's.
  it "reads each heading with the first table of its section" do
    BurlMd.named_tables(CALLS).map { |t| {t.name, t.line, t.table.try(&.line)} }.should eq [
      {"This week", 4, 5}, {"Filed calls", 9, 12}, {"Older", 16, 17}, {"Empty", 21, nil}, {"Elsewhere", 24, 26}, {"Lower", 25, 26},
    ]
    BurlMd.named_tables(CALLS)[1].table.not_nil!.rows.first.cell(0).should eq "Call the bank @calls"
  end

  # Predicted: a heading of the same level or a higher one ends a section,
  # one with no words too, which itself names nothing.
  it "ends a section at a heading with no words" do
    named("## Costs", "Soon.", "", "##", "", "| A |", "|---|").should eq [{"Costs", nil}]
  end

  # Predicted: a mark burl reads at a heading's end is no part of its name,
  # and other braces are.
  it "leaves a board's, a lane's and a question's mark out of the name" do
    named("## Work {board: Todo, Done}", "## Todo {swimlane}", "## Which one? {single}", "## Closed? {multi stale}", "## Costs {table}", "## A `b` c")
      .map(&.[0]).should eq ["Work", "Todo", "Which one?", "Closed?", "Costs {table}", "A b c"]
  end

  # Predicted: only a top-level heading names a table, as only a top-level
  # table is read.
  it "reads no heading inside a list or a quote" do
    named("- ## Filed", "", "> ## Quoted", "", "| A |", "|---|").should be_empty
  end
end
