require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 1009, TABLE-DRAG's column half, through the app: a dragged column
# moves one cell on every line of its table, each line keeping its
# identity; the line under the table names where it is going; a drop
# beside the column itself, Esc and a table that cannot take the move
# write nothing; Ctrl+Z in the reading view takes a move back; and a
# sort follows the column it was on.
class Burl::UI::App
  # A 1280x800 window, the size the frames and goldens are drawn at, so a
  # pointer can be hit-tested (board_drag_app_spec's precedent: with no
  # window `#recompute_layout!` reads 0 x 0 back from Raylib).
  def tcd_window! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
    @visible_rows = {(content_h - PANEL_Y - views_band_h) // ROW_HEIGHT, 1}.max
  end

  def tcd_select!(id : Int64) : Nil
    @tree.replace_items(@notes.all)
    @tree.select_item(id)
    sync_body_to_selection!
  end

  def tcd_step(step : String) : Nil
    run_script(step)
  end

  def tcd_drawn : Array(String)
    (structured_body_lines || [] of StyledLine).map { |line| line.spans.map(&.text).join }
  end

  def tcd_sort_column : Int32?
    state = @table_views.values.first?
    state.try(&.sort).try(&.column)
  end

  # One frame of the real mouse, with no button down: what every frame of
  # a scripted render sees.
  def tcd_mouse_frame! : Nil
    handle_table_column_mouse(0, 0)
  end

  def tcd_status : String?
    @link_status
  end

  # Where header cell *column*'s name of table 0 is on screen, as the layout
  # recorded it: the pointer a person would press.
  def tcd_header_point(column : Int32) : {Int32, Int32}
    structured_body_lines
    geo = @table_row_geo[0]
    head = @table_head_geo[0]
    x = body_text_x + geo.indent + geo.col_x[column] + 4
    y = body_text_top + (head.grid_line - @body_scroll.offset) * ROW_HEIGHT + ROW_HEIGHT // 2
    {x, y}
  end

  # The mouse for one frame, with the buttons given, as `#handle_table_column_mouse`
  # reads them from raylib.
  def tcd_mouse(x : Int32, y : Int32, pressed : Bool = false, down : Bool = false, released : Bool = false) : Bool
    table_column_mouse(x, y, pressed, down, released)
  end

  def tcd_grab_at?(x : Int32, y : Int32) : Bool
    table_column_grab_at?(x, y)
  end

  def tcd_cell_editing : Int32?
    @table_cell
  end
end

private TCD_BODY = <<-MD
# Release tracker

| Version | Status | Owner | Due |
| --- | --- | --- | --- |
| v1.69.0 | open | burl-fb | 2026-11-07 |
| v1.68.1 | done | Paul | 2026-11-01 |
| tables | open | lane-tbl | 2026-11-14 |
| boards | blocked | lane-brd | 2026-11-21 |

after
MD

private def with_tcd_app(text : String = TCD_BODY, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Release tracker", text, format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.tcd_window!
        app.tcd_select!(note.id)
        yield app, notes, note.id
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# The table's lines (header, delimiter, four rows), split into cells.
private def tcd_table(notes : Burl::Notes, id : Int64) : Array(Array(String))
  notes.find(id).not_nil!.body.split('\n')[2, 6].map { |l| l.split('|')[1..-2].map(&.strip) }
end

private def tcd_ids(notes : Burl::Notes, id : Int64) : Array(String)
  notes.blocks.of(id)[2, 6].map(&.stable_id)
end

describe "dragging a table's column (plan 1009, TABLE-DRAG)" do
  it "moves a cell on every line, keeping every line's identity, and writes nothing else (frames D4, D5)" do
    with_tcd_app do |app, notes, id|
      ids = tcd_ids(notes, id)
      body = notes.find(id).not_nil!.body
      app.tcd_drawn
      app.tcd_step("table-col-drag-hover:0:3:1")
      app.tcd_drawn.should contain(%(moving column "Due" before "Status" - release to drop, Esc to cancel))
      notes.find(id).not_nil!.body.should eq(body)

      app.tcd_step("table-col-drag:0:3:1")
      tcd_table(notes, id).first.should eq(["Version", "Due", "Status", "Owner"])
      tcd_table(notes, id).map(&.[1]).should eq(["Due", "---", "2026-11-07", "2026-11-01", "2026-11-14", "2026-11-21"])
      tcd_ids(notes, id).should eq(ids)
      lines = notes.find(id).not_nil!.body.split('\n')
      lines.first(2).should eq(body.split('\n').first(2))
      lines.last(2).should eq(body.split('\n').last(2))
      app.table_column_dragging?.should be_false
    end
  end

  it "moves a column to the right end: after the last, the line says so" do
    with_tcd_app do |app, notes, id|
      app.tcd_drawn
      app.tcd_step("table-col-drag-hover:0:0:4")
      app.tcd_drawn.should contain(%(moving column "Version" after "Due" - release to drop, Esc to cancel))
      app.tcd_step("table-col-drop:4")
      tcd_table(notes, id).first.should eq(["Status", "Owner", "Due", "Version"])
    end
  end

  it "writes nothing for a drop either side of the column itself" do
    with_tcd_app do |app, notes, id|
      before = notes.find(id).not_nil!.body
      app.tcd_step("table-col-drag:0:1:1")
      app.tcd_step("table-col-drag:0:1:2")
      notes.find(id).not_nil!.body.should eq(before)
    end
  end

  it "writes nothing on Esc, and the next frame of the mouse keeps a held drag" do
    with_tcd_app do |app, notes, id|
      before = notes.find(id).not_nil!.body
      app.tcd_drawn
      app.tcd_step("table-col-drag-hover:0:3:0")
      app.tcd_mouse_frame!
      app.table_column_dragging?.should be_true
      app.cancel_body_drags
      app.table_column_dragging?.should be_false
      app.tcd_step("table-col-drop:0")
      notes.find(id).not_nil!.body.should eq(before)
    end
  end

  it "is taken back by Ctrl+Z in the reading view, as one entry" do
    with_tcd_app do |app, notes, id|
      before = notes.find(id).not_nil!.body
      app.tcd_step("table-col-drag:0:3:0")
      notes.find(id).not_nil!.body.should_not eq(before)
      app.undo_last_answer!.should be_true
      notes.find(id).not_nil!.body.should eq(before)
    end
  end

  it "refuses a table with two columns of one name, writes nothing and says why" do
    text = TCD_BODY.sub("| Version | Status | Owner | Due |", "| Version | Status | Owner | Status |")
    with_tcd_app(text) do |app, notes, id|
      app.tcd_drawn
      app.tcd_step("table-col-drag:0:3:0")
      notes.find(id).not_nil!.body.should eq(text)
      app.tcd_status.to_s.should contain("column not moved")
    end
  end

  it "refuses a table with a row of another length than the header" do
    text = TCD_BODY.sub("| tables | open | lane-tbl | 2026-11-14 |", "| tables | open | lane-tbl |")
    with_tcd_app(text) do |app, notes, id|
      app.tcd_drawn
      app.tcd_step("table-col-drag:0:3:0")
      notes.find(id).not_nil!.body.should eq(text)
    end
  end

  it "drags in a sorted table, and the sort follows its column" do
    with_tcd_app do |app, notes, id|
      app.tcd_drawn
      app.tcd_step("table-sort-down:3")
      app.tcd_sort_column.should eq(3)
      app.tcd_step("table-col-drag:0:3:0")
      tcd_table(notes, id).first.should eq(["Due", "Version", "Status", "Owner"])
      app.tcd_sort_column.should eq(0)
      app.tcd_step("table-col-drag:0:2:0")
      app.tcd_sort_column.should eq(1)
    end
  end
end

# The press that starts a drag (REVIEW 1849, option B, ruled by Paul): no
# handle is drawn. Pressing a column's name and moving past the threshold
# drags it; a press that never moves is the click it was and edits the
# name; ^ and v still sort.
describe "pressing a column's name (plan 1009, TABLE-DRAG, REVIEW 1849 option B)" do
  it "drags the column when the pointer moves past the threshold, and drops it where it is released" do
    with_tcd_app do |app, notes, id|
      ids = tcd_ids(notes, id)
      app.tcd_drawn
      sx, sy = app.tcd_header_point(3)
      app.tcd_mouse(sx, sy, pressed: true, down: true).should be_true
      app.table_column_dragging?.should be_false
      # Still, then past the threshold: the drag starts, over the slot the pointer is at.
      tx, ty = app.tcd_header_point(1)
      app.tcd_mouse(tx, ty, down: true).should be_true
      app.table_column_dragging?.should be_true
      app.tcd_drawn.should contain(%(moving column "Due" before "Status" - release to drop, Esc to cancel))
      app.tcd_mouse(tx, ty, released: true).should be_true
      tcd_table(notes, id).first.should eq(["Version", "Due", "Status", "Owner"])
      tcd_ids(notes, id).should eq(ids)
      app.table_column_dragging?.should be_false
    end
  end

  it "is a click when the pointer never moves: the name opens for editing and nothing is written" do
    with_tcd_app do |app, notes, id|
      before = notes.find(id).not_nil!.body
      app.tcd_drawn
      sx, sy = app.tcd_header_point(1)
      app.tcd_mouse(sx, sy, pressed: true, down: true).should be_true
      app.tcd_mouse(sx + 1, sy, down: true).should be_true
      app.table_column_dragging?.should be_false
      app.tcd_mouse(sx + 1, sy, released: true).should be_true
      app.tcd_cell_editing.should eq(1)
      notes.find(id).not_nil!.body.should eq(before)
    end
  end

  it "writes nothing when Esc comes mid-drag, or the release is away from the table" do
    with_tcd_app do |app, notes, id|
      before = notes.find(id).not_nil!.body
      app.tcd_drawn
      sx, sy = app.tcd_header_point(3)
      app.tcd_mouse(sx, sy, pressed: true, down: true)
      tx, ty = app.tcd_header_point(1)
      app.tcd_mouse(tx, ty, down: true)
      app.table_column_dragging?.should be_true
      app.cancel_body_drags
      app.table_column_dragging?.should be_false
      app.tcd_mouse(tx, ty, released: true).should be_false

      app.tcd_mouse(sx, sy, pressed: true, down: true)
      app.tcd_mouse(sx - 40, sy + 300, down: true)
      app.tcd_mouse(sx - 40, sy + 300, released: true)
      notes.find(id).not_nil!.body.should eq(before)
      app.tcd_cell_editing.should be_nil
    end
  end

  it "leaves a press on a body cell, and on a header name being edited (no target is drawn there), to the click" do
    with_tcd_app do |app, _notes, _id|
      app.tcd_drawn
      sx, sy = app.tcd_header_point(1)
      app.tcd_mouse(sx, sy + 22, pressed: true, down: true).should be_false
      app.tcd_step("table-cell:1")
      app.tcd_cell_editing.should eq(1)
      app.tcd_drawn
      app.tcd_mouse(sx, sy, pressed: true, down: true).should be_false
    end
  end

  it "shows the grab cursor over a header name only, not over a body cell or beside the name" do
    with_tcd_app do |app, _notes, _id|
      app.tcd_drawn
      sx, sy = app.tcd_header_point(1)
      app.tcd_grab_at?(sx, sy).should be_true
      app.tcd_grab_at?(sx, sy + 22).should be_false
      app.tcd_grab_at?(sx, sy - 90).should be_false
    end
  end
end
