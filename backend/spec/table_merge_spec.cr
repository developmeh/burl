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

      # The person's choice takes the copy's cell.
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

  # Home also changed Due, which the copy did not touch. When a conflict
  # was the whole row, taking the copy's row brought back the copy's old
  # Due and nothing said so (burl-support's M1, 2026-10-31). A conflict
  # is now one cell, so taking theirs changes Owner only (plan 1009,
  # TABLE-RESOLVE).
  it "keeps home's edit to another cell of the row when a cell conflict is resolved as theirs" do
    with_table_fork do |home, copy_path|
      with_copy(copy_path) { |copy, blocks| set_cell(copy, blocks, 0, "Owner", "lane-tbl") }
      home_blocks = Burl::Blocks.new(home.db)
      set_cell(home, home_blocks, 0, "Owner", "Paul")
      set_cell(home, home_blocks, 0, "Due", "2026-11-30")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(1)
      pending = Burl::Conflicts.pending(home)
      Burl::Conflicts.resolve!(home, pending.first.id, Burl::Conflicts::Resolution::Theirs)
      table_of(home).rows.first.cells.should eq(["v1.69.0", "open", "lane-tbl", "2026-11-30"])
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

# Plan 1009's TABLE-RESOLVE: a table conflict asks about the one cell
# that collided (review 1034: R1, R2, R3a and R4, approved by Paul on
# 2026-10-31; the states those frames do not draw, U1 to U6, ruled by
# burl-coordinator on 2026-11-16 and recorded under slice 10).
#
# Every example starts from the frames' case: the copy changes Status
# and Owner, home changes Owner and Due, and the two collide on Owner.
private def collide_on_owner(home : Burl::Database, copy_path : String, due : String? = nil)
  with_copy(copy_path) do |copy, blocks|
    set_cell(copy, blocks, 0, "Status", "shipped")
    set_cell(copy, blocks, 0, "Owner", "lane-tbl")
    set_cell(copy, blocks, 0, "Due", due) if due
  end
  home_blocks = Burl::Blocks.new(home.db)
  set_cell(home, home_blocks, 0, "Owner", "Paul")
  set_cell(home, home_blocks, 0, "Due", "2026-11-30")
  home.save
end

