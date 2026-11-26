require "./spec_helper"

# Plan 1009's TABLE-COLUMNS: the edits that add a column at a table's
# right end and remove one, a cell on every line of the table. Each edit
# is a line the table already has, so each line keeps its identity.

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

describe "BurlMd::TableSource.insert_cell" do
  it "puts a cell at an index and moves the rest right, keeping their spacing" do
    BurlMd::TableSource.insert_cell("|a|  b  |c|", 1, "x").should eq "|a| x |  b  |c|"
  end

  it "adds one at the end of a line that closes with a pipe" do
    BurlMd::TableSource.insert_cell("| a | b |", 2, "x").should eq "| a | b | x |"
  end

  it "is nil for a line with no closing pipe, an index past the end and a line with no cells" do
    BurlMd::TableSource.insert_cell("| a | b", 2, "x").should be_nil
    BurlMd::TableSource.insert_cell("| a | b |", 3, "x").should be_nil
    BurlMd::TableSource.insert_cell("plain", 0, "x").should be_nil
  end
end

describe "BurlMd::TableSource.remove_cell" do
  it "takes one cell out with its spacing and leaves the others as they were" do
    BurlMd::TableSource.remove_cell("|a|  b  | c |", 1).should eq "|a| c |"
    BurlMd::TableSource.remove_cell("  | a | b | c |\r", 2).should eq "  | a | b |\r"
  end

  it "reads an escaped pipe as part of its cell" do
    BurlMd::TableSource.remove_cell(%q(| a\|b | c |), 0).should eq "| c |"
  end

  it "is nil for a cell the line does not have, for its only cell, and when no pipe would be left" do
    BurlMd::TableSource.remove_cell("| a | b |", 2).should be_nil
    BurlMd::TableSource.remove_cell("| a | b |", -1).should be_nil
    BurlMd::TableSource.remove_cell("| a |", 0).should be_nil
    BurlMd::TableSource.remove_cell("a | b", 1).should be_nil
  end
end

describe "BurlMd.add_column" do
  it "adds one cell to every line of the table and to nothing else" do
    table = one_table(TRACKER)
    edits = BurlMd.add_column(TRACKER, table, "Due")
    edits.map(&.line).should eq [2, 3, 4, 5]
    applied(TRACKER, edits).should eq body(
      "Some prose first.",
      "",
      "| Version | Status | Owner | Due |",
      "| :--- | :---: | ---: | --- |",
      "| v1.69.0 | open | burl-fb |  |",
      "| v1.68.1 | done | Paul |  |",
      "",
      "After the table.")
  end

  it "reads back as a table with one more column, named, and every row's cell empty" do
    edited = applied(TRACKER, BurlMd.add_column(TRACKER, one_table(TRACKER), "Due"))
    table = one_table(edited)
    table.header.should eq ["Version", "Status", "Owner", "Due"]
    table.columns.should eq 4
    table.rows.map(&.cell(3)).should eq ["", ""]
    table.alignments.size.should eq 4
  end

  it "pads a short row first, so its new cell lands in the new column" do
    text = body("| a | b | c |", "| --- | --- | --- |", "| 1 |", "| 1 | 2 | 3 |")
    edited = applied(text, BurlMd.add_column(text, one_table(text), "d"))
    edited.should eq body("| a | b | c | d |", "| --- | --- | --- | --- |", "| 1 |  |  |  |", "| 1 | 2 | 3 |  |")
  end

  it "puts the new cell before a long row's cells that are not drawn" do
    text = body("| a | b |", "| --- | --- |", "| 1 | 2 | extra |")
    edited = applied(text, BurlMd.add_column(text, one_table(text), "c"))
    edited.should eq body("| a | b | c |", "| --- | --- | --- |", "| 1 | 2 |  | extra |")
  end

  it "keeps a CRLF table's line endings" do
    text = "| a | b |\r\n| --- | --- |\r\n| 1 | 2 |"
    edited = applied(text, BurlMd.add_column(text, one_table(text), "c"))
    edited.should eq "| a | b | c |\r\n| --- | --- | --- |\r\n| 1 | 2 |  |"
  end

  it "escapes a pipe in the name, so it stays one cell" do
    edited = applied(TRACKER, BurlMd.add_column(TRACKER, one_table(TRACKER), "a|b"))
    one_table(edited).header.last.should eq %q(a\|b)
  end

  it "refuses a name with nothing in it" do
    expect_raises(BurlMd::Error, /needs a name/) { BurlMd.add_column(TRACKER, one_table(TRACKER), "  ") }
  end

  it "refuses a table line with no closing pipe, writing nothing" do
    text = body("a | b", "--- | ---", "1 | 2")
    expect_raises(BurlMd::Error, /closing pipe/) { BurlMd.add_column(text, one_table(text), "c") }
  end
end

describe "BurlMd.remove_column" do
  it "takes the column out of every line of the table, its alignment included" do
    table = one_table(TRACKER)
    edits = BurlMd.remove_column(TRACKER, table, 1)
    applied(TRACKER, edits).should eq body(
      "Some prose first.",
      "",
      "| Version | Owner |",
      "| :--- | ---: |",
      "| v1.69.0 | burl-fb |",
      "| v1.68.1 | Paul |",
      "",
      "After the table.")
  end

  it "names the column by index or by header, and refuses one that is not there" do
    table = one_table(TRACKER)
    BurlMd.remove_column(TRACKER, table, "Status").should eq BurlMd.remove_column(TRACKER, table, 1)
    expect_raises(BurlMd::Error, /no column named/) { BurlMd.remove_column(TRACKER, table, "Nope") }
    expect_raises(BurlMd::Error, /no column 3/) { BurlMd.remove_column(TRACKER, table, 3) }
    expect_raises(BurlMd::Error) { BurlMd.remove_column(TRACKER, table, -1) }
  end

  it "removes a column that holds text without asking, text and all" do
    edited = applied(TRACKER, BurlMd.remove_column(TRACKER, one_table(TRACKER), 2))
    edited.should_not contain("burl-fb")
    one_table(edited).rows.map(&.cells).should eq [["v1.69.0", "open"], ["v1.68.1", "done"]]
  end

  it "leaves a row that is too short to have the cell as it is" do
    text = body("| a | b | c |", "| --- | --- | --- |", "| 1 |", "| 1 | 2 | 3 |")
    edits = BurlMd.remove_column(text, one_table(text), 2)
    edits.map(&.line).should eq [0, 1, 3]
    applied(text, edits).should eq body("| a | b |", "| --- | --- |", "| 1 |", "| 1 | 2 |")
  end

  it "refuses a table's only column" do
    text = body("| a |", "| --- |", "| 1 |")
    expect_raises(BurlMd::Error, /only column/) { BurlMd.remove_column(text, one_table(text), 0) }
  end

  it "undoes an add: the same text comes back" do
    table = one_table(TRACKER)
    added = applied(TRACKER, BurlMd.add_column(TRACKER, table, "Due"))
    applied(added, BurlMd.remove_column(added, one_table(added), 3)).should eq TRACKER
  end
end
