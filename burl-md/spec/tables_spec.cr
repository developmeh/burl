require "./spec_helper"

# Plan 1009's TABLE-MODEL: a GFM table read as rows and cells, and the
# line edits that changing a cell or adding a row make. cmark decides
# which lines are a table; `BurlMd::TableSource` decides where each
# row's cells are, in the source.

private def only_table(body : String) : BurlMd::Table
  tables = BurlMd.tables(body)
  tables.size.should eq 1
  tables.first
end

private RELEASES = body(
  "Some prose first.",
  "",
  "| Version | Status | Owner |",
  "| :--- | :---: | ---: |",
  "| v1.69.0 | open | burl-fb |",
  "| v1.68.1 | done | Paul |",
  "",
  "After the table.")

describe "BurlMd.tables" do
  it "reads the header, the rows and the line each sits on" do
    table = only_table(RELEASES)
    table.line.should eq 2
    table.header.should eq ["Version", "Status", "Owner"]
    table.rows.map(&.line).should eq [4, 5]
    table.rows.map(&.cells).should eq [["v1.69.0", "open", "burl-fb"], ["v1.68.1", "done", "Paul"]]
    table.last_line.should eq 5
  end

  it "keeps each row's line as the body had it" do
    only_table(RELEASES).rows.first.raw.should eq "| v1.69.0 | open | burl-fb |"
  end

  it "reads each column's alignment off the delimiter row" do
    only_table(RELEASES).alignments.should eq [
      BurlMd::Alignment::Left, BurlMd::Alignment::Center, BurlMd::Alignment::Right,
    ]
    only_table(body("| a | b |", "| --- | --- |", "| 1 | 2 |")).alignments.should eq [
      BurlMd::Alignment::None, BurlMd::Alignment::None,
    ]
  end

  it "gives a cell's source text, markup and escapes kept" do
    table = only_table(body(
      "| Note | Why |",
      "| --- | --- |",
      %q(| [[Getting started]] | **bold** and x \| y |)))
    table.rows.first.cells.should eq ["[[Getting started]]", %q(**bold** and x \| y)]
  end

  it "reads every table in the body, in order" do
    tables = BurlMd.tables(body(
      "| a |", "| - |", "| 1 |",
      "",
      "# Heading",
      "",
      "| b | c |", "| - | - |", "| 2 | 3 |", "| 4 | 5 |"))
    tables.map(&.header).should eq [["a"], ["b", "c"]]
    tables.map(&.line).should eq [0, 6]
    tables.last.rows.map(&.line).should eq [8, 9]
  end

  it "reads a header with no body rows as a table with none" do
    table = only_table(body("| a | b |", "| --- | --- |"))
    table.rows.should be_empty
    table.last_line.should eq 1
  end

  it "does not read pipes with no delimiter row as a table" do
    BurlMd.tables(body("| a | b |", "| 1 | 2 |")).should be_empty
    BurlMd.tables("").should be_empty
  end

  it "does not read a table inside a block quote or a list item" do
    # A nested row's line starts with the container's marker, which the
    # cell split would read as part of the first cell. Not reported, so
    # nothing is ever written through that misreading.
    BurlMd.tables(body("> | a | b |", "> | - | - |", "> | 1 | 2 |")).should be_empty
    BurlMd.tables(body("- item", "", "  | a | b |", "  | - | - |", "  | 1 | 2 |")).should be_empty
  end

  it "keeps a ragged row's source cells, short or long" do
    # GFM pads a short row and drops a long row's extra cells when it
    # draws them; the source is what an edit writes to, so that is
    # what a row holds.
    table = only_table(body("| a | b | c |", "| - | - | - |", "| 1 |", "| 1 | 2 | 3 | 4 |"))
    table.rows.map(&.cells).should eq [["1"], ["1", "2", "3", "4"]]
    table.rows.first.cell(2).should be_nil
  end

  it "has no cell at a negative column" do
    # `Array#[]?` counts a negative index from the end, so without the
    # guard -1 would hand back the row's last cell.
    only_table(RELEASES).rows.first.cell(-1).should be_nil
  end

  it "finds a cell by column name" do
    row = only_table(RELEASES).rows.last
    row.cell("Owner").should eq "Paul"
  end

  it "agrees with cmark about how many columns the table has" do
    only_table(RELEASES).columns.should eq 3
    only_table(body("a | b", "--- | ---", "1 | 2")).header.should eq ["a", "b"]
  end

  it "finds the right line under a lone carriage return, which cmark counts as a line break" do
    # burl-support's T1 (2026-10-31): cmark ends a line at a lone CR and
    # burl does not, so cmark's line numbers run one ahead per lone CR.
    text = body("old\rmac text", "", "| a | b |", "| - | - |", "| 1 | 2 |", "| 3 | 4 |")
    table = only_table(text)
    table.line.should eq 2
    table.rows.map(&.line).should eq [4, 5]
    table.rows.map(&.raw).should eq ["| 1 | 2 |", "| 3 | 4 |"]
  end

  it "does not read a table with a lone carriage return inside one of its lines" do
    # The CR splits one burl line into two of cmark's, so an edit to
    # the line would rewrite text that is not the row.
    BurlMd.tables(body("| a | b |", "| - | - |", "| 1 | 2 |\r| 3 | 4 |")).should be_empty
    BurlMd.tables(body("| a | b |\r| - | - |", "| 1 | 2 |")).should be_empty
  end

  it "reads a row whose line ends in a carriage return" do
    table = only_table("| a | b |\r\n| - | - |\r\n| 1 | 2 |\r\n")
    table.rows.first.cells.should eq ["1", "2"]
  end
