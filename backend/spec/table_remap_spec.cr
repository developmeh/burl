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
      # Read back out of the store, every side under the new header.
      pending.first.base_text.should eq("| v1.69.0 | open | 2026-11-07 | burl-fb |")
      pending.first.mine_text.should eq("| v1.69.0 | open | 2026-11-07 | Paul |")
      pending.first.theirs_text.should eq("| v1.69.0 | open | 2026-11-07 | lane-tbl |")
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

  it "queues the header and moves no row when the copies moved the columns differently (residual)" do
    trm_fork do |home, cp|
      header_sid = Burl::Blocks.new(home.db).of(trm_note(home).id)[2].stable_id
      trm_copy(cp) do |c, b|
        trm_swap(c, b, 2, 3)
        trm_add(c, b, ["boards", "open", "2026-11-21", "lane-brd"])
      end
      trm_swap(home, Burl::Blocks.new(home.db), 1, 2)
      home.save

      result = home.import_from!(cp)
      Burl::Conflicts.pending(home).map(&.block_stable_id).should contain(header_sid)
      # Neither order is the table's yet, so the copy's row arrives as
      # the copy wrote it.
      trm_lines(home).last.should eq("| boards | open | 2026-11-21 | lane-brd |")
      result.conflict_count.should be > 0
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

  # The residuals: tables `TableRemap` leaves to the line merge, where a
  # row home added still lands in the old order under the copy's new
  # header (probe C3's misalignment). Each pins today's outcome, so a
  # change that remaps one shows up here, and column drag must refuse or
  # warn wherever one applies (plan 1009, slice 11).
  it "leaves a row in the old order when the move also added a column (residual)" do
    trm_fork do |home, cp|
      trm_copy(cp) do |c, b|
        trm_swap(c, b, 2, 3)
        table = trm_table(c)
        lines = b.of(trm_note(c).id)
        (table.line..table.last_line).each do |i|
          cell = i == table.line ? "Notes" : (i == table.line + 1 ? "---" : "")
          b.set_text(lines[i].stable_id, "#{lines[i].text} #{cell} |")
        end
      end
      trm_add(home, Burl::Blocks.new(home.db), ["boards", "open", "lane-brd", "2026-11-21"])
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trm_lines(home)[0].should eq("| Version | Status | Due | Owner | Notes |")
      trm_lines(home).last.should eq("| boards | open | lane-brd | 2026-11-21 |")
      trm_coherent(home)
    end
  end

  it "leaves a row in the old order when the other copy added a column (residual)" do
    trm_fork do |home, cp|
      trm_copy(cp) { |c, b| trm_swap(c, b, 2, 3) }
      home_blocks = Burl::Blocks.new(home.db)
      table = trm_table(home)
      lines = home_blocks.of(trm_note(home).id)
      (table.line..table.last_line).each do |i|
        cell = i == table.line ? "Notes" : (i == table.line + 1 ? "---" : "")
        home_blocks.set_text(lines[i].stable_id, "#{lines[i].text} #{cell} |")
      end
      trm_add(home, home_blocks, ["boards", "open", "lane-brd", "2026-11-21", ""])
      home.save

      home.import_from!(cp)
      trm_lines(home).last.should eq("| boards | open | lane-brd | 2026-11-21 |  |")
      trm_coherent(home)
    end
  end

  it "leaves a row in the old order when the move also removed a column (residual)" do
    trm_fork do |home, cp|
      trm_copy(cp) do |c, b|
        table = trm_table(c)
        lines = b.of(trm_note(c).id)
        (table.line..table.last_line).each do |i|
          cells = lines[i].text.strip.strip('|').split('|').map(&.strip)
          b.set_text(lines[i].stable_id, "| " + [cells[0], cells[3], cells[2]].join(" | ") + " |")
        end
      end
      trm_add(home, Burl::Blocks.new(home.db), ["boards", "open", "lane-brd", "2026-11-21"])
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trm_lines(home)[0].should eq("| Version | Due | Owner |")
      trm_lines(home).last.should eq("| boards | open | lane-brd | 2026-11-21 |")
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

  it "moves nothing when the move also renamed a column (residual)" do
    trm_fork do |home, cp|
      trm_copy(cp) do |c, b|
        trm_swap(c, b, 2, 3)
        header = b.of(trm_note(c).id)[2]
        b.set_text(header.stable_id, "| Version | Status | Due | Owned by |")
      end
      trm_add(home, Burl::Blocks.new(home.db), ["boards", "open", "lane-brd", "2026-11-21"])
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trm_lines(home).last.should eq("| boards | open | lane-brd | 2026-11-21 |")
      trm_coherent(home)
    end
  end
end
