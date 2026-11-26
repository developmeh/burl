require "./spec_helper"

# Plan 1009's TABLE-DRAG, column half: the edits that move one column of a
# table to another place, a cell moved on every line of the table. Each
# edit is a line the table already has, so each line keeps its identity.
# A table where moving a column could put a cell under the wrong name is
# refused, writing nothing (the residuals of TABLE-REMAP, plan 1009 slice
# 12): a move never guesses.

private def one_table(body : String) : BurlMd::Table
  tables = BurlMd.tables(body)
  tables.size.should eq 1
  tables.first
end

private TRACKER = body(
  "Some prose first.",
  "",
  "| Version | Status | Owner |",
  "| :--- | :---: | ---: |",
  "| v1.69.0 | open | burl-fb |",
  "| v1.68.1 | done | Paul |",
  "",
  "After the table.")

private def applied(text : String, edits : Array(BurlMd::Edit)) : String
  lines = text.split('\n')
  edits.each do |edit|
    lines[edit.line].should eq edit.before
    lines[edit.line] = edit.after
  end
  lines.join('\n')
end

describe "BurlMd.move_column" do
  it "moves a column to the left on every line, the delimiter row's alignment with it" do
    table = one_table(TRACKER)
    edits = BurlMd.move_column(TRACKER, table, 2, 0)
    edits.map(&.line).should eq [2, 3, 4, 5]
    applied(TRACKER, edits).should eq body(
      "Some prose first.",
      "",
      "| Owner | Version | Status |",
      "| ---: | :--- | :---: |",
      "| burl-fb | v1.69.0 | open |",
      "| Paul | v1.68.1 | done |",
      "",
      "After the table.")
  end

  it "moves a column to the right: the slot is the column it lands before" do
    table = one_table(TRACKER)
    edits = BurlMd.move_column(TRACKER, table, 0, 2)
    applied(TRACKER, edits).split('\n')[2].should eq "| Status | Version | Owner |"
    edits = BurlMd.move_column(TRACKER, table, 0, 3)
    applied(TRACKER, edits).split('\n')[2].should eq "| Status | Owner | Version |"
  end

  it "writes nothing for a move that leaves the column where it is" do
    table = one_table(TRACKER)
    BurlMd.move_column(TRACKER, table, 1, 1).should be_empty
    BurlMd.move_column(TRACKER, table, 1, 2).should be_empty
  end

  it "leaves every character outside the moved cells alone: only lines of the table change" do
    table = one_table(TRACKER)
    after = applied(TRACKER, BurlMd.move_column(TRACKER, table, 1, 0))
    before_lines = TRACKER.split('\n')
    after.split('\n').each_with_index do |line, i|
      line.should eq before_lines[i] unless (2..5).includes?(i)
    end
  end

  it "keeps the pipes and spacing a row was written with" do
    text = body("|a|  b  |c|", "|-|-|-|", "|1|  2  |3|")
    table = one_table(text)
    applied(text, BurlMd.move_column(text, table, 2, 0)).should eq body("|c|a|  b  |", "|-|-|-|", "|3|1|  2  |")
  end

  it "is refused for a column that is not there or a slot past the end" do
    table = one_table(TRACKER)
    expect_raises(BurlMd::Error) { BurlMd.move_column(TRACKER, table, 3, 0) }
    expect_raises(BurlMd::Error) { BurlMd.move_column(TRACKER, table, -1, 0) }
    expect_raises(BurlMd::Error) { BurlMd.move_column(TRACKER, table, 0, 4) }
    expect_raises(BurlMd::Error) { BurlMd.move_column(TRACKER, table, 0, -1) }
  end

  it "is refused for two columns with one name, where a name cannot say which cell goes where" do
    text = body("| A | B | A |", "| - | - | - |", "| 1 | 2 | 3 |")
    expect_raises(BurlMd::Error, /same name/) { BurlMd.move_column(text, one_table(text), 2, 0) }
  end

  it "is refused when a row has a different number of cells from the header" do
    text = body("| A | B | C |", "| - | - | - |", "| 1 | 2 |", "| 1 | 2 | 3 |")
    expect_raises(BurlMd::Error, /cells/) { BurlMd.move_column(text, one_table(text), 2, 0) }
    long = body("| A | B |", "| - | - |", "| 1 | 2 | 3 |")
    expect_raises(BurlMd::Error, /cells/) { BurlMd.move_column(long, one_table(long), 1, 0) }
  end

  it "moves the cells of a line with no closing pipe, and each cell still reads as it did" do
    text = body("| A | B | C", "| - | - | -", "| 1 | 2 | 3")
    after = applied(text, BurlMd.move_column(text, one_table(text), 2, 0))
    moved = one_table(after)
    moved.header.should eq ["C", "A", "B"]
    moved.rows.first.cells.should eq ["3", "1", "2"]
  end

  it "is refused for a last cell ending in a backslash, which would escape the pipe after it" do
    text = body("| A | B\\", "| - | -", "| 1 | 2\\")
    expect_raises(BurlMd::Error) { BurlMd.move_column(text, one_table(text), 1, 0) }
  end

  it "is refused when a line has changed since the table was read" do
    table = one_table(TRACKER)
    changed = TRACKER.sub("burl-fb", "someone")
    expect_raises(BurlMd::Stale) { BurlMd.move_column(changed, table, 2, 0) }
  end

  it "keeps a cell with an escaped pipe in one piece" do
    text = body("| A | B |", "| - | - |", %q(| a\|b | c |))
    applied(text, BurlMd.move_column(text, one_table(text), 0, 2)).split('\n')[2].should eq %q(| c | a\|b |)
  end

  it "reads back as the same table in the new order, rows keyed by name" do
    table = one_table(TRACKER)
    after = applied(TRACKER, BurlMd.move_column(TRACKER, table, 2, 0))
    moved = one_table(after)
    moved.header.should eq ["Owner", "Version", "Status"]
    moved.rows.map(&.cell("Owner")).should eq ["burl-fb", "Paul"]
    moved.alignments.should eq [BurlMd::Alignment::Right, BurlMd::Alignment::Left, BurlMd::Alignment::Center]
  end
end