describe "a table conflict asks about one cell (plan 1009, TABLE-RESOLVE)" do
  it "asks only about the cell both copies changed, and keeps every cell either copy changed alone" do
    with_table_fork do |home, copy_path|
      row_sid = Burl::Blocks.new(home.db).of(note_of(home).id)[4].stable_id
      collide_on_owner(home, copy_path)

      home.import_from!(copy_path).conflict_count.should eq(1)
      # Status from the copy and Due from home are already in; Owner is
      # home's until somebody chooses.
      table_of(home).rows.first.cells.should eq(["v1.69.0", "shipped", "Paul", "2026-11-30"])
      pending = Burl::Conflicts.pending(home)
      pending.size.should eq(1)
      conflict = pending.first
      conflict.block_stable_id.should eq(row_sid)
      conflict.cell.should eq(2)
      conflict.column.should eq("Owner")
      conflict.row_label.should eq("v1.69.0")
      {conflict.base_text, conflict.mine_text, conflict.theirs_text}.should eq({"burl-fb", "Paul", "lane-tbl"})
      conflict.merged_from_theirs.should eq(["Status"])
      conflict.merged_from_mine.should eq(["Due"])
      conflict.columns_differ.should be_false
      expect_coherent(home)
    end
  end

  it "keeps home's value and the row's merged cells when the conflict is answered with mine" do
    with_table_fork do |home, copy_path|
      collide_on_owner(home, copy_path)
      home.import_from!(copy_path)

      Burl::Conflicts.resolve!(home, Burl::Conflicts.pending(home).first.id, Burl::Conflicts::Resolution::Mine)
      table_of(home).rows.first.cells.should eq(["v1.69.0", "shipped", "Paul", "2026-11-30"])
      Burl::Conflicts.pending(home).should be_empty
    end
  end

  it "takes the copy's value into that cell alone, over home's later edit to another cell" do
    with_table_fork do |home, copy_path|
      collide_on_owner(home, copy_path)
      home.import_from!(copy_path)
      # Home goes on editing the row while the question waits.
      set_cell(home, Burl::Blocks.new(home.db), 0, "Status", "released")

      Burl::Conflicts.resolve!(home, Burl::Conflicts.pending(home).first.id, Burl::Conflicts::Resolution::Theirs)
      table_of(home).rows.first.cells.should eq(["v1.69.0", "released", "lane-tbl", "2026-11-30"])
      expect_coherent(home)
    end
  end

  it "writes an edited answer into that cell alone, escaping a pipe so the row keeps its cells" do
    with_table_fork do |home, copy_path|
      collide_on_owner(home, copy_path)
      home.import_from!(copy_path)

      Burl::Conflicts.resolve!(home, Burl::Conflicts.pending(home).first.id,
        Burl::Conflicts::Resolution::Edited, " Paul | lane-tbl ")
      row = table_of(home).rows.first
      row.cells.should eq(["v1.69.0", "shipped", "Paul \\| lane-tbl", "2026-11-30"])
      row.raw.should eq("| v1.69.0 | shipped | Paul \\| lane-tbl | 2026-11-30 |")
      expect_coherent(home)
    end
  end

  it "makes each colliding cell of one row its own conflict, answered separately (R3a)" do
    with_table_fork do |home, copy_path|
      collide_on_owner(home, copy_path, due: "2026-12-15")

      home.import_from!(copy_path).conflict_count.should eq(2)
      pending = Burl::Conflicts.pending(home)
      pending.map(&.cell).should eq([2, 3])
      pending.map(&.column).should eq(["Owner", "Due"])
      pending.map(&.block_stable_id).uniq.size.should eq(1)
      # A cell queued beside it is decided, not merged, so neither lists
      # the other; Status is the one cell merged.
      pending.each do |conflict|
        conflict.merged_from_theirs.should eq(["Status"])
        conflict.merged_from_mine.should be_empty
      end

      Burl::Conflicts.resolve!(home, pending[0].id, Burl::Conflicts::Resolution::Mine)
      # Answered, the sibling still does not list it (ruling U4).
      left = Burl::Conflicts.pending(home)
      left.map(&.cell).should eq([3])
      left.first.merged_from_theirs.should eq(["Status"])
      left.first.merged_from_mine.should be_empty

      Burl::Conflicts.resolve!(home, left.first.id, Burl::Conflicts::Resolution::Theirs)
      table_of(home).rows.first.cells.should eq(["v1.69.0", "shipped", "Paul", "2026-12-15"])
      expect_coherent(home)
    end
  end

  it "asks about a cell both copies changed even where their edits touch different characters of it" do
    # Merged as text, these two compose into 2026-12-08, which neither
    # copy wrote.
    with_table_fork do |home, copy_path|
      with_copy(copy_path) { |copy, blocks| set_cell(copy, blocks, 0, "Due", "2026-11-08") }
      set_cell(home, Burl::Blocks.new(home.db), 0, "Due", "2026-12-07")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(1)
      conflict = Burl::Conflicts.pending(home).first
      conflict.cell.should eq(3)
      {conflict.base_text, conflict.mine_text, conflict.theirs_text}.should eq({"2026-11-07", "2026-12-07", "2026-11-08"})
      table_of(home).rows.first.cells[3].should eq("2026-12-07")
    end
  end

  it "asks only about the cell, with the copy's added column kept, when a column was added on one copy (TABLE-HEADER)" do
    with_table_fork do |home, copy_path|
      row_sid = Burl::Blocks.new(home.db).of(note_of(home).id)[4].stable_id
      with_copy(copy_path) do |copy, blocks|
        add_column(copy, blocks, "Notes")
        set_cell(copy, blocks, 0, "Owner", "lane-tbl")
        set_cell(copy, blocks, 0, "Notes", "n1")
      end
      set_cell(home, Burl::Blocks.new(home.db), 0, "Owner", "Paul")
      set_cell(home, Burl::Blocks.new(home.db), 0, "Due", "2026-11-30")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(1)
      table_of(home).header.should eq(["Version", "Status", "Owner", "Due", "Notes"])
      table_of(home).rows.first.cells.should eq(["v1.69.0", "open", "Paul", "2026-11-30", "n1"])
      conflict = Burl::Conflicts.pending(home).first
      conflict.block_stable_id.should eq(row_sid)
      conflict.column.should eq("Owner")
      conflict.columns_differ.should be_false
      {conflict.base_text, conflict.mine_text, conflict.theirs_text}.should eq({"burl-fb", "Paul", "lane-tbl"})

      Burl::Conflicts.resolve!(home, conflict.id, Burl::Conflicts::Resolution::Theirs)
      table_of(home).rows.first.cells.should eq(["v1.69.0", "open", "lane-tbl", "2026-11-30", "n1"])
      expect_coherent(home)
    end
  end

  it "asks only about the cell when the copy added a column in the middle (TABLE-HEADER)" do
    with_table_fork do |home, copy_path|
      with_copy(copy_path) do |copy, blocks|
        table = table_of(copy)
        lines = blocks.of(note_of(copy).id)
        (table.line..table.last_line).each do |i|
          cells = lines[i].text.strip.strip('|').split('|').map(&.strip)
          cells.insert(1, i == table.line ? "Notes" : (i == table.line + 1 ? "---" : ""))
          blocks.set_text(lines[i].stable_id, "| " + cells.join(" | ") + " |")
        end
        set_cell(copy, blocks, 0, "Owner", "lane-tbl")
      end
      set_cell(home, Burl::Blocks.new(home.db), 0, "Owner", "Paul")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(1)
      table_of(home).header.should eq(["Version", "Notes", "Status", "Owner", "Due"])
      conflict = Burl::Conflicts.pending(home).first
      conflict.column.should eq("Owner")
      conflict.cell.should eq(3)
      {conflict.base_text, conflict.mine_text, conflict.theirs_text}.should eq({"burl-fb", "Paul", "lane-tbl"})
      expect_coherent(home)
    end
  end

  it "asks about the whole row when a column was removed on one copy (R4)" do
    with_table_fork do |home, copy_path|
      row_sid = Burl::Blocks.new(home.db).of(note_of(home).id)[4].stable_id
      with_copy(copy_path) do |copy, blocks|
        table = table_of(copy)
        lines = blocks.of(note_of(copy).id)
        (table.line..table.last_line).each do |i|
          cells = lines[i].text.strip.strip('|').split('|').map(&.strip)
          cells.pop
          blocks.set_text(lines[i].stable_id, "| " + cells.join(" | ") + " |")
        end
        set_cell(copy, blocks, 0, "Owner", "lane-tbl")
      end
      set_cell(home, Burl::Blocks.new(home.db), 0, "Owner", "Paul")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(1)
      conflict = Burl::Conflicts.pending(home).first
      conflict.block_stable_id.should eq(row_sid)
      conflict.cell.should be_nil
      conflict.columns_differ.should be_true
      expect_coherent(home)
    end
  end

  it "asks about the whole row when a header name repeats, since a name cannot say which cell (TABLE-HEADER)" do
    body = <<-MD
      Release tracker

      | Version | Note | Owner | Note |
      | --- | --- | --- | --- |
      | v1.69.0 | a | burl-fb | b |

      After the table.
      MD
    with_table_fork(body) do |home, copy_path|
      with_copy(copy_path) do |copy, blocks|
        add_column(copy, blocks, "Due")
        row = blocks.of(note_of(copy).id)[4]
        blocks.set_text(row.stable_id, row.text.sub("burl-fb", "lane-tbl"))
      end
      row = Burl::Blocks.new(home.db).of(note_of(home).id)[4]
      Burl::Blocks.new(home.db).set_text(row.stable_id, row.text.sub("burl-fb", "Paul"))
      home.save

      home.import_from!(copy_path).conflict_count.should eq(1)
      conflict = Burl::Conflicts.pending(home).first
      conflict.cell.should be_nil
      conflict.columns_differ.should be_true
      expect_coherent(home)
    end
  end

  it "asks about the whole row when a column was renamed on one copy (R4)" do
    with_table_fork do |home, copy_path|
      with_copy(copy_path) do |copy, blocks|
        table = table_of(copy)
        header = blocks.of(note_of(copy).id)[table.line]
        blocks.set_text(header.stable_id, header.text.sub("Owner", "Owned by"))
        add_column(copy, blocks, "Notes")
        set_cell(copy, blocks, 0, "Owned by", "lane-tbl")
      end
      set_cell(home, Burl::Blocks.new(home.db), 0, "Owner", "Paul")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(1)
      conflict = Burl::Conflicts.pending(home).first
      conflict.cell.should be_nil
      expect_coherent(home)
    end
  end

  it "asks about the whole row, without saying the columns differ, when only the text outside the cells differs (U5)" do
    with_table_fork do |home, copy_path|
      with_copy(copy_path) do |copy, blocks|
        line = blocks.of(note_of(copy).id)[4]
        blocks.set_text(line.stable_id, "| v1.69.0 | open | lane-tbl | 2026-11-07")
      end
      set_cell(home, Burl::Blocks.new(home.db), 0, "Owner", "Paul")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(1)
      conflict = Burl::Conflicts.pending(home).first
      conflict.cell.should be_nil
      conflict.columns_differ.should be_false
    end
  end

  it "refuses to take theirs, and leaves the conflict open, when home's row has since lost that cell" do
    with_table_fork do |home, copy_path|
      collide_on_owner(home, copy_path)
      home.import_from!(copy_path)
      blocks = Burl::Blocks.new(home.db)
      line = blocks.of(note_of(home).id)[4]
      blocks.set_text(line.stable_id, "| v1.69.0 | shipped |")
      id = Burl::Conflicts.pending(home).first.id

      expect_raises(Burl::Conflicts::Error, /as the import left it: home has edited that cell since/) do
        Burl::Conflicts.resolve!(home, id, Burl::Conflicts::Resolution::Theirs)
      end
      Burl::Conflicts.pending(home).map(&.id).should eq([id])
      blocks.of(note_of(home).id)[4].text.should eq("| v1.69.0 | shipped |")
    end
  end

  # A cell is the same value whatever spaces pad it, and burl's own
  # writers respell the padding (`TableSource.replace`). So a copy that
  # only re-spaced a cell changed nothing, and the other copy's real edit
  # to it is kept with no question, either way round (burl-support's F1).
  it "takes a real edit over the other copy's re-spacing of the same cell, either way round" do
    padded = TABLE_BODY.sub("| v1.69.0 | open | burl-fb | 2026-11-07 |", "| v1.69.0 | open |  burl-fb  | 2026-11-07 |")
    with_table_fork(padded) do |home, copy_path|
      row = Burl::Blocks.new(home.db).of(note_of(home).id)[4].stable_id
      with_copy(copy_path) { |_, blocks| blocks.set_text(row, "| v1.69.0 | open | burl-fb | 2026-11-07 |") }
      Burl::Blocks.new(home.db).set_text(row, "| v1.69.0 | open |  Paul  | 2026-11-07 |")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      table_of(home).rows.first.cells[2].should eq("Paul")
    end
    with_table_fork(padded) do |home, copy_path|
      row = Burl::Blocks.new(home.db).of(note_of(home).id)[4].stable_id
      with_copy(copy_path) { |_, blocks| blocks.set_text(row, "| v1.69.0 | open |  lane-tbl  | 2026-11-07 |") }
      Burl::Blocks.new(home.db).set_text(row, "| v1.69.0 | open | burl-fb | 2026-11-07 |")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      table_of(home).rows.first.cells[2].should eq("lane-tbl")
    end
  end

  # Once home's row has its columns moved after the import, the index
  # names another column (burl-support's F2). Until 2026-11-20 this was
  # refused; the column is now found by the name the drain gave it, so
  # theirs lands under Owner, where it moved to, and Due is untouched.
  it "takes theirs under the column it asked about once the row's columns moved after the import" do
    with_table_fork do |home, copy_path|
      collide_on_owner(home, copy_path)
      home.import_from!(copy_path)
      blocks = Burl::Blocks.new(home.db)
      lines = blocks.of(note_of(home).id)
      blocks.set_text(lines[2].stable_id, "| Version | Status | Due | Owner |")
      blocks.set_text(lines[3].stable_id, "| --- | --- | --- | --- |")
      blocks.set_text(lines[4].stable_id, "| v1.69.0 | shipped | 2026-11-30 | Paul |")
      blocks.set_text(lines[5].stable_id, "| v1.68.1 | done | 2026-11-01 | Paul |")
      id = Burl::Conflicts.pending(home).first.id

      Burl::Conflicts.resolve!(home, id, Burl::Conflicts::Resolution::Theirs)
      blocks.of(note_of(home).id)[4].text.should eq("| v1.69.0 | shipped | 2026-11-30 | lane-tbl |")
      Burl::Conflicts.pending(home).should be_empty
    end
  end

  it "refuses to take theirs over a value home wrote into that cell after the import" do
    with_table_fork do |home, copy_path|
      collide_on_owner(home, copy_path)
      home.import_from!(copy_path)
      set_cell(home, Burl::Blocks.new(home.db), 0, "Owner", "Paul and lane-tbl")

      expect_raises(Burl::Conflicts::Error, /as the import left it: home has edited that cell since/) do
        Burl::Conflicts.resolve!(home, Burl::Conflicts.pending(home).first.id, Burl::Conflicts::Resolution::Theirs)
      end
      table_of(home).rows.first.cells[2].should eq("Paul and lane-tbl")
    end
  end

  it "keeps the carriage return when a cell is taken in a CRLF note" do
    crlf = TABLE_BODY.gsub("\n", "\r\n")
    with_table_fork(crlf) do |home, copy_path|
      collide_on_owner(home, copy_path)
      home.import_from!(copy_path).conflict_count.should eq(1)

      Burl::Conflicts.resolve!(home, Burl::Conflicts.pending(home).first.id, Burl::Conflicts::Resolution::Theirs)
      table_of(home).rows.first.raw.should eq("| v1.69.0 | shipped | lane-tbl | 2026-11-30 |\r")
      expect_coherent(home)
    end
  end

  it "lists a table row by cell in the import preview: the cells that come in, then the one that collided (R1)" do
    with_table_fork do |home, copy_path|
      row_sid = Burl::Blocks.new(home.db).of(note_of(home).id)[4].stable_id
      collide_on_owner(home, copy_path)

      report = Burl::Import.report(home, copy_path)
      report.conflict_count.should eq(1)
      # Two lines for one row, which the count line counts once (R1).
      report.block_change_count.should eq(1)
      lines = report.blocks.select { |b| b.block_stable_id == row_sid }
      lines.map { |b| {b.kind, b.preview, b.cell} }.should eq([
        {"merged", "row v1.69.0: Status", 1},
        {"conflict", "row v1.69.0: Owner", 2},
      ])
    end
  end

  it "counts that row once in the drain's result too, as the preview's count line did (#450)" do
    with_table_fork do |home, copy_path|
      collide_on_owner(home, copy_path)
      report = Burl::Import.report(home, copy_path)
      # The fixture fired: two lines listed for one row.
      {report.blocks.size, report.block_change_count}.should eq({2, 1})

      home.import_from!(copy_path).block_count.should eq(1)
    end
  end

  it "lists a row only the copy changed by cell too (U6), and a row whose cells changed in number as a line" do
    with_table_fork do |home, copy_path|
      lines = Burl::Blocks.new(home.db).of(note_of(home).id)
      row0, row1 = lines[4].stable_id, lines[5].stable_id
      with_copy(copy_path) do |copy, blocks|
        set_cell(copy, blocks, 0, "Status", "shipped")
        set_cell(copy, blocks, 0, "Due", "2026-11-14")
        line = blocks.of(note_of(copy).id)[5]
        blocks.set_text(line.stable_id, "#{line.text} late |")
      end
      # Home writes elsewhere in the note, so the note is merged rather
      # than taken whole.
      Burl::Blocks.new(home.db).set_text(lines[0].stable_id, "Release tracker, November")
      home.save

      report = Burl::Import.report(home, copy_path)
      report.blocks.select { |b| b.block_stable_id == row0 }.map { |b| {b.kind, b.preview, b.cell} }.should eq([
        {"merged", "row v1.69.0: Status", 1},
        {"merged", "row v1.69.0: Due", 3},
      ])
      report.blocks.select { |b| b.block_stable_id == row1 }.map { |b| {b.kind, b.cell} }.should eq([{"merged", nil}])
    end
  end
