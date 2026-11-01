require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 1009, TABLE-DRAG, through the app: a row dragged by its handle
# moves one line of the note, keeping its identity; a filtered table's
# drop lands right after the drawn row above; a sorted table's handle
# does not drag; Esc, and a drop beside the row itself, write nothing.
class Burl::UI::App
  def tda_select!(id : Int64) : Nil
    @tree.replace_items(@notes.all)
    @tree.select_item(id)
    sync_body_to_selection!
  end

  def tda_step(step : String) : Nil
    run_script(step)
  end

  def tda_drawn : Array(String)
    (structured_body_lines || [] of StyledLine).map { |line| line.spans.map(&.text).join }
  end

  def tda_dragging? : Bool
    table_row_dragging?
  end

  # Another program's write, as an assistant's over MCP lands: the note's
  # rows written, then the open buffer reloaded from them.
  def tda_reload! : Nil
    reload_from_disk!
  end

  # One frame of the real mouse, with no button down: what every frame of
  # a scripted render sees.
  def tda_mouse_frame! : Nil
    handle_table_row_mouse(0, 0)
  end
end

# The note's table rows (header and delimiter excluded), by first cell.
private def tda_rows(notes : Burl::Notes, id : Int64) : Array(String)
  notes.find(id).not_nil!.body.split('\n').select(&.starts_with?("| ")).map { |l| l.split('|')[1].strip }
    .reject { |c| c == "Version" || c == "---" }
end

private TDA_BODY = <<-MD
# Release tracker

| Version | Status | Owner | Due |
| --- | --- | --- | --- |
| v1.69.0 | open | burl-fb | 2026-11-07 |
| v1.68.1 | done | Paul | 2026-11-01 |
| tables | open | lane-tbl | 2026-11-14 |
| boards | blocked | lane-brd | 2026-11-21 |

after
MD

# A row's handle by its first cell's ordinal: header is row 0, so body
# row k (1-based) is k * 4 in this four-column table.
private def tda_row(k : Int32) : Int32
  k * 4
end

private def with_tda_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Release tracker", TDA_BODY, format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.tda_select!(note.id)
        yield app, notes, note.id
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# The note's body rows, by their first cell, in the note's order.
private def tda_order(notes : Burl::Notes, id : Int64) : Array(String)
  notes.find(id).not_nil!.body.split('\n')[4, 4].map { |l| l.split('|')[1].strip }
end

# Each body row's block identity, by its first cell.
private def tda_ids(notes : Burl::Notes, id : Int64) : Hash(String, String)
  notes.blocks.of(id)[4, 4].to_h { |b| {b.text.split('|')[1].strip, b.stable_id} }
end