end

describe "BurlMd::Table#column" do
  it "is the index of a header name" do
    only_table(RELEASES).column("Status").should eq 1
  end

  it "refuses a name no column has" do
    expect_raises(BurlMd::Error, /no column named "Due"/) do
      only_table(RELEASES).column("Due")
    end
  end

  it "refuses a name two columns share" do
    table = only_table(body("| a | a |", "| - | - |", "| 1 | 2 |"))
    expect_raises(BurlMd::Error, /2 columns are named "a"/) { table.column("a") }
  end
end

describe "BurlMd.set_cell" do
  it "rewrites one cell of one row and nothing else" do
    table = only_table(RELEASES)
    edit = BurlMd.set_cell(RELEASES, table, 1, 2, "lane-tbl")
    edit.should eq BurlMd::Edit.new(5, "| v1.68.1 | done | Paul |", "| v1.68.1 | done | lane-tbl |")
  end

  it "takes the column by name" do
    table = only_table(RELEASES)
    BurlMd.set_cell(RELEASES, table, 0, "Status", "blocked").after.should eq "| v1.69.0 | blocked | burl-fb |"
  end

  it "escapes a pipe, folds a newline and strips the text, as the cell editor does" do
    table = only_table(RELEASES)
    after = BurlMd.set_cell(RELEASES, table, 0, 0, "  a | b\nc  ").after
    after.should eq %q(| a \| b c | open | burl-fb |)
    BurlMd.tables(BurlMd.apply(RELEASES, [BurlMd.set_cell(RELEASES, table, 0, 0, "a | b")])).first.rows.first.cells.size.should eq 3
  end

  it "keeps a carriage return at the end of the line" do
    text = "| a | b |\r\n| - | - |\r\n| 1 | 2 |\r\n"
    BurlMd.set_cell(text, only_table(text), 0, 1, "x").after.should eq "| 1 | x |\r"
  end

  it "fills a cell GFM draws empty on a short row, adding the cells before it" do
    # burl-support's T2 (2026-10-31): GFM draws `| 1 |` under a
    # three-column header with two empty cells, so they can be written.
    text = body("| a | b | c |", "| - | - | - |", "| 1 |")
    edit = BurlMd.set_cell(text, only_table(text), 0, 2, "x")
    edit.after.should eq "| 1 |  | x |"
    only_table(BurlMd.apply(text, [edit])).rows.first.cells.should eq ["1", "", "x"]
  end

  it "keeps a short row's carriage return when it adds cells" do
    text = "| a | b |\r\n| - | - |\r\n| 1 |\r\n"
    BurlMd.set_cell(text, only_table(text), 0, 1, "x").after.should eq "| 1 | x |\r"
  end

  it "closes a short row that has no closing pipe before adding cells" do
    text = body("a | b | c", "--- | --- | ---", "1 | 2")
    edit = BurlMd.set_cell(text, only_table(text), 0, 2, "x")
    edit.after.should eq "1 | 2 | x |"
    only_table(BurlMd.apply(text, [edit])).rows.first.cells.should eq ["1", "2", "x"]
  end

  it "does not take an escaped pipe at the end of a short row for a closing one" do
    text = body("| a | b |", "| - | - |", %q(| x \|))
    edit = BurlMd.set_cell(text, only_table(text), 0, 1, "y")
    only_table(BurlMd.apply(text, [edit])).rows.first.cells.should eq [%q(x \|), "y"]
  end

  it "writes a plain line GFM reads as a row as a row of cells" do
    # A line with no pipe straight after a table is a one-cell row.
    text = body("| a | b |", "| - | - |", "plain")
    table = only_table(text)
    table.rows.first.cells.should eq ["plain"]
    edit = BurlMd.set_cell(text, table, 0, 1, "x")
    edit.after.should eq "| plain | x |"
    only_table(BurlMd.apply(text, [edit])).rows.first.cells.should eq ["plain", "x"]
  end

  it "refuses a column past the table's last, which GFM does not draw" do
    text = body("| a | b |", "| - | - |", "| 1 | 2 | 3 |")
    expect_raises(BurlMd::Error, /the table has 2 columns, so no column 2/) do
      BurlMd.set_cell(text, only_table(text), 0, 2, "x")
    end
    expect_raises(BurlMd::Error, /so no column -1/) do
      BurlMd.set_cell(text, only_table(text), 0, -1, "x")
    end
  end

  it "refuses a row the table does not have" do
    expect_raises(BurlMd::Error, /no row 2/) do
      BurlMd.set_cell(RELEASES, only_table(RELEASES), 2, 0, "x")
    end
  end

  it "refuses a negative row rather than counting from the end" do
    # burl-support's L1: `Array#[]?` takes -1 as the last row.
    expect_raises(BurlMd::Error, /no row -1/) do
      BurlMd.set_cell(RELEASES, only_table(RELEASES), -1, 0, "x")
    end
  end

  it "refuses a body that has changed under the table" do
    table = only_table(RELEASES)
    changed = RELEASES.sub("| v1.68.1 | done | Paul |", "| v1.68.1 | done | Ana |")
    expect_raises(BurlMd::Stale) { BurlMd.set_cell(changed, table, 1, 0, "x") }
  end
