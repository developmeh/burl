require "./spec_helper"

# Plan 1009's TABLE-REMAP-REMOVED: one copy removed a table column while
# the other copy wrote in it. Paul ruled B on review 1611 (*"B: ask; a
# conflict for each row, and a new kind of conflict for an added row"*):
# the import asks about each row whose cell in the removed column the
# other copy changed, and never fuses or drops that text.
#
# Built here: the whole-row conflict for a row both copies hold (probes
# X2, X6 and H1); the layout of a row the other copy added with nothing in
# the removed column (X3 with an empty cell); and, as review 1823's frames
# N1 and N2 draw it, the cell conflict for an added row with text in it.
#
# Every edit is written with `Blocks#set_text` or `Blocks#insert`, the
# editor-shaped writes that keep a line's identity, on both sides.

private TRR_BODY = <<-MD
  Release tracker

  | Version | Status | Notes | Due |
  | --- | --- | --- | --- |
  | v1.69.0 | open |  | 2026-11-07 |
  | v1.68.1 | done |  | 2026-11-01 |
  | tables | open |  | 2026-11-14 |

  After the table.
  MD

private TRR_TITLE  = "Releases"
private TRR_DEVICE = "laptop-copy"

private def trr_fork(body : String = TRR_BODY, &)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      Burl::Notes.new(home.db).create(nil, TRR_TITLE, body: body)
      home.save
      home.publish_copy_to(copy_path)
      yield home, copy_path
    end
  end
end

private def trr_note(db : Burl::Database) : Burl::Note
  Burl::Notes.new(db.db).all.find { |n| n.title == TRR_TITLE } || raise "no table note"
end

private def trr_table(db : Burl::Database) : BurlMd::Table
  tables = BurlMd.tables(trr_note(db).body)
  tables.size.should eq(1)
  tables.first
end

private def trr_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy, Burl::Blocks.new(copy.db, device_id: TRR_DEVICE)
  ensure
    copy.save
    copy.close
  end
end

# Removes column *at* from every line of the table, header and delimiter
# row included, as a hand edit in the source view would.
private def trr_remove(db : Burl::Database, blocks : Burl::Blocks, at : Int32)
  table = trr_table(db)
  lines = blocks.of(trr_note(db).id)
  (table.line..table.last_line).each do |i|
    cells = lines[i].text.strip.strip('|').split('|').map(&.strip)
    cells.delete_at(at)
    blocks.set_text(lines[i].stable_id, "| " + cells.join(" | ") + " |")
  end
end

private def trr_set(db : Burl::Database, blocks : Burl::Blocks, row : Int32, column : String, text : String)
  note = trr_note(db)
  edit = BurlMd.set_cell(note.body, trr_table(db), row, column, text)
  block = blocks.of(note.id)[edit.line]
  block.text.should eq(edit.before)
  blocks.set_text(block.stable_id, edit.after)
end

private def trr_add(db : Burl::Database, blocks : Burl::Blocks, cells : Array(String))
  note = trr_note(db)
  ins = BurlMd.add_row(note.body, trr_table(db), cells)
  lines = blocks.of(note.id)
  lines[ins.after].text.should eq(ins.before)
  blocks.insert(note.id, ins.text, after: lines[ins.after].ordinal, before: lines[ins.after + 1]?.try(&.ordinal))
end

private def trr_lines(db : Burl::Database) : Array(String)
  table = trr_table(db)
  trr_note(db).body.split('\n')[table.line..table.last_line]
end

# The stable id of the table's row *i* (0 is the first body row).
private def trr_row_sid(db : Burl::Database, i : Int32) : String
  Burl::Blocks.new(db.db).of(trr_note(db).id)[trr_table(db).rows[i].line].stable_id
end

private def trr_coherent(db : Burl::Database)
  db.merkle.consistent?.should be_true
  Burl::Blocks.new(db.db).consistent?.should be_true
  dangling_object_refs(db).should be_empty
end

