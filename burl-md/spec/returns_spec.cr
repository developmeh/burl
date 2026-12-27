require "./spec_helper"

# Tables, boards and headings read by their own count of lines after a
# carriage return inside a line, and each line is the body's own.

private ABOVE = "alpha\rbeta"

describe "after a carriage return inside a line" do
  it "names a table's lines" do
    table = BurlMd.tables(body(ABOVE, "", "| a |", "| - |", "| 1 |")).first
    {table.line, table.rows.map(&.line)}.should eq({2, [4]})
  end

  it "names a card's line" do
    board = BurlMd.boards(body(ABOVE, "", "## B {board: A}", "- [ ] x col:A")).first
    {board.line, board.columns.first.cards.map(&.line)}.should eq({2, [3]})
  end

  it "names a named table's lines" do
    found = BurlMd::Boards.named_tables(body(ABOVE, "", "## Seeds", "", "| a |", "| - |", "| 1 |")).first
    {found.line, found.table.try(&.line)}.should eq({2, 4})
  end

  it "names an outline's heading line" do
    heading = BurlMd.outline(body(ABOVE, "", "## Plan", "text")).find(&.text.==("Plan"))
    heading.try(&.line).should eq(2)
  end
end
