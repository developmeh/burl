require "./spec_helper"

# Plan 1009's TABLE-MERGE: a markdown table edited on two copies of a
# notebook, then one copy imported into the other. A table row is one
# line, and a line is one block (`Blocks`), so the merge a table gets is
# the merge any line gets: two edits to different characters of a line
# compose (`Diff3`, the second tier), and two edits to the same
# characters queue for a person. The plan read that off source; this
# file measures it on tables, with every edit computed by `BurlMd` as
# the reading view and an agent's table tools will compute it.
#
# Every edit is written with `Blocks#set_text` or `Blocks#insert`, the
# editor-shaped writes that keep a line's identity, on both sides.

private TABLE_BODY = <<-MD
  Release tracker

  | Version | Status | Owner | Due |
  | --- | --- | --- | --- |
  | v1.69.0 | open | burl-fb | 2026-11-07 |
  | v1.68.1 | done | Paul | 2026-11-01 |

  After the table.
  MD

private TITLE = "Releases"

# The copy writes as another machine would. Two `Blocks` with one device
# id mint the same ordinal for an insert into the same gap, which no
# two real machines do.
private COPY_DEVICE = "laptop-copy"

private def with_table_fork(body : String = TABLE_BODY, &)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      Burl::Notes.new(home.db).create(nil, TITLE, body: body)
      home.save
      home.publish_copy_to(copy_path)
      yield home, copy_path
    end
  end
end

private def note_of(db : Burl::Database) : Burl::Note
  Burl::Notes.new(db.db).all.find { |n| n.title == TITLE } || raise "no table note"
end

private def table_of(db : Burl::Database) : BurlMd::Table
  tables = BurlMd.tables(note_of(db).body)
  tables.size.should eq(1)
  tables.first
end

# Sets one cell, on whichever side `db` is, through `BurlMd.set_cell` and
# `Blocks#set_text` on that row's block.
private def set_cell(db : Burl::Database, blocks : Burl::Blocks, row : Int32, column : String, text : String)
  note = note_of(db)
  edit = BurlMd.set_cell(note.body, table_of(db), row, column, text)
  block = blocks.of(note.id)[edit.line]
  block.text.should eq(edit.before)
  blocks.set_text(block.stable_id, edit.after)
end

# Adds a row through `BurlMd.add_row` and `Blocks#insert` after the
# table's last line.
private def add_row(db : Burl::Database, blocks : Burl::Blocks, cells : Array(String))
  note = note_of(db)
  insertion = BurlMd.add_row(note.body, table_of(db), cells)
  lines = blocks.of(note.id)
  after = lines[insertion.after]
  after.text.should eq(insertion.before)
  blocks.insert(note.id, insertion.text, after: after.ordinal, before: lines[insertion.after + 1]?.try(&.ordinal))
end

# Adds a column the way a hand edit or a later TABLE-COLUMNS write would:
# one more cell at the end of every line of the table, header and
# delimiter row included.
private def add_column(db : Burl::Database, blocks : Burl::Blocks, name : String)
  note = note_of(db)
  table = table_of(db)
  lines = blocks.of(note.id)
  (table.line..table.last_line).each do |i|
    cell = i == table.line ? name : (i == table.line + 1 ? "---" : "")
    blocks.set_text(lines[i].stable_id, "#{lines[i].text} #{cell} |")
  end
end

private def with_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy, Burl::Blocks.new(copy.db, device_id: COPY_DEVICE)
  ensure
    copy.save
    copy.close
  end
end

private def expect_coherent(db : Burl::Database)
  db.merkle.consistent?.should be_true
  Burl::Blocks.new(db.db).consistent?.should be_true
  dangling_object_refs(db).should be_empty
end

