require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 1009, TABLE-COLUMNS, through the app: `[ + column ]` adds a column
# at a table's right end and puts its name in edit; `[ remove column ]`
# shows while a name is edited and removes that column at once, whatever
# it holds; both are one write, every line keeps its identity, and Ctrl+Z
# in the reading view takes either back (frames columns-add-control,
# columns-added-naming and columns-remove-offer).
class Burl::UI::App
  def tca_select!(id : Int64) : Nil
    @tree.replace_items(@notes.all)
    @tree.select_item(id)
    sync_body_to_selection!
  end

  def tca_step(step : String) : Nil
    run_script(step)
  end

  def tca_drawn : Array(String)
    (structured_body_lines || [] of StyledLine).map { |line| line.spans.map(&.text).join }
  end

  # The text of every span carrying *action*.
  def tca_texts_of(action : String) : Array(String)
    (structured_body_lines || [] of StyledLine).flat_map { |line| line.spans.select(&.action.==(action)).map(&.text) }
  end

  # The drawn line carrying *action*, as the x of each of its spans.
  def tca_line_with(action : String) : Array({String, Int32})
    line = (structured_body_lines || [] of StyledLine).find { |l| l.spans.any?(&.action.==(action)) }
    line ? line.spans.reject(&.text.empty?).map { |s| {s.text, s.x || 0} } : [] of {String, Int32}
  end

  def tca_focused_cell : Int32?
    @table_cell
  end

  def tca_name_editor_text : String?
    @table_cell_editor.try &.text
  end

  def tca_name_selected? : Bool
    !@table_cell_editor.try(&.selection_range).nil?
  end
end

private TCA_BODY = <<-MD
# Release tracker

| Version | Status | Owner | Due |
| --- | --- | --- | --- |
| v1.69.0 | open | burl-fb | 2026-11-07 |
| v1.68.1 | done | Paul | 2026-11-01 |
| tables | open | lane-tbl | 2026-11-14 |
| boards | blocked | lane-brd | 2026-11-21 |

after
MD

private TCA_ONE_COLUMN = <<-MD
# One

| Only |
| --- |
| a |
MD

private def with_tca_app(body : String = TCA_BODY, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Release tracker", body, format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.tca_select!(note.id)
        yield app, notes, note.id
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private def tca_stored(notes : Burl::Notes, id : Int64) : {String, Array(String)}
  {notes.find(id).not_nil!.body, notes.blocks.of(id).map(&.stable_id)}
end

private TCA_WITH_COLUMN = <<-MD
# Release tracker

| Version | Status | Owner | Due | Column 5 |
| --- | --- | --- | --- | --- |
| v1.69.0 | open | burl-fb | 2026-11-07 |  |
| v1.68.1 | done | Paul | 2026-11-01 |  |
| tables | open | lane-tbl | 2026-11-14 |  |
| boards | blocked | lane-brd | 2026-11-21 |  |

after
MD

private TCA_WITHOUT_OWNER = <<-MD
# Release tracker

| Version | Status | Due |
| --- | --- | --- |
| v1.69.0 | open | 2026-11-07 |
| v1.68.1 | done | 2026-11-01 |
| tables | open | 2026-11-14 |
| boards | blocked | 2026-11-21 |

after
MD

describe "[ + column ] in the reading view" do
  it "is drawn after [ + row ] on the line over the table (frame columns-add-control)" do
    with_tca_app do |app, _notes, _id|
      app.tca_texts_of("table-add-column:0").should eq ["[ + column ]"]
      line = app.tca_line_with("table-add-column:0")
      names = line.map(&.[0])
      (names.index("[ + row ]").not_nil! < names.index("[ + column ]").not_nil!).should be_true
    end
  end

  it "writes one cell on every line of the table, and every line keeps its identity (frame columns-added-naming)" do
    with_tca_app do |app, notes, id|
      _, before_ids = tca_stored(notes, id)
      app.tca_step("table-add-column:0")
      body, ids = tca_stored(notes, id)
      body.should eq TCA_WITH_COLUMN
      ids.should eq before_ids
    end
  end

  it "puts the new name in edit with all of it selected, so typing replaces it" do
    with_tca_app do |app, notes, id|
      app.tca_step("table-add-column:0")
      app.tca_focused_cell.should eq 4
      app.tca_name_editor_text.should eq "Column 5"
      app.tca_name_selected?.should be_true
      app.tca_step("type:Notes")
      app.tca_step("table-cell-commit")
      tca_stored(notes, id)[0].should contain("| Version | Status | Owner | Due | Notes |")
    end
  end

  it "keeps \"Column 5\" when Esc leaves the name, so a column is never left without one" do
    with_tca_app do |app, notes, id|
      app.tca_step("table-add-column:0")
      app.tca_step("table-cell-cancel")
      app.tca_focused_cell.should be_nil
      tca_stored(notes, id)[0].should eq TCA_WITH_COLUMN
    end
  end

  it "takes Ctrl+Z back to the table as it was" do
    with_tca_app do |app, notes, id|
      before = tca_stored(notes, id)
      app.tca_step("table-add-column:0")
      app.tca_step("table-cell-cancel")
      app.tca_step("undo")
      tca_stored(notes, id).should eq before
      app.tca_step("redo")
      tca_stored(notes, id)[0].should eq TCA_WITH_COLUMN
    end
  end
end

describe "[ remove column ] in the reading view" do
  it "is drawn only while a column's name is being edited (frame columns-remove-offer)" do
    with_tca_app do |app, _notes, _id|
      action = "table-remove-column:2"
      app.tca_texts_of(action).should be_empty
      app.tca_step("table-cell:2")
      app.tca_texts_of(action).should eq ["[ remove column ]"]
      app.tca_drawn.any?(&.includes?("editing the name of column Owner")).should be_true
      app.tca_step("table-cell-cancel")
      app.tca_texts_of(action).should be_empty
    end
  end

  it "is not drawn while a body cell is edited" do
    with_tca_app do |app, _notes, _id|
      app.tca_step("table-cell:6")
      app.tca_drawn.none?(&.includes?("[ remove column ]")).should be_true
    end
  end

  it "is not drawn for a table's only column" do
    with_tca_app(TCA_ONE_COLUMN) do |app, _notes, _id|
      app.tca_step("table-cell:0")
      app.tca_drawn.none?(&.includes?("[ remove column ]")).should be_true
    end
  end

  it "removes the column from every line at once, though it holds text, and every line keeps its identity" do
    with_tca_app do |app, notes, id|
      _, before_ids = tca_stored(notes, id)
      app.tca_step("table-cell:2")
      app.tca_step("table-remove-column:2")
      body, ids = tca_stored(notes, id)
      body.should eq TCA_WITHOUT_OWNER
      ids.should eq before_ids
      app.tca_focused_cell.should be_nil
      app.tca_drawn.none?(&.includes?("[ remove column ]")).should be_true
    end
  end

  it "does nothing when no name is being edited" do
    with_tca_app do |app, notes, id|
      before = tca_stored(notes, id)
      app.tca_step("table-remove-column:2")
      tca_stored(notes, id).should eq before
    end
  end

  it "takes Ctrl+Z back to the table with its text, and Ctrl+Shift+Z removes it again" do
    with_tca_app do |app, notes, id|
      before = tca_stored(notes, id)
      app.tca_step("table-cell:2")
      app.tca_step("table-remove-column:2")
      app.tca_step("undo")
      tca_stored(notes, id).should eq before
      app.tca_step("redo")
      tca_stored(notes, id)[0].should eq TCA_WITHOUT_OWNER
    end
  end
end