end

# A table with an empty Notes column, so a swap of Owner and Notes can put
# an equal value (empty) at the conflict's index.
private NOTES_BODY = <<-MD
  Release tracker

  | Version | Status | Owner | Notes | Due |
  | --- | --- | --- | --- | --- |
  | v1.69.0 | open | burl-fb |  | 2026-11-07 |
  | v1.68.1 | done | Paul |  | 2026-11-01 |

  After the table.
  MD

# Swaps columns *a* and *b* on every line of the table, as a hand edit or
# a later import's move leaves the rows.
private def swap_columns(db : Burl::Database, blocks : Burl::Blocks, a : Int32, b : Int32)
  note = note_of(db)
  table = table_of(db)
  lines = blocks.of(note.id)
  (table.line..table.last_line).each do |i|
    cells = lines[i].text.strip.lchop('|').rchop('|').split('|').map(&.strip)
    cells[a], cells[b] = cells[b], cells[a]
    blocks.set_text(lines[i].stable_id, "| " + cells.join(" | ") + " |")
  end
end

# Home clears v1.69.0's Owner while the copy sets it: one cell conflict on
# Owner, home's "" kept.
private def owner_conflict(home : Burl::Database, copy_path : String)
  with_copy(copy_path) { |copy, blocks| set_cell(copy, blocks, 0, "Owner", "lane-tbl") }
  set_cell(home, Burl::Blocks.new(home.db), 0, "Owner", "")
  home.save
  home.import_from!(copy_path).conflict_count.should eq(1)
  pending = Burl::Conflicts.pending(home)
  pending.first.column.should eq("Owner")
