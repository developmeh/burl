require "./spec_helper"

# Plan 1009's TABLE-REMAP: a table's columns moved on one copy while the
# other copy added or rewrote a row. A row is one line, so before this
# slice the import merged it as any line: a row added in the old column
# order arrived under the new header and said something wrong, asking
# nothing (TABLE-DRAG's probe C3, frame M3 on review 1057). Paul ruled
# column drag waits for an import that puts such a row into the new
# order by header name (1057, item 2).
#
# Every edit is written with `Blocks#set_text` or `Blocks#insert`, the
# editor-shaped writes that keep a line's identity, on both sides.

private TRM_BODY = <<-MD
  Release tracker

  | Version | Status | Owner | Due |
  | --- | --- | --- | --- |
  | v1.69.0 | open | burl-fb | 2026-11-07 |
  | v1.68.1 | done | Paul | 2026-11-01 |
  | tables | open | lane-tbl | 2026-11-14 |

  After the table.
  MD

# The line question 1087's answer A puts above the copy's rows that the
# import could not match to the table's columns.
private TRM_KEPT_SENTENCE = "From the other copy -- these rows could not be matched to the table's columns:"

private TRM_TITLE  = "Releases"
private TRM_DEVICE = "laptop-copy"

private def trm_fork(body : String = TRM_BODY, &)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      Burl::Notes.new(home.db).create(nil, TRM_TITLE, body: body)
      home.save
      home.publish_copy_to(copy_path)
      yield home, copy_path
    end
  end
end

private def trm_note(db : Burl::Database) : Burl::Note
  Burl::Notes.new(db.db).all.find { |n| n.title == TRM_TITLE } || raise "no table note"
end

private def trm_table(db : Burl::Database) : BurlMd::Table
  tables = BurlMd.tables(trm_note(db).body)
  tables.size.should eq(1)
  tables.first
end

private def trm_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy, Burl::Blocks.new(copy.db, device_id: TRM_DEVICE)
  ensure
    copy.save
    copy.close
  end
end

# Swaps columns *a* and *b* on every line of the table, header and
# delimiter row included, as a column drag will write it.
private def trm_swap(db : Burl::Database, blocks : Burl::Blocks, a : Int32, b : Int32)
  table = trm_table(db)
  lines = blocks.of(trm_note(db).id)
  (table.line..table.last_line).each do |i|
    cells = lines[i].text.strip.strip('|').split('|').map(&.strip)
    cells[a], cells[b] = cells[b], cells[a]
    blocks.set_text(lines[i].stable_id, "| " + cells.join(" | ") + " |")
  end
end

private def trm_set(db : Burl::Database, blocks : Burl::Blocks, row : Int32, column : String, text : String)
  note = trm_note(db)
  edit = BurlMd.set_cell(note.body, trm_table(db), row, column, text)
  block = blocks.of(note.id)[edit.line]
  block.text.should eq(edit.before)
  blocks.set_text(block.stable_id, edit.after)
end

private def trm_add(db : Burl::Database, blocks : Burl::Blocks, cells : Array(String))
  note = trm_note(db)
  ins = BurlMd.add_row(note.body, trm_table(db), cells)
  lines = blocks.of(note.id)
  lines[ins.after].text.should eq(ins.before)
  blocks.insert(note.id, ins.text, after: lines[ins.after].ordinal, before: lines[ins.after + 1]?.try(&.ordinal))
end

# Adds a column named *name* at the end of every line of the table, as a
# hand edit would: the header gains the name, the delimiter `---`, and
# each row an empty cell.
private def trm_add_column(db : Burl::Database, blocks : Burl::Blocks, name : String)
  table = trm_table(db)
  lines = blocks.of(trm_note(db).id)
  (table.line..table.last_line).each do |i|
    cell = i == table.line ? name : (i == table.line + 1 ? "---" : "")
    blocks.set_text(lines[i].stable_id, "#{lines[i].text} #{cell} |")
  end
end

# The table's lines, header to last row, as the note now reads.
private def trm_lines(db : Burl::Database) : Array(String)
  table = trm_table(db)
  trm_note(db).body.split('\n')[table.line..table.last_line]
end

# Each row by its first cell, keyed by header name: what the table says.
private def trm_says(db : Burl::Database) : Hash(String, Hash(String, String))
  table = trm_table(db)
  table.rows.to_h { |r| {r.cells[0], table.header.zip(r.cells).to_h} }
end

private def trm_coherent(db : Burl::Database)
  db.merkle.consistent?.should be_true
  Burl::Blocks.new(db.db).consistent?.should be_true
  dangling_object_refs(db).should be_empty
