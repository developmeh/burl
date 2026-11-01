require "./spec_helper"

# Plan 1009, TABLE-DRAG: a table row dragged to another place is one line
# of the note moved, keeping its identity, so an import merges it as it
# merges any line moved. Measured here on two copies, with the row moved
# by `Blocks#reorder`, the write that keeps a line's stable id, as the
# app's body save does for a moved line. The costs Paul ruled on (review
# 1057, item 1) were first measured by a throwaway probe of the same
# cases; this file keeps them.

private TDM_BODY = <<-MD
  Release tracker

  | Version | Status | Owner | Due |
  | --- | --- | --- | --- |
  | v1.69.0 | open | burl-fb | 2026-11-07 |
  | v1.68.1 | done | Paul | 2026-11-01 |
  | tables | open | lane-tbl | 2026-11-14 |

  After the table.
  MD

private TDM_TITLE  = "Releases"
private TDM_DEVICE = "laptop-copy"

private def with_tdm_fork(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      Burl::Notes.new(home.db).create(nil, TDM_TITLE, body: TDM_BODY)
      home.save
      home.publish_copy_to(copy_path)
      yield home, copy_path
    end
  end
end

private def tdm_note(db : Burl::Database) : Burl::Note
  Burl::Notes.new(db.db).all.find { |n| n.title == TDM_TITLE } || raise "no table note"
end

private def tdm_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy, Burl::Blocks.new(copy.db, device_id: TDM_DEVICE)
  ensure
    copy.save
    copy.close
  end
end

# Moves body row *from* (0-based among the table's three body rows) to
# sit after body row *after* of the others (-1: first), keeping its id.
private def tdm_move_row(db : Burl::Database, blocks : Burl::Blocks, from : Int32, after : Int32)
  lines = blocks.of(tdm_note(db).id)
  body = (4..6).map { |i| lines[i] }
  moving = body[from]
  rest = body.reject { |b| b.stable_id == moving.stable_id }
  prev = after < 0 ? lines[3] : rest[after]
  idx = lines.index { |b| b.stable_id == prev.stable_id }.not_nil!
  nxt = lines[(idx + 1)..].find { |b| b.stable_id != moving.stable_id }
  blocks.reorder(moving.stable_id, after: prev.ordinal, before: nxt.try(&.ordinal))
end

private def tdm_set_cell(db : Burl::Database, blocks : Burl::Blocks, row : Int32, column : String, text : String)
  note = tdm_note(db)
  edit = BurlMd.set_cell(note.body, BurlMd.tables(note.body).first, row, column, text)
  blocks.set_text(blocks.of(note.id)[edit.line].stable_id, edit.after)
end

# The body rows' first cells, in the note's order.
private def tdm_rows(db : Burl::Database) : Array(String)
  BurlMd.tables(tdm_note(db).body).first.rows.map(&.cells.first)
end

private def tdm_row_ids(db : Burl::Database) : Hash(String, String)
  blocks = Burl::Blocks.new(db.db).of(tdm_note(db).id)
  BurlMd.tables(tdm_note(db).body).first.rows.to_h { |r| {r.cells.first, blocks[r.line].stable_id} }
end

describe "a table row dragged on one copy (plan 1009, TABLE-DRAG)" do
  it "lands at home when only the copy moved it, keeping its identity" do
    with_tdm_fork do |home, copy_path|
      ids = tdm_row_ids(home)
      tdm_copy(copy_path) { |copy, blocks| tdm_move_row(copy, blocks, 2, -1) }
      result = home.import_from!(copy_path)
      result.conflict_count.should eq(0)
      result.reorders_declined.should eq(0)
      tdm_rows(home).should eq(["tables", "v1.69.0", "v1.68.1"])
      tdm_row_ids(home).should eq(ids)
    end
  end

  it "keeps home's order, reporting the copy's, when both copies moved rows" do
    with_tdm_fork do |home, copy_path|
      tdm_copy(copy_path) { |copy, blocks| tdm_move_row(copy, blocks, 2, -1) }
      tdm_move_row(home, Burl::Blocks.new(home.db), 0, 1)
      home.save
      result = home.import_from!(copy_path)
      result.conflict_count.should eq(0)
      result.reorders_declined.should eq(1)
      tdm_rows(home).should eq(["v1.68.1", "tables", "v1.69.0"])
    end
  end

  it "keeps a cell edited at home in the row the copy moved, and asks nothing" do
    with_tdm_fork do |home, copy_path|
      tdm_copy(copy_path) { |copy, blocks| tdm_move_row(copy, blocks, 2, -1) }
      tdm_set_cell(home, Burl::Blocks.new(home.db), 2, "Owner", "Paul")
      home.save
      home.import_from!(copy_path).conflict_count.should eq(0)
      tdm_rows(home).should eq(["tables", "v1.69.0", "v1.68.1"])
      BurlMd.tables(tdm_note(home).body).first.rows.first.cells.should eq(["tables", "open", "Paul", "2026-11-14"])
    end
  end

  it "keeps a row added at home while the copy moved one" do
    with_tdm_fork do |home, copy_path|
      tdm_copy(copy_path) { |copy, blocks| tdm_move_row(copy, blocks, 2, -1) }
      note = tdm_note(home)
      ins = BurlMd.add_row(note.body, BurlMd.tables(note.body).first, ["boards", "open", "lane-brd", "2026-11-21"])
      blocks = Burl::Blocks.new(home.db)
      lines = blocks.of(note.id)
      blocks.insert(note.id, ins.text, after: lines[ins.after].ordinal, before: lines[ins.after + 1]?.try(&.ordinal))
      home.save
      home.import_from!(copy_path).conflict_count.should eq(0)
      tdm_rows(home).should eq(["tables", "v1.69.0", "v1.68.1", "boards"])
    end
  end
end