end

# Plan 1009 backlog (burl-support, 2026-11-16; measured by burl-tables on
# 2026-11-20 at 4970e77e). A cell conflict is stored by the cell's
# index. After a move, that index can name another column, and when that
# column holds the value the guard compares (two empty cells), Take
# theirs wrote the copy's value under it, and the panel already named it.
# The column is now named from the drain's own tree, and found by that
# name in the live table.
describe "a table cell conflict answered after its columns moved (plan 1009 backlog)" do
  it "M1: writes theirs under the column it asked about after home swapped two columns by hand" do
    with_table_fork(NOTES_BODY) do |home, copy_path|
      owner_conflict(home, copy_path)
      swap_columns(home, Burl::Blocks.new(home.db), 2, 3)
      home.save

      pending = Burl::Conflicts.pending(home)
      pending.first.column.should eq("Owner")
      Burl::Conflicts.resolve!(home, pending.first.id, Burl::Conflicts::Resolution::Theirs)
      table = table_of(home)
      table.header.should eq(["Version", "Status", "Notes", "Owner", "Due"])
      table.rows.first.cells.should eq(["v1.69.0", "open", "", "lane-tbl", "2026-11-07"])
      expect_coherent(home)
    end
  end

  it "M2: writes theirs under the column it asked about after a second import moved the columns" do
    with_table_fork(NOTES_BODY) do |home, copy_path|
      owner_conflict(home, copy_path)
      with_scratch_path do |second|
        home.publish_copy_to(second)
        with_copy(second) { |copy, blocks| swap_columns(copy, blocks, 2, 3) }
        home.import_from!(second).conflict_count.should eq(0)
      end
      table_of(home).header.should eq(["Version", "Status", "Notes", "Owner", "Due"])

      pending = Burl::Conflicts.pending(home)
      pending.first.column.should eq("Owner")
      Burl::Conflicts.resolve!(home, pending.first.id, Burl::Conflicts::Resolution::Theirs)
      table_of(home).rows.first.cells.should eq(["v1.69.0", "open", "", "lane-tbl", "2026-11-07"])
      expect_coherent(home)
    end
  end

  it "M1c: still refuses after a move when home has since written in the cell asked about" do
    with_table_fork(NOTES_BODY) do |home, copy_path|
      owner_conflict(home, copy_path)
      swap_columns(home, Burl::Blocks.new(home.db), 2, 3)
      set_cell(home, Burl::Blocks.new(home.db), 0, "Owner", "Paul")
      home.save

      pending = Burl::Conflicts.pending(home)
      expect_raises(Burl::Conflicts::Error, /Owner in this row now reads "Paul"/) do
        Burl::Conflicts.resolve!(home, pending.first.id, Burl::Conflicts::Resolution::Theirs)
      end
      table_of(home).rows.first.cells.should eq(["v1.69.0", "open", "", "Paul", "2026-11-07"])
    end
  end

  it "refuses, rather than guess by position, when the drain's tree is no longer kept" do
    with_table_fork(NOTES_BODY) do |home, copy_path|
      owner_conflict(home, copy_path)
      swap_columns(home, Burl::Blocks.new(home.db), 2, 3)
      home.save
      home.compact!(history_keep: 0, history_max_age_days: 0, checkpoint_dense_hours: 0,
        checkpoint_daily_keep_days: 0, checkpoint_monthly_keep_days: 0, consumed_keep_days: 0)
      merged = home.db.query_one("SELECT merged_root FROM imports", as: Bytes)
      home.merkle.object(Burl::Merkle.hex(merged)).should be_nil

      pending = Burl::Conflicts.pending(home)
      expect_raises(Burl::Conflicts::Error, /no longer kept/) do
        Burl::Conflicts.resolve!(home, pending.first.id, Burl::Conflicts::Resolution::Theirs)
      end
      table_of(home).rows.first.cells.should eq(["v1.69.0", "open", "", "", "2026-11-07"])
    end
  end

  it "control: with no move, theirs still lands in its cell" do
    with_table_fork(NOTES_BODY) do |home, copy_path|
      owner_conflict(home, copy_path)
      pending = Burl::Conflicts.pending(home)
      Burl::Conflicts.resolve!(home, pending.first.id, Burl::Conflicts::Resolution::Theirs)
      table_of(home).rows.first.cells.should eq(["v1.69.0", "open", "lane-tbl", "", "2026-11-07"])
      expect_coherent(home)
    end
  end
end