describe "a markdown table edited on two copies (plan 1009, TABLE-MERGE)" do
  it "keeps both edits, and asks nothing, when the copies changed different cells of one row" do
    with_table_fork do |home, copy_path|
      row_sid = Burl::Blocks.new(home.db).of(note_of(home).id)[4].stable_id
      with_copy(copy_path) { |copy, blocks| set_cell(copy, blocks, 0, "Due", "2026-11-14") }
      set_cell(home, Burl::Blocks.new(home.db), 0, "Owner", "Paul")
      home.save

      result = home.import_from!(copy_path)
      result.conflict_count.should eq(0)
      Burl::Conflicts.pending(home).should be_empty
      table = table_of(home)
      table.rows.first.cells.should eq(["v1.69.0", "open", "Paul", "2026-11-14"])
      table.rows.first.raw.should eq("| v1.69.0 | open | Paul | 2026-11-14 |")
      # The row is still the same line, not a new one beside a deleted one.
      Burl::Blocks.new(home.db).of(note_of(home).id)[4].stable_id.should eq(row_sid)
      expect_coherent(home)
    end
  end

  it "keeps both edits when the copies changed neighbouring cells" do
    # Owner and Due sit either side of one `|`. `TableSource.replace`
    # rewrites a cell as ` text ` between its delimiters, so two cell
    # edits always have at least ` | ` of untouched text between them
    # and never even touch (a mutant that made touching edits collide
    # left this example green).
    with_table_fork do |home, copy_path|
      with_copy(copy_path) { |copy, blocks| set_cell(copy, blocks, 1, "Owner", "lane-tbl") }
      set_cell(home, Burl::Blocks.new(home.db), 1, "Due", "2026-11-02")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      table_of(home).rows.last.cells.should eq(["v1.68.1", "done", "lane-tbl", "2026-11-02"])
      expect_coherent(home)
    end
  end

  it "queues one conflict, with home's row kept, when both copies changed the same cell" do
    with_table_fork do |home, copy_path|
      row_sid = Burl::Blocks.new(home.db).of(note_of(home).id)[4].stable_id
      with_copy(copy_path) { |copy, blocks| set_cell(copy, blocks, 0, "Owner", "lane-tbl") }
      set_cell(home, Burl::Blocks.new(home.db), 0, "Owner", "Paul")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(1)
      pending = Burl::Conflicts.pending(home)
      pending.size.should eq(1)
      pending.first.block_stable_id.should eq(row_sid)
      table_of(home).rows.first.cells.should eq(["v1.69.0", "open", "Paul", "2026-11-07"])

      # The person's choice takes the copy's whole row.
      Burl::Conflicts.resolve!(home, pending.first.id, Burl::Conflicts::Resolution::Theirs)
      table_of(home).rows.first.cells.should eq(["v1.69.0", "open", "lane-tbl", "2026-11-07"])
      expect_coherent(home)
    end
  end

  it "asks nothing when both copies wrote the same value into the same cell" do
    with_table_fork do |home, copy_path|
      with_copy(copy_path) { |copy, blocks| set_cell(copy, blocks, 0, "Status", "done") }
      set_cell(home, Burl::Blocks.new(home.db), 0, "Status", "done")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      table_of(home).rows.first.cells[1].should eq("done")
      expect_coherent(home)
    end
  end

  it "keeps both rows, and the table still reads as one table, when each copy added a row" do
    with_table_fork do |home, copy_path|
      with_copy(copy_path) { |copy, blocks| add_row(copy, blocks, ["v1.70.0", "open", "Paul"]) }
      add_row(home, Burl::Blocks.new(home.db), ["boards", "open", "lane-brd"])
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      table = table_of(home)
      table.rows.size.should eq(4)
      table.rows.map(&.cells.first).first(2).should eq(["v1.69.0", "v1.68.1"])
      table.rows.map(&.cells.first).last(2).sort.should eq(["boards", "v1.70.0"])
      note_of(home).body.split('\n').last.should eq("After the table.")
      expect_coherent(home)
    end
  end

  it "keeps both, and asks nothing, when one copy added a column while the other changed a cell" do
    with_table_fork do |home, copy_path|
      with_copy(copy_path) { |copy, blocks| add_column(copy, blocks, "Notes") }
      set_cell(home, Burl::Blocks.new(home.db), 1, "Status", "shipped")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      table = table_of(home)
      table.header.should eq(["Version", "Status", "Owner", "Due", "Notes"])
      table.columns.should eq(5)
      table.rows.map(&.cells).should eq([
        ["v1.69.0", "open", "burl-fb", "2026-11-07", ""],
        ["v1.68.1", "shipped", "Paul", "2026-11-01", ""],
      ])
      expect_coherent(home)
    end
  end

  it "keeps both when the cell changed on one copy is the last one, beside the column the other added" do
    # The closest the two edits come: the cell edit ends at the row's
    # last `|`, and the new column is written straight after it.
    with_table_fork do |home, copy_path|
      with_copy(copy_path) { |copy, blocks| add_column(copy, blocks, "Notes") }
      set_cell(home, Burl::Blocks.new(home.db), 0, "Due", "2026-12-01")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      table_of(home).rows.first.cells.should eq(["v1.69.0", "open", "burl-fb", "2026-12-01", ""])
      expect_coherent(home)
    end
  end

  it "queues only the header when both copies added a column with different names" do
    # Both copies append the same text to the delimiter row (` --- |`)
    # and to each body row (an empty cell), and identical edits merge to
    # one. Only the header's two names collide. This example first
    # predicted a conflict on every line of the table; one is what was
    # measured.
    with_table_fork do |home, copy_path|
      header_sid = Burl::Blocks.new(home.db).of(note_of(home).id)[2].stable_id
      with_copy(copy_path) { |copy, blocks| add_column(copy, blocks, "Notes") }
      add_column(home, Burl::Blocks.new(home.db), "Size")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(1)
      pending = Burl::Conflicts.pending(home)
      pending.map(&.block_stable_id).should eq([header_sid])
      table = table_of(home)
      table.header.should eq(["Version", "Status", "Owner", "Due", "Size"])
      table.rows.map(&.cells.size).should eq([5, 5])

      Burl::Conflicts.resolve!(home, pending.first.id, Burl::Conflicts::Resolution::Theirs)
      table_of(home).header.last.should eq("Notes")
      table_of(home).columns.should eq(5)
      expect_coherent(home)
    end
  end

  # burl-support's M1 (2026-10-31). A conflict is one row, because a row
  # is one block, so choosing a side takes or keeps that side's whole
  # row. Home also changed Due, which the copy did not touch; choosing
  # the copy's row brings back the copy's old Due and nothing says so.
  # This pins today's behaviour so a per-cell resolution can be measured
  # against it; whether to build one is a question for Paul, in the
  # plan's review.
  it "loses home's edit to another cell of the row when a cell conflict is resolved as theirs (today's behaviour)" do
    with_table_fork do |home, copy_path|
      with_copy(copy_path) { |copy, blocks| set_cell(copy, blocks, 0, "Owner", "lane-tbl") }
      home_blocks = Burl::Blocks.new(home.db)
      set_cell(home, home_blocks, 0, "Owner", "Paul")
      set_cell(home, home_blocks, 0, "Due", "2026-11-30")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(1)
      pending = Burl::Conflicts.pending(home)
      Burl::Conflicts.resolve!(home, pending.first.id, Burl::Conflicts::Resolution::Theirs)
      table_of(home).rows.first.cells.should eq(["v1.69.0", "open", "lane-tbl", "2026-11-07"])
      expect_coherent(home)
    end
  end

  it "keeps a row one copy deleted when the other changed a cell in it" do
    # Predicted by burl-support: an edit beats a delete, block by block.
    with_table_fork do |home, copy_path|
      with_copy(copy_path) do |copy, blocks|
        blocks.delete(blocks.of(note_of(copy).id)[5].stable_id)
        table_of(copy).rows.size.should eq(1)
      end
      set_cell(home, Burl::Blocks.new(home.db), 1, "Status", "reopened")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      table_of(home).rows.map(&.cells).should eq([
        ["v1.69.0", "open", "burl-fb", "2026-11-07"],
        ["v1.68.1", "reopened", "Paul", "2026-11-01"],
      ])
      expect_coherent(home)
    end
  end

  it "brings in a row added on one copy one cell short of a column added on the other, and that cell can be written" do
    with_table_fork do |home, copy_path|
      with_copy(copy_path) { |copy, blocks| add_row(copy, blocks, ["v1.70.0", "open", "Paul", "2026-12-01"]) }
      add_column(home, Burl::Blocks.new(home.db), "Notes")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      table = table_of(home)
      table.columns.should eq(5)
      table.rows.last.cells.should eq(["v1.70.0", "open", "Paul", "2026-12-01"])

      # GFM draws the missing fifth cell empty; writing it pads the row.
      set_cell(home, Burl::Blocks.new(home.db), 2, "Notes", "late")
      table_of(home).rows.last.cells.should eq(["v1.70.0", "open", "Paul", "2026-12-01", "late"])
      expect_coherent(home)
    end
  end

  it "moves a cell edit with its row when the other copy reordered the rows" do
    with_table_fork do |home, copy_path|
      row0_sid = Burl::Blocks.new(home.db).of(note_of(home).id)[4].stable_id
      with_copy(copy_path) do |copy, blocks|
        lines = blocks.of(note_of(copy).id)
        # The second row moved above the first, keeping its identity.
        blocks.reorder(lines[5].stable_id, after: lines[3].ordinal, before: lines[4].ordinal)
        table_of(copy).rows.map(&.cells.first).should eq(["v1.68.1", "v1.69.0"])
      end
      set_cell(home, Burl::Blocks.new(home.db), 0, "Status", "shipped")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      table = table_of(home)
      table.rows.map(&.cells.first).should eq(["v1.68.1", "v1.69.0"])
      table.rows.last.cells.should eq(["v1.69.0", "shipped", "burl-fb", "2026-11-07"])
      Burl::Blocks.new(home.db).of(note_of(home).id)[5].stable_id.should eq(row0_sid)
      expect_coherent(home)
    end
  end

  it "keeps each line's carriage return through the merge in a CRLF note" do
    crlf = TABLE_BODY.gsub("\n", "\r\n")
    with_table_fork(crlf) do |home, copy_path|
      with_copy(copy_path) { |copy, blocks| set_cell(copy, blocks, 0, "Due", "2026-11-14") }
      set_cell(home, Burl::Blocks.new(home.db), 0, "Owner", "Paul")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      row = table_of(home).rows.first
      row.raw.should eq("| v1.69.0 | open | Paul | 2026-11-14 |\r")
      note_of(home).body.should eq(crlf.sub("| burl-fb | 2026-11-07 |", "| Paul | 2026-11-14 |"))
      expect_coherent(home)
    end
  end
end