describe "dragging a table's row (plan 1009, TABLE-DRAG)" do
  it "shows the handle on the hovered row only (frame D1)" do
    with_tda_app do |app, _notes, _id|
      app.tda_step("table-row-hover:#{tda_row(3)}")
      # The handle is a span of its own, after the row's cells in the line.
      app.tda_drawn.should contain("tablesopenlane-tbl2026-11-14::")
      app.tda_drawn.should contain("v1.69.0openburl-fb2026-11-07")
      app.tda_drawn.count(&.includes?("::")).should eq(1)
    end
  end

  it "moves one line, keeping its identity, and writes nothing else (frames D2, D3)" do
    with_tda_app do |app, notes, id|
      ids = tda_ids(notes, id)
      body = notes.find(id).not_nil!.body
      app.tda_drawn
      app.tda_step("table-row-drag-hover:#{tda_row(3)}:0")
      app.tda_drawn.should contain(%(moving 1 row above "v1.69.0" - release to drop, Esc to cancel))
      tda_order(notes, id).should eq(["v1.69.0", "v1.68.1", "tables", "boards"])

      app.tda_step("table-row-drag:#{tda_row(3)}:0")
      tda_order(notes, id).should eq(["tables", "v1.69.0", "v1.68.1", "boards"])
      tda_ids(notes, id).should eq(ids)
      lines = body.split('\n')
      moved = lines.delete_at(6)
      lines.insert(4, moved)
      notes.find(id).not_nil!.body.should eq(lines.join('\n'))
      app.tda_dragging?.should be_false
    end
  end

  it "moves a row down to below the last" do
    with_tda_app do |app, notes, id|
      app.tda_step("table-row-drag:#{tda_row(1)}:4")
      tda_order(notes, id).should eq(["v1.68.1", "tables", "boards", "v1.69.0"])
    end
  end

  it "writes nothing for a drop either side of the row itself" do
    with_tda_app do |app, notes, id|
      before = notes.find(id).not_nil!.body
      app.tda_step("table-row-drag:#{tda_row(2)}:1")
      app.tda_step("table-row-drag:#{tda_row(2)}:2")
      notes.find(id).not_nil!.body.should eq(before)
    end
  end

  it "lands a filtered table's drop right after the drawn row above it" do
    with_tda_app do |app, notes, id|
      app.tda_step(Burl::UI::App.table_filter_action(0))
      app.tda_step("type:open")
      app.tda_step("table-filter-leave")
      # Drawn: v1.69.0 and tables; v1.68.1 is hidden between them.
      app.tda_step("table-row-drag:#{tda_row(1)}:2")
      tda_order(notes, id).should eq(["v1.68.1", "tables", "v1.69.0", "boards"])
    end
  end

  it "does not drag while sorted, greys the handle and says why (frame D6)" do
    with_tda_app do |app, notes, id|
      before = notes.find(id).not_nil!.body
      app.tda_step(Burl::UI::App.table_sort_action(3, Burl::UI::TableView::Direction::Rising))
      app.tda_step("table-row-hover:#{tda_row(3)}")
      app.tda_drawn.should contain("rows move in the note's order: clear the sort to drag one")
      app.tda_step("table-row-drag-hover:#{tda_row(3)}:0")
      app.tda_dragging?.should be_false
      app.tda_step("table-row-drag:#{tda_row(3)}:0")
      notes.find(id).not_nil!.body.should eq(before)
    end
  end

  it "moves the row it was holding when a row is written above it mid-drag" do
    # burl-support's T1: keyed by position, the drop moved v1.68.1, which
    # had slid into "tables"' place.
    with_tda_app do |app, notes, id|
      app.tda_step("table-row-drag-hover:#{tda_row(3)}:0")
      blocks = notes.blocks
      lines = blocks.of(id)
      blocks.insert(id, "| hotfix | open | Paul | 2026-11-30 |", after: lines[3].ordinal, before: lines[4].ordinal)
      app.tda_reload!
      app.tda_drawn
      app.tda_step("table-row-drop:0")
      tda_rows(notes, id).should eq(["tables", "hotfix", "v1.69.0", "v1.68.1", "boards"])
    end
  end

  it "drops nothing in another note when the drag is carried there" do
    # burl-support's T2: the drag survived a note switch and dropped into
    # the other note's table.
    with_tda_app do |app, notes, id|
      other = notes.create(nil, "Other tracker", TDA_BODY, format: "markdown")
      app.tda_step("table-row-drag-hover:#{tda_row(3)}:0")
      app.tda_select!(other.id)
      app.tda_drawn
      app.tda_step("table-row-drop:0")
      tda_rows(notes, other.id).should eq(["v1.69.0", "v1.68.1", "tables", "boards"])
      tda_rows(notes, id).should eq(["v1.69.0", "v1.68.1", "tables", "boards"])
      app.tda_dragging?.should be_false
    end
  end

  it "keeps a scripted drag held through a frame of the real mouse with no button down" do
    # Combined check 1101q: the scripted step armed the mouse's press, and
    # the next frame's mouse handler, seeing no button, cancelled the drag
    # before it was drawn.
    with_tda_app do |app, _notes, _id|
      app.tda_step("table-row-drag-hover:#{tda_row(3)}:0")
      app.tda_mouse_frame!
      app.tda_dragging?.should be_true
      app.tda_drawn.should contain(%(moving 1 row above "v1.69.0" - release to drop, Esc to cancel))
    end
  end

  it "writes nothing when Esc ends the drag" do
    with_tda_app do |app, notes, id|
      before = notes.find(id).not_nil!.body
      app.tda_step("table-row-drag-hover:#{tda_row(3)}:0")
      app.tda_dragging?.should be_true
      app.tda_step("escape")
      app.tda_dragging?.should be_false
      notes.find(id).not_nil!.body.should eq(before)
    end
  end
end