end

describe "BurlMd.add_row" do
  it "appends a row after the table's last line, one cell per column" do
    table = only_table(RELEASES)
    insertion = BurlMd.add_row(RELEASES, table, ["v1.70.0", "open", "Paul"])
    insertion.should eq BurlMd::Insertion.new(5, "| v1.68.1 | done | Paul |", "| v1.70.0 | open | Paul |")
    after = BurlMd.apply(RELEASES, insertion)
    only_table(after).rows.map(&.cells).last.should eq ["v1.70.0", "open", "Paul"]
    after.split('\n').last.should eq "After the table."
  end

  it "fills the columns it is not given with empty cells" do
    table = only_table(RELEASES)
    BurlMd.add_row(RELEASES, table, ["v1.70.0"]).text.should eq "| v1.70.0 |  |  |"
    BurlMd.add_row(RELEASES, table, [] of String).text.should eq "|  |  |  |"
  end

  it "appends to a table with no body rows, under its delimiter row" do
    text = body("| a | b |", "| --- | --- |", "", "after")
    insertion = BurlMd.add_row(text, only_table(text), ["1", "2"])
    insertion.after.should eq 1
    only_table(BurlMd.apply(text, insertion)).rows.map(&.cells).should eq [["1", "2"]]
  end

  it "escapes each cell as set_cell does" do
    BurlMd.add_row(RELEASES, only_table(RELEASES), ["a | b"]).text.should eq %q(| a \| b |  |  |)
  end

  it "refuses more cells than the table has columns" do
    expect_raises(BurlMd::Error, /4 cells for a table of 3 columns/) do
      BurlMd.add_row(RELEASES, only_table(RELEASES), ["1", "2", "3", "4"])
    end
  end

  it "ends the new line in a carriage return when the line above has one" do
    text = "| a |\r\n| - |\r\n| 1 |\r\n"
    BurlMd.add_row(text, only_table(text), ["2"]).text.should eq "| 2 |\r"
  end

  it "refuses a body that has changed under the table" do
    table = only_table(RELEASES)
    changed = RELEASES.sub("| v1.68.1 | done | Paul |", "| v1.68.1 | done | Ana |")
    expect_raises(BurlMd::Stale) { BurlMd.add_row(changed, table, ["x"]) }
    expect_raises(BurlMd::Stale) { BurlMd.apply(changed, BurlMd.add_row(RELEASES, table, ["x"])) }
  end
end
