require "./spec_helper"

# Plan 1009's TABLE-TOTALS: which columns of a table show a count or a
# sum is kept in one HTML comment on the line right after the table, and
# the numbers never are (Paul, 2026-11-18, review 1459 item 3). These
# are the comment's grammar and the line edits that turn a total on or
# off, or follow a column's rename.

private ESTIMATES = body(
  "# Sprint estimates",
  "",
  "| Task | Owner | Hours | Cost |",
  "| --- | --- | ---: | ---: |",
  "| parser | Paul | 3 | 120 |",
  "| review | Paul | 2 | 240 |",
  "<!-- totals: Task count; Hours sum -->",
  "",
  "After the table.")

private def only_table(body : String) : BurlMd::Table
  tables = BurlMd.tables(body)
  tables.size.should eq 1
  tables.first
end

private def kinds(body : String) : Array(BurlMd::TotalKind?)
  table = only_table(body)
  totals = BurlMd.totals(body, table)
  (0...table.columns).map { |k| totals.kind(table, k) }
end

describe "BurlMd.totals" do
  it "leaves the comment out of the table: it is not a row" do
    table = only_table(ESTIMATES)
    table.rows.map(&.line).should eq [4, 5]
    table.last_line.should eq 5
  end

  it "reads the comment on the line right after the table" do
    totals = BurlMd.totals(ESTIMATES, only_table(ESTIMATES))
    totals.line.should eq 6
    totals.raw.should eq "<!-- totals: Task count; Hours sum -->"
    kinds(ESTIMATES).should eq [BurlMd::TotalKind::Count, nil, BurlMd::TotalKind::Sum, nil]
  end

  it "reads no totals when the line after the table is not the comment" do
    plain = ESTIMATES.sub("<!-- totals: Task count; Hours sum -->\n", "")
    totals = BurlMd.totals(plain, only_table(plain))
    totals.line.should be_nil
    kinds(plain).should eq [nil, nil, nil, nil]
    # Another comment, or the totals comment a line further down, is not it.
    other = ESTIMATES.sub("<!-- totals:", "<!-- note:")
    BurlMd.totals(other, only_table(other)).line.should be_nil
    lower = ESTIMATES.sub("<!-- totals: Task count; Hours sum -->", "\n<!-- totals: Task count; Hours sum -->")
    BurlMd.totals(lower, only_table(lower)).line.should be_nil
  end

  it "ignores an entry that names no column, or no kind, when drawing" do
    odd = ESTIMATES.sub("Task count; Hours sum", "Task count; Gone sum; Hours; Cost average; Hours sum")
    kinds(odd).should eq [BurlMd::TotalKind::Count, nil, BurlMd::TotalKind::Sum, nil]
  end

  it "gives an entry to the first of two columns that share its name" do
    twice = body(
      "| Hours | Hours |",
      "| --- | --- |",
      "| 1 | 2 |",
      "<!-- totals: Hours sum -->")
    kinds(twice).should eq [BurlMd::TotalKind::Sum, nil]
  end

  it "reads a name holding a space or a kind's word, splitting at the last space" do
    named = body(
      "| Time spent | Sum count |",
      "| --- | --- |",
      "| 1 | x |",
      "<!-- totals: Time spent sum; Sum count count -->")
    kinds(named).should eq [BurlMd::TotalKind::Sum, BurlMd::TotalKind::Count]
  end

  it "reads a comment ending in a carriage return" do
    crlf = ESTIMATES.gsub('\n', "\r\n")
    kinds(crlf).should eq [BurlMd::TotalKind::Count, nil, BurlMd::TotalKind::Sum, nil]
  end
end

describe "BurlMd.storable_total?" do
  it "refuses a name the comment cannot hold" do
    table = only_table(body(
      "| a;b | c-->d | ok |  | ok |",
      "| --- | --- | --- | --- | --- |",
      "| 1 | 2 | 3 | 4 | 5 |"))
    (0...5).map { |k| BurlMd.storable_total?(table, k) }.should eq [false, false, true, false, false]
  end
end