describe "Import: a table column one copy removed while the other wrote in it" do
  it "asks about the row when the copy removed an empty column and home typed into it (X6)" do
    trr_fork do |home, cp|
      trr_copy(cp) { |c, b| trr_remove(c, b, 2) }
      trr_set(home, Burl::Blocks.new(home.db), 0, "Notes", "ship it")
      home.save
      row = trr_row_sid(home, 0)

      home.import_from!(cp).conflict_count.should eq(1)
      pending = Burl::Conflicts.pending(home)
      pending.map(&.block_stable_id).should eq([row])
      # Nothing fused: home's row is still the line home wrote.
      trr_lines(home)[2].should eq("| v1.69.0 | open | ship it | 2026-11-07 |")
      trr_lines(home).none?(&.includes?("ship it2026")).should be_true
      trr_coherent(home)
    end
  end

  it "asks about the row when home removed an empty column and the copy typed into it (H1)" do
    trr_fork do |home, cp|
      trr_copy(cp) { |c, b| trr_set(c, b, 0, "Notes", "ship it") }
      trr_remove(home, Burl::Blocks.new(home.db), 2)
      home.save
      row = trr_row_sid(home, 0)

      home.import_from!(cp).conflict_count.should eq(1)
      Burl::Conflicts.pending(home).map(&.block_stable_id).should eq([row])
      trr_lines(home)[2].should eq("| v1.69.0 | open | 2026-11-07 |")
      trr_coherent(home)
    end
  end

  it "asks about each row the other copy wrote in, and only those" do
    trr_fork do |home, cp|
      trr_copy(cp) { |c, b| trr_remove(c, b, 2) }
      hb = Burl::Blocks.new(home.db)
      trr_set(home, hb, 0, "Notes", "ship it")
      trr_set(home, hb, 2, "Notes", "late")
      home.save
      rows = [trr_row_sid(home, 0), trr_row_sid(home, 2)]

      home.import_from!(cp).conflict_count.should eq(2)
      Burl::Conflicts.pending(home).map(&.block_stable_id).sort!.should eq(rows.sort)
      # The untouched row took the copy's removal.
      trr_lines(home)[3].should eq("| v1.68.1 | done | 2026-11-01 |")
    end
  end

  it "asks when a cell in a removed column that held text was changed on the other copy (X2, today's whole-row ask)" do
    body = TRR_BODY.sub("| v1.69.0 | open |  |", "| v1.69.0 | open | draft |")
    trr_fork(body) do |home, cp|
      trr_copy(cp) { |c, b| trr_remove(c, b, 2) }
      trr_set(home, Burl::Blocks.new(home.db), 0, "Notes", "final")
      home.save

      home.import_from!(cp).conflict_count.should eq(1)
    end
  end

  it "takes the removal and asks nothing when the other copy edited another cell (X1)" do
    trr_fork do |home, cp|
      trr_copy(cp) { |c, b| trr_remove(c, b, 2) }
      trr_set(home, Burl::Blocks.new(home.db), 0, "Status", "done")
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trr_lines(home)[2].should eq("| v1.69.0 | done | 2026-11-07 |")
      trr_coherent(home)
    end
  end

  it "takes the removal and asks nothing when nobody wrote in the column" do
    trr_fork do |home, cp|
      trr_copy(cp) { |c, b| trr_remove(c, b, 2) }
      home.import_from!(cp).conflict_count.should eq(0)
      trr_lines(home)[0].should eq("| Version | Status | Due |")
    end
  end

  it "asks nothing when no column was removed and a cell is typed into on one copy" do
    trr_fork do |home, cp|
      trr_copy(cp) { |c, b| trr_set(c, b, 0, "Notes", "ship it") }
      home.import_from!(cp).conflict_count.should eq(0)
      trr_lines(home)[2].should eq("| v1.69.0 | open | ship it | 2026-11-07 |")
    end
  end

  it "puts a row the other copy added, with nothing in the removed column, under its own names (X3, empty cell)" do
    trr_fork do |home, cp|
      trr_copy(cp) { |c, b| trr_remove(c, b, 2) }
      trr_add(home, Burl::Blocks.new(home.db), ["docs", "open", "", "2026-11-28"])
      home.save

      home.import_from!(cp).conflict_count.should eq(0)
      trr_lines(home)[0].should eq("| Version | Status | Due |")
      trr_table(home).rows.last.cells.should eq(["docs", "open", "2026-11-28"])
      trr_coherent(home)
    end
  end

  # The conflict for an added row with text in a removed column, as
  # review 1823's frames N1 and N2 draw it and Paul answered A there
  # (*"A: the text becomes one extra unnamed cell on that row; the other
  # side drops it (recommended)"*): the row joins the table under its own
  # columns and one cell conflict, about the removed column, waits.
  describe "a row added with text in a removed column" do
    it "joins the table under its own names and asks about the text when home added it (N1)" do
      trr_fork do |home, cp|
        trr_copy(cp) { |c, b| trr_remove(c, b, 2) }
        trr_add(home, Burl::Blocks.new(home.db), ["docs", "open", "Paul", "2026-11-28"])
        home.save

        home.import_from!(cp).conflict_count.should eq(1)
        trr_table(home).rows.last.cells.should eq(["docs", "open", "2026-11-28"])
        pending = Burl::Conflicts.pending(home)
        pending.size.should eq(1)
        p = pending.first
        p.column.should eq("Notes")
        p.row_label.should eq("docs")
        p.base_text.should eq("(the row is new)")
        p.mine_text.should eq("Paul")
        p.theirs_text.should eq("(no Notes column)")
        trr_coherent(home)
      end
    end

    it "asks the same when the copy added it and home removed the column (N2)" do
      trr_fork do |home, cp|
        trr_copy(cp) { |c, b| trr_add(c, b, ["docs", "open", "Paul", "2026-11-28"]) }
        trr_remove(home, Burl::Blocks.new(home.db), 2)
        home.save

        home.import_from!(cp).conflict_count.should eq(1)
        trr_table(home).rows.last.cells.should eq(["docs", "open", "2026-11-28"])
        p = Burl::Conflicts.pending(home).first
        p.column.should eq("Notes")
        p.mine_text.should eq("(no Notes column)")
        p.theirs_text.should eq("Paul")
        trr_coherent(home)
      end
    end

    it "writes the text as one extra cell when the side holding it is chosen (N1: Keep mine)" do
      trr_fork do |home, cp|
        trr_copy(cp) { |c, b| trr_remove(c, b, 2) }
        trr_add(home, Burl::Blocks.new(home.db), ["docs", "open", "Paul", "2026-11-28"])
        home.save
        home.import_from!(cp)

        Burl::Conflicts.resolve!(home, Burl::Conflicts.pending(home).first.id, Burl::Conflicts::Resolution::Mine)
        trr_table(home).rows.last.cells.should eq(["docs", "open", "2026-11-28", "Paul"])
        Burl::Conflicts.pending(home).should be_empty
        trr_coherent(home)
      end
    end

    it "drops the text when the other side is chosen (N1: Take theirs)" do
      trr_fork do |home, cp|
        trr_copy(cp) { |c, b| trr_remove(c, b, 2) }
        trr_add(home, Burl::Blocks.new(home.db), ["docs", "open", "Paul", "2026-11-28"])
        home.save
        home.import_from!(cp)

        Burl::Conflicts.resolve!(home, Burl::Conflicts.pending(home).first.id, Burl::Conflicts::Resolution::Theirs)
        trr_table(home).rows.last.cells.should eq(["docs", "open", "2026-11-28"])
        Burl::Conflicts.pending(home).should be_empty
      end
    end

    it "writes the text when the copy holds it and Take theirs is chosen (N2), and drops it for Keep mine" do
      trr_fork do |home, cp|
        trr_copy(cp) { |c, b| trr_add(c, b, ["docs", "open", "Paul", "2026-11-28"]) }
        trr_remove(home, Burl::Blocks.new(home.db), 2)
        home.save
        home.import_from!(cp)

        Burl::Conflicts.resolve!(home, Burl::Conflicts.pending(home).first.id, Burl::Conflicts::Resolution::Theirs)
        trr_table(home).rows.last.cells.should eq(["docs", "open", "2026-11-28", "Paul"])
      end
      trr_fork do |home, cp|
        trr_copy(cp) { |c, b| trr_add(c, b, ["docs", "open", "Paul", "2026-11-28"]) }
        trr_remove(home, Burl::Blocks.new(home.db), 2)
        home.save
        home.import_from!(cp)

        Burl::Conflicts.resolve!(home, Burl::Conflicts.pending(home).first.id, Burl::Conflicts::Resolution::Mine)
        trr_table(home).rows.last.cells.should eq(["docs", "open", "2026-11-28"])
      end
    end

    it "writes what is typed as the extra cell for Edit..." do
      trr_fork do |home, cp|
        trr_copy(cp) { |c, b| trr_remove(c, b, 2) }
        trr_add(home, Burl::Blocks.new(home.db), ["docs", "open", "Paul", "2026-11-28"])
        home.save
        home.import_from!(cp)

        Burl::Conflicts.resolve!(home, Burl::Conflicts.pending(home).first.id,
          Burl::Conflicts::Resolution::Edited, "Paul, then Sam")
        trr_table(home).rows.last.cells.should eq(["docs", "open", "2026-11-28", "Paul, then Sam"])
      end
    end

    it "asks nothing when the cell in the removed column is empty, and when no column was removed" do
      trr_fork do |home, cp|
        trr_add(home, Burl::Blocks.new(home.db), ["docs", "open", "Paul", "2026-11-28"])
        home.save
        home.import_from!(cp).conflict_count.should eq(0)
        trr_table(home).rows.last.cells.should eq(["docs", "open", "Paul", "2026-11-28"])
      end
    end
  end
end
