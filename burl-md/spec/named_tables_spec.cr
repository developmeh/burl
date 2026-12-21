require "./spec_helper"

# Plan 430, RL9a (Paul, 2026-12-10, REVIEW 2479 item 2: the name is the
# heading's text; 2026-12-21, REVIEW 2792 Q2): a heading ending in
# `{table}` names the first table in its section, which runs to the next
# heading of its level or higher. Each example says what was predicted.

private CALLS = body(
  "## This week",
  "| Task | Date |",
  "|---|---|",
  "| Call the plumber @calls | 2026-12-09 |",
  "",
  "## Filed calls {table}",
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
  "## Empty {table}",
  "Nothing yet.",
  "",
  "## Elsewhere",
  "| A |",
  "|---|",
  "| 1 |",
)

describe "BurlMd.named_tables (plan 430, RL9a)" do
  # Predicted: two marked headings, named by their text without the
  # marker, case kept, each at its own line.
  it "reads each {table} heading's name and line" do
    BurlMd.named_tables(CALLS).map { |t| {t.name, t.line} }.should eq [{"Filed calls", 5}, {"Empty", 17}]
  end

  # Predicted: Filed calls' section runs past its lower heading, Older,
  # to the next level-2 heading; its first table is the one under its
  # prose, and it holds two.
  it "names the first table in the section, and counts them" do
    filed = BurlMd.named_tables(CALLS).first
    filed.table.not_nil!.line.should eq 8
    filed.table.not_nil!.rows.first.cell(0).should eq "Call the bank @calls"
    filed.count.should eq 2
  end

  # Predicted: a marked heading whose section holds no table names none.
  it "names no table under a heading whose section has none" do
    empty = BurlMd.named_tables(CALLS).last
    empty.table.should be_nil
    empty.count.should eq 0
  end

  # Predicted: {table} that is not at the end of the heading, a heading
  # inside a list, and an escaped marker are no markers.
  it "reads only a {table} that ends a top-level heading" do
    BurlMd.named_tables(body("## {table} Filed", "| A |", "|---|")).should be_empty
    BurlMd.named_tables(body("- ## Filed {table}", "", "| A |", "|---|")).should be_empty
    BurlMd.named_tables(body("## Filed \\{table}", "| A |", "|---|")).should be_empty
  end
end