describe "BurlMd.set_total" do
  it "rewrites the comment in place, in column order" do
    table = only_table(ESTIMATES)
    edit = BurlMd.set_total(ESTIMATES, table, 3, BurlMd::TotalKind::Sum)
    edit.should eq BurlMd::Edit.new(6, "<!-- totals: Task count; Hours sum -->",
      "<!-- totals: Task count; Hours sum; Cost sum -->")
  end

  it "changes a column's kind, and drops entries that name no column" do
    stale = ESTIMATES.sub("Task count; Hours sum", "Gone sum; Task count; Hours sum")
    edit = BurlMd.set_total(stale, only_table(stale), 0, BurlMd::TotalKind::Sum)
    edit.should eq BurlMd::Edit.new(6, "<!-- totals: Gone sum; Task count; Hours sum -->",
      "<!-- totals: Task sum; Hours sum -->")
  end

  it "adds the comment right after the table when it has none" do
    plain = ESTIMATES.sub("<!-- totals: Task count; Hours sum -->\n", "")
    insertion = BurlMd.set_total(plain, only_table(plain), 2, BurlMd::TotalKind::Sum)
    insertion.should eq BurlMd::Insertion.new(5, "| review | Paul | 2 | 240 |", "<!-- totals: Hours sum -->")
    written = BurlMd.apply(plain, insertion.as(BurlMd::Insertion))
    kinds(written).should eq [nil, nil, BurlMd::TotalKind::Sum, nil]
  end

  it "removes the comment when the last total goes off" do
    one = ESTIMATES.sub("Task count; Hours sum", "Hours sum")
    removal = BurlMd.set_total(one, only_table(one), 2, nil)
    removal.should eq BurlMd::Removal.new(6, "<!-- totals: Hours sum -->")
    BurlMd.apply(one, removal.as(BurlMd::Removal)).should eq one.sub("<!-- totals: Hours sum -->\n", "")
  end

  it "writes nothing when the column already shows that total" do
    BurlMd.set_total(ESTIMATES, only_table(ESTIMATES), 2, BurlMd::TotalKind::Sum).should be_nil
    plain = ESTIMATES.sub("<!-- totals: Task count; Hours sum -->\n", "")
    BurlMd.set_total(plain, only_table(plain), 1, nil).should be_nil
  end

  it "keeps a carriage return the table's lines end in" do
    crlf = ESTIMATES.gsub('\n', "\r\n")
    edit = BurlMd.set_total(crlf, only_table(crlf), 3, BurlMd::TotalKind::Count)
    edit.as(BurlMd::Edit).after.should eq "<!-- totals: Task count; Hours sum; Cost count -->\r"
  end

  it "refuses a column whose name the comment cannot hold, and a second column of one name" do
    odd = body(
      "| a;b | Hours | Hours |",
      "| --- | --- | --- |",
      "| 1 | 2 | 3 |")
    table = only_table(odd)
    expect_raises(BurlMd::Error, /can't be stored/) { BurlMd.set_total(odd, table, 0, BurlMd::TotalKind::Count) }
    expect_raises(BurlMd::Error, /can't be stored/) { BurlMd.set_total(odd, table, 2, BurlMd::TotalKind::Count) }
    BurlMd.set_total(odd, table, 1, BurlMd::TotalKind::Sum).should_not be_nil
  end

  it "refuses a write when the table's last row changed since the table was read" do
    table = only_table(ESTIMATES)
    changed = ESTIMATES.sub("| review | Paul | 2 | 240 |", "| review | Paul | 3 | 240 |")
    expect_raises(BurlMd::Stale) { BurlMd.set_total(changed, table, 3, BurlMd::TotalKind::Sum) }
    plain = changed.sub("<!-- totals: Task count; Hours sum -->\n", "")
    expect_raises(BurlMd::Stale) { BurlMd.set_total(plain, table, 3, BurlMd::TotalKind::Sum) }
  end
end

describe "BurlMd.rename_total" do
  it "rewrites the entry under the column's new name" do
    table = only_table(ESTIMATES)
    BurlMd.rename_total(ESTIMATES, table, 2, "Hrs").should eq BurlMd::Edit.new(6,
      "<!-- totals: Task count; Hours sum -->", "<!-- totals: Task count; Hrs sum -->")
  end

  it "writes nothing for a column with no total, or a table with no comment" do
    BurlMd.rename_total(ESTIMATES, only_table(ESTIMATES), 1, "Who").should be_nil
    plain = ESTIMATES.sub("<!-- totals: Task count; Hours sum -->\n", "")
    BurlMd.rename_total(plain, only_table(plain), 0, "Job").should be_nil
  end

  it "drops the total when the new name cannot be stored, and the comment with it when it was the last" do
    table = only_table(ESTIMATES)
    BurlMd.rename_total(ESTIMATES, table, 2, "Hours; spent").should eq BurlMd::Edit.new(6,
      "<!-- totals: Task count; Hours sum -->", "<!-- totals: Task count -->")
    one = ESTIMATES.sub("Task count; Hours sum", "Hours sum")
    BurlMd.rename_total(one, only_table(one), 2, "").should eq BurlMd::Removal.new(6, "<!-- totals: Hours sum -->")
  end
end
