require "./spec_helper"

# A table directly under a line of text, with no blank line between.
# cmark-gfm gives such a table, and its header row, the first line of that
# text (upstream issue 400), so every writer used to take that line for the
# header. The same table standing alone says what each answer should be.

private UNDER_TABLE = "| Version | Status |\n| --- | --- |\n| v1 | open |\n| v2 | done |"

private UNDER_LEADS = {
  "one line of text"              => "lead",
  "several lines of text"         => "one\ntwo\nthree",
  "text with pipes of its own"    => "a | b | c",
  "a carriage return in the text" => "one\rtwo",
  "lines that end CRLF"           => "one\r\ntwo\r",
}

private def under_read(body : String) : BurlMd::Table
  tables = BurlMd.tables(body)
  tables.size.should eq 1
  tables.first
end

private def under_apply(body : String, edits : Array(BurlMd::Edit)) : String
  lines = body.split('\n')
  edits.each do |edit|
    lines[edit.line].should eq edit.before
    lines[edit.line] = edit.after
  end
  lines.join('\n')
end

private def under_insert(body : String, added : BurlMd::Insertion) : String
  lines = body.split('\n')
  lines[added.after].should eq added.before
  lines.insert(added.after + 1, added.text)
  lines.join('\n')
end

describe "a table directly under text" do
  UNDER_LEADS.each do |what, lead|
    describe what do
      body = "#{lead}\n#{UNDER_TABLE}"
      down = lead.count('\n') + 1

      it "reads the header from the line above the delimiter row" do
        table = under_read(body)
        table.line.should eq down
        table.header.should eq ["Version", "Status"]
        table.rows.map(&.line).should eq [down + 2, down + 3]
      end

      it "adds a column without touching the text" do
        under_apply(body, BurlMd.add_column(body, under_read(body), "Owner")).should eq(
          "#{lead}\n" + under_apply(UNDER_TABLE, BurlMd.add_column(UNDER_TABLE, under_read(UNDER_TABLE), "Owner")))
      end

      it "removes a column without touching the text" do
        under_apply(body, BurlMd.remove_column(body, under_read(body), "Status")).should eq(
          "#{lead}\n" + under_apply(UNDER_TABLE, BurlMd.remove_column(UNDER_TABLE, under_read(UNDER_TABLE), "Status")))
      end

      it "moves a column without touching the text" do
        under_apply(body, BurlMd.move_column(body, under_read(body), 1, 0)).should eq(
          "#{lead}\n" + under_apply(UNDER_TABLE, BurlMd.move_column(UNDER_TABLE, under_read(UNDER_TABLE), 1, 0)))
      end

      it "changes a cell by its column's name" do
        edit = BurlMd.set_cell(body, under_read(body), 1, "Status", "open")
        under_apply(body, [edit]).should eq body.sub("| v2 | done |", "| v2 | open |")
      end

      it "adds a row after the last" do
        under_insert(body, BurlMd.add_row(body, under_read(body), ["v3", "open"]))
          .should eq "#{body}\n| v3 | open |"
      end
    end
  end

  it "adds the first row of a table with none under its delimiter row" do
    body = "lead\n| a | b |\n| - | - |"
    under_insert(body, BurlMd.add_row(body, under_read(body), ["1", "2"]))
      .should eq "#{body}\n| 1 | 2 |"
  end

  it "reads a header with no pipe in it" do
    table = under_read("lead\na\n|---|\n| 1 |")
    table.line.should eq 1
    table.header.should eq ["a"]
  end

  # cmark tries a paragraph for a table at its first delimiter-like line
  # only; when the cell counts differ there, it reads no table below.
  it "reads no table under a line that looks like a delimiter and is not one" do
    BurlMd.tables("x | y | z\n|---|---|\n#{UNDER_TABLE}").should be_empty
  end

  it "reads a table under a blank line as before" do
    table = under_read("lead\n\n#{UNDER_TABLE}")
    table.line.should eq 2
    table.header.should eq ["Version", "Status"]
  end
end
