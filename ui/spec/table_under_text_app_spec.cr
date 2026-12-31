require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# A table directly under a line of text, in the window. cmark-gfm gives its
# header row the first line of that text (upstream issue 400), so a press on
# the header, or on [ + column ], used to work on the text's line. The
# same table under a blank line says what each press should do.
class Burl::UI::App
  def ttu_select!(id : Int64) : Nil
    @tree.replace_items(@notes.all)
    @tree.select_item(id)
    sync_body_to_selection!
  end

  def ttu_step(step : String) : Nil
    run_script(step)
  end

  def ttu_texts_of(action : String) : Array(String)
    (structured_body_lines || [] of StyledLine).flat_map { |line| line.spans.select(&.action.==(action)).map(&.text) }
  end

  def ttu_editor_text : String?
    @table_cell_editor.try &.text
  end
end

private TTU_TABLE = "| Task | Hours |\n| --- | ---: |\n| parser | 3 |\n| docs | 1 |\n\nafter"

private TTU_UNDER  = "lead\n#{TTU_TABLE}"
private TTU_BESIDE = "lead\n\n#{TTU_TABLE}"

private def with_ttu_app(body : String, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Estimates", body, format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.ttu_select!(note.id)
        yield app, -> { notes.find(note.id).not_nil!.body }
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# The body after *steps*, and what was above the table left off it: the
# table's own lines, however many lines stood over them.
private def ttu_table_after(body : String, steps : Array(String)) : String
  result = ""
  with_ttu_app(body) do |app, stored|
    steps.each { |step| app.ttu_step(step) }
    result = stored.call
  end
  result.should start_with body[0, body.index!('|')]
  result[body.index!('|')..]
end

# The 1-based line of each top-level or nested table's header row.
private def ttu_header_lines(body : String) : Array(Int32?)
  Burl::UI::Markdown.tables(Burl::UI::Markdown.parse(body)).map do |table|
    Burl::UI::Markdown.table_row_line(table.children.first)
  end
end

describe "the window's parser, on a table directly under text" do
  table = "| a |\n| - |\n| 1 |"

  it "gives the header the line above the delimiter row" do
    ttu_header_lines("lead\n#{table}").should eq [2]
    ttu_header_lines("one\ntwo\nthree\n#{table}").should eq [4]
  end

  # cmark reads no table below a line that looks like a delimiter and is not one.
  it "finds no table under a delimiter-like line of another width" do
    ttu_header_lines("x | y | z\n|---|---|\n#{table}").should be_empty
  end

  it "does so in a list item" do
    ttu_header_lines("- item\n\n  lead\n  | a |\n  | - |\n  | 1 |").should eq [4]
  end

  it "does so in a block quote" do
    ttu_header_lines("> lead\n> | a |\n> | - |\n> | 1 |").should eq [2]
  end

  it "leaves a table under a blank line, or one that opens a list item, where it was" do
    ttu_header_lines("lead\n\n#{table}").should eq [3]
    ttu_header_lines("- | a |\n  | - |\n  | 1 |").should eq [1]
    ttu_header_lines("> | a |\n> | - |").should eq [1]
  end
end

describe "a table directly under text, in the reading view" do
  it "edits the header cell that was pressed, not the text" do
    with_ttu_app(TTU_UNDER) do |app, stored|
      app.ttu_step("table-cell:0")
      app.ttu_editor_text.should eq "Task"
      app.ttu_step("type:s")
      app.ttu_step("table-cell-commit")
      stored.call.lines[0].should eq "lead"
      stored.call.lines[1].should contain "Task"
      stored.call.should_not eq TTU_UNDER
    end
  end

  {
    "[ + column ]" => [Burl::UI::App.table_add_column_action(0), "table-cell-cancel"],
    "[ + row ]"    => [Burl::UI::App.table_add_row_action(0), "table-cell-cancel"],
    "a total"      => [Burl::UI::App.table_total_action(1)],
  }.each do |what, steps|
    it "gives #{what} the same table as under a blank line" do
      beside = ttu_table_after(TTU_BESIDE, steps)
      beside.should_not eq TTU_TABLE
      ttu_table_after(TTU_UNDER, steps).should eq beside
    end
  end

  it "draws the sort controls it draws under a blank line" do
    action = Burl::UI::App.table_sort_action(1, Burl::UI::TableView::Direction::Rising)
    drawn = [] of Array(String)
    [TTU_BESIDE, TTU_UNDER].each do |body|
      with_ttu_app(body) { |app, _stored| drawn << app.ttu_texts_of(action) }
    end
    drawn[0].should_not be_empty
    drawn[1].should eq drawn[0]
  end
end