end

describe "Merkle#store_block!" do
  it "writes an object that reads back through #block_object under the hash a conflict names" do
    with_test_db do |db|
      text = "| v1.69.0 | open | 2026-11-07 | lane-tbl |"
      stored = db.merkle.store_block!("01trmblock", text, nil)
      stored.hash.should eq(Burl::Merkle.digest(Burl::Merkle.serialize_block("01trmblock", text, nil)))
      db.merkle.object_kind(stored.hash).should eq("block")
      db.merkle.block_object(stored.hash).should eq(stored)
      # Writing it again is the same object, not a second one.
      db.merkle.store_block!("01trmblock", text, nil).should eq(stored)
    end
  end
end

describe "a table's columns moved on one copy (plan 1009, TABLE-REMAP)" do
  it "puts a row home added into the copy's new column order (probe C3)" do
    trm_fork do |home, cp|
      trm_copy(cp) { |c, b| trm_swap(c, b, 2, 3) }
      trm_add(home, Burl::Blocks.new(home.db), ["boards", "open", "lane-brd", "2026-11-21"])
      home.save
      added_sid = Burl::Blocks.new(home.db).of(trm_note(home).id)[7].stable_id

      # The preview says the row home added changes, as it will.
      home.import_report(cp).blocks.find { |c| c.block_stable_id == added_sid }.not_nil!.kind.should eq("merged")
      home.import_from!(cp).conflict_count.should eq(0)
      trm_lines(home).should eq([
        "| Version | Status | Due | Owner |",
        "| --- | --- | --- | --- |",
        "| v1.69.0 | open | 2026-11-07 | burl-fb |",
        "| v1.68.1 | done | 2026-11-01 | Paul |",
        "| tables | open | 2026-11-14 | lane-tbl |",
        "| boards | open | 2026-11-21 | lane-brd |",
      ])
      trm_coherent(home)
    end
  end

  it "puts a row the copy added into home's new column order (C3 the other way)" do
    trm_fork do |home, cp|
      trm_copy(cp) { |c, b| trm_add(c, b, ["boards", "open", "lane-brd", "2026-11-21"]) }
      trm_swap(home, Burl::Blocks.new(home.db), 2, 3)
      home.save

      report = home.import_report(cp)
      added = report.blocks.select { |c| c.kind == "added" }
      added.size.should eq(1)
      added.first.preview.should contain("2026-11-21 | lane-brd")
      home.import_from!(cp).conflict_count.should eq(0)
      trm_lines(home).last.should eq("| boards | open | 2026-11-21 | lane-brd |")
      trm_says(home)["boards"]["Owner"].should eq("lane-brd")
      trm_coherent(home)
    end
  end

  it "keeps a cell home edited inside the moved column under its own name, asking nothing (probe C2)" do
    trm_fork do |home, cp|
      trm_copy(cp) { |c, b| trm_swap(c, b, 2, 3) }
      trm_set(home, Burl::Blocks.new(home.db), 0, "Owner", "Paul")
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      Burl::Conflicts.pending(home).should be_empty
      trm_lines(home)[2].should eq("| v1.69.0 | open | 2026-11-07 | Paul |")
      trm_coherent(home)
    end
  end

  it "keeps a cell the copy edited under its own name when home moved the column (C2 the other way)" do
    trm_fork do |home, cp|
      trm_copy(cp) { |c, b| trm_set(c, b, 0, "Owner", "Paul") }
      trm_swap(home, Burl::Blocks.new(home.db), 2, 3)
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trm_lines(home)[2].should eq("| v1.69.0 | open | 2026-11-07 | Paul |")
      trm_coherent(home)
    end
  end

  it "asks about a cell both copies changed, every side in the new order, when the copy moved the column" do
    trm_fork do |home, cp|
      row_sid = Burl::Blocks.new(home.db).of(trm_note(home).id)[4].stable_id
      trm_copy(cp) do |c, b|
        trm_swap(c, b, 2, 3)
        trm_set(c, b, 0, "Owner", "lane-tbl")
      end
      trm_set(home, Burl::Blocks.new(home.db), 0, "Owner", "Paul")
      home.save

      home.import_from!(cp).conflict_count.should eq(1)
      pending = Burl::Conflicts.pending(home)
      pending.map(&.block_stable_id).should eq([row_sid])
      # Until someone chooses, home's value sits under Owner (frame M4's
      # misalignment is what this replaces).
      trm_lines(home)[2].should eq("| v1.69.0 | open | 2026-11-07 | Paul |")

      Burl::Conflicts.resolve!(home, pending.first.id, Burl::Conflicts::Resolution::Theirs)
      trm_lines(home)[2].should eq("| v1.69.0 | open | 2026-11-07 | lane-tbl |")
      trm_coherent(home)
    end
  end

  it "asks about a cell both copies changed, and taking the copy's writes the new order, when home moved the column" do
    trm_fork do |home, cp|
      trm_copy(cp) { |c, b| trm_set(c, b, 0, "Owner", "lane-tbl") }
      home_blocks = Burl::Blocks.new(home.db)
      trm_swap(home, home_blocks, 2, 3)
      trm_set(home, home_blocks, 0, "Owner", "Paul")
      home.save

      home.import_from!(cp).conflict_count.should eq(1)
      trm_lines(home)[2].should eq("| v1.69.0 | open | 2026-11-07 | Paul |")
      pending = Burl::Conflicts.pending(home)
      # Read back out of the store, every side under the new header: the
      # conflict is Owner's cell, last in the new order (plan 1009,
      # TABLE-RESOLVE), and each side's value is the one under Owner.
      pending.first.cell.should eq(3)
      pending.first.column.should eq("Owner")
      pending.first.base_text.should eq("burl-fb")
      pending.first.mine_text.should eq("Paul")
      pending.first.theirs_text.should eq("lane-tbl")
      trm_coherent(home)
      Burl::Conflicts.resolve!(home, pending.first.id, Burl::Conflicts::Resolution::Theirs)
      # The copy's row arrived in the old order; what lands is its value
      # under Owner, not its date there.
      trm_lines(home)[2].should eq("| v1.69.0 | open | 2026-11-07 | lane-tbl |")
      trm_coherent(home)
    end
  end

  it "keeps a moved row's own spacing when it puts the row into the new order" do
    trm_fork do |home, cp|
      trm_copy(cp) { |c, b| trm_swap(c, b, 2, 3) }
      home_blocks = Burl::Blocks.new(home.db)
      lines = home_blocks.of(trm_note(home).id)
      home_blocks.insert(trm_note(home).id, "|boards|open|  lane-brd |2026-11-21|",
        after: lines[6].ordinal, before: lines[7].ordinal)
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trm_lines(home).last.should eq("|boards|open|2026-11-21|  lane-brd |")
      trm_coherent(home)
    end
  end

  # Controls: what the import did before this slice, measured by the
  # probe on master `2f5b1b23` and unchanged by it.
  it "keeps a cell edited outside the moved columns as before (probe C1)" do
    trm_fork do |home, cp|
      trm_copy(cp) { |c, b| trm_swap(c, b, 2, 3) }
      trm_set(home, Burl::Blocks.new(home.db), 0, "Status", "shipped")
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trm_lines(home)[2].should eq("| v1.69.0 | shipped | 2026-11-07 | burl-fb |")
      trm_coherent(home)
    end
  end

  it "keeps a cell between two swapped columns under its name, as before (probe C4)" do
    trm_fork do |home, cp|
      trm_copy(cp) { |c, b| trm_swap(c, b, 1, 3) }
      trm_set(home, Burl::Blocks.new(home.db), 0, "Owner", "Paul")
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trm_lines(home)[0].should eq("| Version | Due | Owner | Status |")
      trm_lines(home)[2].should eq("| v1.69.0 | 2026-11-07 | Paul | open |")
      trm_coherent(home)
    end
  end

  it "asks nothing when both copies made the same move (probe C5)" do
    trm_fork do |home, cp|
      trm_copy(cp) { |c, b| trm_swap(c, b, 2, 3) }
      trm_swap(home, Burl::Blocks.new(home.db), 2, 3)
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trm_lines(home)[0].should eq("| Version | Status | Due | Owner |")
      trm_lines(home)[2].should eq("| v1.69.0 | open | 2026-11-07 | burl-fb |")
      trm_coherent(home)
    end
  end

  # Plan 1009, TABLE-REMAP-GUARD: a move that meets another change to the
  # columns on the other copy, merged by column identity (burl-coordinator's
  # ruling, 2026-11-01; the probe's G1-G4).
  it "keeps home's column order when the copies moved the columns differently, puts the copy's rows into it, and says so (G1)" do
    trm_fork do |home, cp|
      trm_copy(cp) do |c, b|
        trm_swap(c, b, 2, 3)
        trm_add(c, b, ["boards", "open", "2026-11-21", "lane-brd"])
      end
      trm_swap(home, Burl::Blocks.new(home.db), 1, 2)
      home.save

      # The preview says so with #357's row, before anything is written.
      home.import_report(cp).blocks.map(&.kind).should contain("declined")
      result = home.import_from!(cp)
      result.conflict_count.should eq(0)
      result.reorders_declined.should eq(1)
      trm_lines(home).should eq([
        "| Version | Owner | Status | Due |",
        "| --- | --- | --- | --- |",
        "| v1.69.0 | burl-fb | open | 2026-11-07 |",
        "| v1.68.1 | Paul | done | 2026-11-01 |",
        "| tables | lane-tbl | open | 2026-11-14 |",
        "| boards | lane-brd | open | 2026-11-21 |",
      ])
      trm_coherent(home)
    end
  end

  it "counts a note once when it declined both the copy's column order and its line order" do
    trm_fork do |home, cp|
      trm_copy(cp) do |c, b|
        trm_swap(c, b, 2, 3)
        lines = b.of(trm_note(c).id)
        b.reorder(lines[6].stable_id, after: lines[3].ordinal, before: lines[4].ordinal)
      end
      home_blocks = Burl::Blocks.new(home.db)
      trm_swap(home, home_blocks, 1, 2)
      lines = home_blocks.of(trm_note(home).id)
      home_blocks.reorder(lines[4].stable_id, after: lines[6].ordinal, before: lines[7].ordinal)
      home.save

      home.import_from!(cp).reorders_declined.should eq(1)
      trm_coherent(home)
    end
  end

  it "leaves a row as written when one copy added a column and nothing moved" do
    # The control that no move means no layout: the line merge's ragged
    # row stands, byte for byte, as it did before TABLE-REMAP.
    trm_fork do |home, cp|
      trm_copy(cp) { |c, b| trm_add_column(c, b, "Notes") }
      trm_add(home, Burl::Blocks.new(home.db), ["boards", "open", "lane-brd", "2026-11-21"])
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trm_lines(home)[0].should eq("| Version | Status | Owner | Due | Notes |")
      trm_lines(home).last.should eq("| boards | open | lane-brd | 2026-11-21 |")
      trm_coherent(home)
    end
  end

  it "merges a column home added with the copy's move, every row under its names (G2)" do
    trm_fork do |home, cp|
      trm_copy(cp) { |c, b| trm_swap(c, b, 2, 3) }
      home_blocks = Burl::Blocks.new(home.db)
      trm_add_column(home, home_blocks, "Notes")
      trm_add(home, home_blocks, ["boards", "open", "lane-brd", "2026-11-21", "n"])
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trm_lines(home).should eq([
        "| Version | Status | Due | Owner | Notes |",
        "| --- | --- | --- | --- | --- |",
        "| v1.69.0 | open | 2026-11-07 | burl-fb |  |",
        "| v1.68.1 | done | 2026-11-01 | Paul |  |",
        "| tables | open | 2026-11-14 | lane-tbl |  |",
        "| boards | open | 2026-11-21 | lane-brd | n |",
      ])
      trm_coherent(home)
    end
  end

  it "merges a column the copy added with home's move, every row under its names (G3)" do
    trm_fork do |home, cp|
      trm_copy(cp) do |c, b|
        trm_add_column(c, b, "Notes")
        trm_add(c, b, ["boards", "open", "lane-brd", "2026-11-21", "n"])
      end
      trm_swap(home, Burl::Blocks.new(home.db), 2, 3)
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trm_lines(home)[0].should eq("| Version | Status | Due | Owner | Notes |")
      trm_lines(home)[2].should eq("| v1.69.0 | open | 2026-11-07 | burl-fb |  |")
      trm_lines(home).last.should eq("| boards | open | 2026-11-21 | lane-brd | n |")
      trm_coherent(home)
    end
  end

  it "keeps a column home renamed in place under its new name through the copy's move (G4)" do
    trm_fork do |home, cp|
      trm_copy(cp) { |c, b| trm_swap(c, b, 2, 3) }
      home_blocks = Burl::Blocks.new(home.db)
      header = home_blocks.of(trm_note(home).id)[2]
      home_blocks.set_text(header.stable_id, "| Version | Status | Owned by | Due |")
      trm_add(home, home_blocks, ["boards", "open", "lane-brd", "2026-11-21"])
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trm_lines(home)[0].should eq("| Version | Status | Due | Owned by |")
      trm_says(home)["boards"]["Owned by"].should eq("lane-brd")
      trm_says(home)["v1.69.0"]["Owned by"].should eq("burl-fb")
      trm_coherent(home)
    end
  end

  it "leaves a table whose columns did not move exactly as the line merge has it" do
    # A hand-aligned table, a row added at home with its own spacing, a
    # cell edited on the copy: nothing is re-spelled.
    body = <<-MD
      | Version | Status | Owner   |
      |---------|--------|---------|
      | v1.69.0 | open   | burl-fb |
      MD
    trm_fork(body) do |home, cp|
      trm_copy(cp) { |c, b| trm_set(c, b, 0, "Status", "done") }
      home_blocks = Burl::Blocks.new(home.db)
      lines = home_blocks.of(trm_note(home).id)
      home_blocks.insert(trm_note(home).id, "|boards|open|lane-brd|", after: lines[2].ordinal, before: nil)
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trm_note(home).body.should eq([
        "| Version | Status | Owner   |",
        "|---------|--------|---------|",
        "| v1.69.0 | done | burl-fb |",
        "|boards|open|lane-brd|",
      ].join('\n'))
      trm_coherent(home)
    end
  end

  # The residuals: tables `TableRemap` leaves to the line merge, where
  # column identity cannot say which cell goes where, so a row can still
  # land in the old order under a moved header (probe C3's misalignment).
  # Where a column was removed or renamed on one copy and the other moved
  # the columns, or both copies added a column of one name, Paul ruled
  # (question 1087, answer A) that home's table stands and the copy's
  # changed and added rows are kept as plain lines under it: those
  # examples say "(1087 A)". The rest each pin today's outcome, so a
  # change that lays one out shows up here.
  it "puts a row home added under its names when the copy's move also added a column" do
    trm_fork do |home, cp|
      trm_copy(cp) do |c, b|
        trm_swap(c, b, 2, 3)
        trm_add_column(c, b, "Notes")
      end
      trm_add(home, Burl::Blocks.new(home.db), ["boards", "open", "lane-brd", "2026-11-21"])
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trm_lines(home)[0].should eq("| Version | Status | Due | Owner | Notes |")
      trm_lines(home).last.should eq("| boards | open | 2026-11-21 | lane-brd |  |")
      trm_coherent(home)
    end
  end

  it "keeps home's table and the copy's rows as plain lines under it when the copy's move also removed a column (1087 A)" do
    trm_fork do |home, cp|
      trm_copy(cp) do |c, b|
        table = trm_table(c)
        lines = b.of(trm_note(c).id)
        (table.line..table.last_line).each do |i|
          cells = lines[i].text.strip.strip('|').split('|').map(&.strip)
          b.set_text(lines[i].stable_id, "| " + [cells[0], cells[3], cells[2]].join(" | ") + " |")
        end
        trm_set(c, b, 1, "Owner", "Paula")
        trm_add(c, b, ["tools", "2026-12-01", "lane-x"])
      end
      trm_add(home, Burl::Blocks.new(home.db), ["boards", "open", "lane-brd", "2026-11-21"])
      home.save

      result = home.import_from!(cp)
      result.conflict_count.should eq(0)
      result.reorders_declined.should eq(1)
      trm_lines(home).should eq([
        "| Version | Status | Owner | Due |",
        "| --- | --- | --- | --- |",
        "| v1.69.0 | open | burl-fb | 2026-11-07 |",
        "| v1.68.1 | done | Paul | 2026-11-01 |",
        "| tables | open | lane-tbl | 2026-11-14 |",
        "| boards | open | lane-brd | 2026-11-21 |",
      ])
      trm_note(home).body.split('\n')[8..].should eq([
        "",
        TRM_KEPT_SENTENCE,
        "| Version | Due | Owner |",
        "| v1.68.1 | 2026-11-01 | Paula |",
        "| tools | 2026-12-01 | lane-x |",
        "",
        "After the table.",
      ])
      trm_coherent(home)
    end
  end

  it "keeps home's table and the copy's rows as plain lines under it when home removed a column while the copy moved them (1087 A)" do
    trm_fork do |home, cp|
      trm_copy(cp) do |c, b|
        trm_swap(c, b, 2, 3)
        trm_add(c, b, ["tools", "open", "2026-12-01", "lane-x"])
      end
      home_blocks = Burl::Blocks.new(home.db)
      table = trm_table(home)
      lines = home_blocks.of(trm_note(home).id)
      (table.line..table.last_line).each do |i|
        cells = lines[i].text.strip.strip('|').split('|').map(&.strip)
        home_blocks.set_text(lines[i].stable_id, "| " + [cells[0], cells[2], cells[3]].join(" | ") + " |")
      end
      trm_add(home, home_blocks, ["boards", "lane-brd", "2026-11-21"])
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trm_lines(home).should eq([
        "| Version | Owner | Due |",
        "| --- | --- | --- |",
        "| v1.69.0 | burl-fb | 2026-11-07 |",
        "| v1.68.1 | Paul | 2026-11-01 |",
        "| tables | lane-tbl | 2026-11-14 |",
        "| boards | lane-brd | 2026-11-21 |",
      ])
      trm_note(home).body.split('\n')[8..].should eq([
        "",
        TRM_KEPT_SENTENCE,
        "| Version | Status | Due | Owner |",
        "| tools | open | 2026-12-01 | lane-x |",
        "",
        "After the table.",
      ])
      trm_coherent(home)
    end
  end

  it "leaves a row in the old order when two columns share a name (residual)" do
    body = TRM_BODY.sub("| Version | Status | Owner | Due |", "| Version | Status | Owner | Owner |")
    trm_fork(body) do |home, cp|
      trm_copy(cp) { |c, b| trm_swap(c, b, 1, 3) }
      trm_add(home, Burl::Blocks.new(home.db), ["boards", "open", "lane-brd", "2026-11-21"])
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trm_lines(home)[0].should eq("| Version | Owner | Owner | Status |")
      trm_lines(home).last.should eq("| boards | open | lane-brd | 2026-11-21 |")
      trm_coherent(home)
    end
  end

  it "leaves a row with formatting in the old order (residual)" do
    trm_fork do |home, cp|
      trm_copy(cp) { |c, b| trm_swap(c, b, 2, 3) }
      home_blocks = Burl::Blocks.new(home.db)
      lines = home_blocks.of(trm_note(home).id)
      home_blocks.insert(trm_note(home).id, "| boards | open | lane-brd | 2026-11-21 |",
        after: lines[6].ordinal, before: lines[7].ordinal,
        rich_spans: %([{"start":2,"len":6,"kind":"bold"}]))
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trm_lines(home).last.should eq("| boards | open | lane-brd | 2026-11-21 |")
      trm_coherent(home)
    end
  end

  it "leaves a row with fewer cells than columns in the old order (residual)" do
    trm_fork do |home, cp|
      trm_copy(cp) { |c, b| trm_swap(c, b, 2, 3) }
      home_blocks = Burl::Blocks.new(home.db)
      lines = home_blocks.of(trm_note(home).id)
      home_blocks.insert(trm_note(home).id, "| boards | open | lane-brd |",
        after: lines[6].ordinal, before: lines[7].ordinal)
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trm_lines(home).last.should eq("| boards | open | lane-brd |")
      trm_coherent(home)
    end
  end

  it "leaves a table inside a block quote to the line merge (residual)" do
    body = TRM_BODY.gsub(/^\|/m, "> |")
    trm_fork(body) do |home, cp|
      trm_copy(cp) do |c, b|
        lines = b.of(trm_note(c).id)
        (2..6).each do |i|
          cells = lines[i].text.lchop("> ").strip.strip('|').split('|').map(&.strip)
          cells[2], cells[3] = cells[3], cells[2]
          b.set_text(lines[i].stable_id, "> | " + cells.join(" | ") + " |")
        end
      end
      home_blocks = Burl::Blocks.new(home.db)
      lines = home_blocks.of(trm_note(home).id)
      home_blocks.insert(trm_note(home).id, "> | boards | open | lane-brd | 2026-11-21 |",
        after: lines[6].ordinal, before: lines[7].ordinal)
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trm_note(home).body.split('\n')[2].should eq("> | Version | Status | Due | Owner |")
      trm_note(home).body.split('\n')[7].should eq("> | boards | open | lane-brd | 2026-11-21 |")
      trm_coherent(home)
    end
  end

  it "keeps home's table and the copy's rows as plain lines under it when the copy's move also renamed a column (1087 A)" do
    trm_fork do |home, cp|
      trm_copy(cp) do |c, b|
        trm_swap(c, b, 2, 3)
        header = b.of(trm_note(c).id)[2]
        b.set_text(header.stable_id, "| Version | Status | Due | Owned by |")
        trm_add(c, b, ["tools", "open", "2026-12-01", "lane-x"])
      end
      trm_add(home, Burl::Blocks.new(home.db), ["boards", "open", "lane-brd", "2026-11-21"])
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      # The example in Paul's question, note 1087, no longer ends with
      # boards due "lane-brd": home's header and rows stand as home wrote them.
      trm_lines(home)[0].should eq("| Version | Status | Owner | Due |")
      trm_lines(home).last.should eq("| boards | open | lane-brd | 2026-11-21 |")
      trm_note(home).body.split('\n')[8..].should eq([
        "",
        TRM_KEPT_SENTENCE,
        "| Version | Status | Due | Owned by |",
        "| tools | open | 2026-12-01 | lane-x |",
        "",
        "After the table.",
      ])
      trm_coherent(home)
    end
  end

  it "adds no plain line twice when the same copy is imported again with one more row (1087 A)" do
    trm_fork do |home, cp|
      trm_copy(cp) do |c, b|
        trm_swap(c, b, 2, 3)
        header = b.of(trm_note(c).id)[2]
        b.set_text(header.stable_id, "| Version | Status | Due | Owned by |")
        trm_add(c, b, ["tools", "open", "2026-12-01", "lane-x"])
      end
      trm_add(home, Burl::Blocks.new(home.db), ["boards", "open", "lane-brd", "2026-11-21"])
      home.save
      home.import_from!(cp).conflict_count.should eq(0)
      trm_copy(cp) { |c, b| trm_add(c, b, ["docs", "open", "2026-12-02", "lane-y"]) }

      home.import_from!(cp).conflict_count.should eq(0)
      trm_lines(home).should eq([
        "| Version | Status | Owner | Due |",
        "| --- | --- | --- | --- |",
        "| v1.69.0 | open | burl-fb | 2026-11-07 |",
        "| v1.68.1 | done | Paul | 2026-11-01 |",
        "| tables | open | lane-tbl | 2026-11-14 |",
        "| boards | open | lane-brd | 2026-11-21 |",
      ])
      trm_note(home).body.split('\n')[8..].should eq([
        "",
        TRM_KEPT_SENTENCE,
        "| Version | Status | Due | Owned by |",
        "| tools | open | 2026-12-01 | lane-x |",
        "| docs | open | 2026-12-02 | lane-y |",
        "",
        "After the table.",
      ])
      trm_coherent(home)
    end
  end

  it "keeps home's table a table when both copies added a column of one name and one moved them (1087 A)" do
    trm_fork do |home, cp|
      trm_copy(cp) do |c, b|
        trm_swap(c, b, 2, 3)
        trm_add_column(c, b, "Notes")
      end
      home_blocks = Burl::Blocks.new(home.db)
      trm_add_column(home, home_blocks, "Notes")
      trm_add(home, home_blocks, ["boards", "open", "lane-brd", "2026-11-21", "n"])
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      # Not the header twice over a short delimiter row, as before: the
      # table is home's, and the copy changed no row of it.
      trm_lines(home).should eq([
        "| Version | Status | Owner | Due | Notes |",
        "| --- | --- | --- | --- | --- |",
        "| v1.69.0 | open | burl-fb | 2026-11-07 |  |",
        "| v1.68.1 | done | Paul | 2026-11-01 |  |",
        "| tables | open | lane-tbl | 2026-11-14 |  |",
        "| boards | open | lane-brd | 2026-11-21 | n |",
      ])
      trm_coherent(home)
    end
  end

  it "queues a table with no outer pipes line by line when a move meets an added column (residual, burl-support's L2)" do
    # A line with no closing pipe cannot gain a cell: an empty last cell
    # after a final `|` is read as the closing delimiter, not a cell. So
    # `TableSource.layout` refuses, and every line both copies changed
    # asks, each in its own order.
    body = <<-MD
      Release tracker

      Version | Status | Owner | Due
      --- | --- | --- | ---
      v1.69.0 | open | burl-fb | 2026-11-07
      v1.68.1 | done | Paul | 2026-11-01

      After the table.
      MD
    trm_fork(body) do |home, cp|
      trm_copy(cp) do |c, b|
        lines = b.of(trm_note(c).id)
        (2..5).each do |i|
          cells = lines[i].text.split('|').map(&.strip)
          cells[2], cells[3] = cells[3], cells[2]
          b.set_text(lines[i].stable_id, cells.join(" | "))
        end
      end
      home_blocks = Burl::Blocks.new(home.db)
      lines = home_blocks.of(trm_note(home).id)
      ["Prio", "---", "P-0", "P-1"].each_with_index do |cell, i|
        home_blocks.set_text(lines[i + 2].stable_id, "#{lines[i + 2].text} | #{cell}")
      end
      home.save

      home.import_from!(cp).conflict_count.should eq(3)
      trm_coherent(home)
    end
  end

  it "puts a row the other copy added under its names when a column was inserted before the last (TABLE-HEADER, burl-support's F1)" do
    trm_fork do |home, cp|
      trm_copy(cp) do |c, b|
        table = trm_table(c)
        lines = b.of(trm_note(c).id)
        (table.line..table.last_line).each do |i|
          cells = lines[i].text.strip.strip('|').split('|').map(&.strip)
          cells.insert(2, i == table.line ? "Notes" : (i == table.line + 1 ? "---" : ""))
          b.set_text(lines[i].stable_id, "| " + cells.join(" | ") + " |")
        end
      end
      trm_add(home, Burl::Blocks.new(home.db), ["boards", "open", "lane-brd", "2026-11-21"])
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trm_lines(home)[0].should eq("| Version | Status | Notes | Owner | Due |")
      trm_says(home)["boards"].should eq({"Version" => "boards", "Status" => "open", "Notes" => "", "Owner" => "lane-brd", "Due" => "2026-11-21"})
      trm_coherent(home)
    end
  end

  it "puts a row the copy added under its names when home inserted a column before the last (TABLE-HEADER, burl-support's F1)" do
    trm_fork do |home, cp|
      trm_copy(cp) { |c, b| trm_add(c, b, ["boards", "open", "lane-brd", "2026-11-21"]) }
      home_blocks = Burl::Blocks.new(home.db)
      table = trm_table(home)
      lines = home_blocks.of(trm_note(home).id)
      (table.line..table.last_line).each do |i|
        cells = lines[i].text.strip.strip('|').split('|').map(&.strip)
        cells.insert(2, i == table.line ? "Notes" : (i == table.line + 1 ? "---" : ""))
        home_blocks.set_text(lines[i].stable_id, "| " + cells.join(" | ") + " |")
      end
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trm_says(home)["boards"].should eq({"Version" => "boards", "Status" => "open", "Notes" => "", "Owner" => "lane-brd", "Due" => "2026-11-21"})
      trm_coherent(home)
    end
  end

  # A name that repeats cannot say which cell goes where. Laid out by
  # name anyway, `| a1 | a2 | b |` would write a1 under both `A`
  # columns on every side, the merge would agree with itself, and a2
  # would be gone without a question (burl-support's shape).
  it "leaves a table with a repeated header name to the line merge, so no cell is lost (TABLE-HEADER)" do
    body = <<-MD
      Pairs

      | A | A | B |
      | --- | --- | --- |
      | a1 | a2 | b |

      After the table.
      MD
    trm_fork(body) do |home, cp|
      trm_copy(cp) do |c, b|
        trm_add_column(c, b, "C")
        row = b.of(trm_note(c).id)[4]
        b.set_text(row.stable_id, "| a1 | a2 | b3 |  |")
      end
      row = Burl::Blocks.new(home.db).of(trm_note(home).id)[4]
      Burl::Blocks.new(home.db).set_text(row.stable_id, "| a1 | a2 | b2 |")
      home.save

      # A pin of the outcome, not of one guard: base's own repeated name
      # is turned away before any layout, by `.plan`, and again by
      # `.identities`, which finds base's second `A` missing from the
      # copy. The guards that matter are the next example's.
      home.import_from!(cp).conflict_count.should eq(1)
      trm_note(home).body.should contain("| a1 | a2 | b2 |")
      trm_coherent(home)
    end
  end

  # `identities` reads a column by the first base column of its name, so
  # a copy's column named like an existing one would be taken for that
  # column twice, and the table laid out with one cell written into two
  # columns. Left to the line merge, the row asks whole.
  it "leaves a table to the line merge when a copy adds a column named like an existing one (TABLE-HEADER)" do
    trm_fork do |home, cp|
      trm_copy(cp) do |c, b|
        trm_add_column(c, b, "Status")
        trm_set(c, b, 0, "Owner", "lane-tbl")
      end
      trm_set(home, Burl::Blocks.new(home.db), 0, "Owner", "Paul")
      home.save

      home.import_from!(cp).conflict_count.should eq(1)
      trm_lines(home)[2].should eq("| v1.69.0 | open | Paul | 2026-11-07 |")
      trm_coherent(home)
    end
  end

  it "asks about a row home split out of the table rather than laying it out (burl-support's Q3)" do
    trm_fork do |home, cp|
      trm_copy(cp) { |c, b| trm_swap(c, b, 2, 3) }
      home_blocks = Burl::Blocks.new(home.db)
      lines = home_blocks.of(trm_note(home).id)
      home_blocks.insert(trm_note(home).id, "", after: lines[5].ordinal, before: lines[6].ordinal)
      trm_set(home, home_blocks, 1, "Owner", "Paul")
      home_blocks.set_text(lines[6].stable_id, "| tables | open | HOMEOWNER | 2026-11-14 |")
      home.save

      home.import_from!(cp).conflict_count.should eq(1)
      Burl::Conflicts.pending(home).first.block_stable_id.should eq(lines[6].stable_id)
      trm_coherent(home)
    end
  end
end
