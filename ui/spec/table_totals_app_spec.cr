require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 1009, TABLE-TOTALS, through the app: the strip under a table, the
# one write a click makes (the totals comment, as one undo entry), what a
# total adds up while the table is filtered or sorted, and a rename taking
# its total with it.
class Burl::UI::App
  def tta_select!(id : Int64) : Nil
    @tree.replace_items(@notes.all)
    @tree.select_item(id)
    sync_body_to_selection!
  end

  def tta_step(step : String) : Nil
    run_script(step)
  end

  # The reading view's lines, each as the text of its spans run together.
  def tta_drawn : Array(String)
    (structured_body_lines || [] of StyledLine).map { |line| line.spans.map(&.text).join }
  end

  # The text of every span carrying *action*.
  def tta_texts_of(action : String) : Array(String)
    (structured_body_lines || [] of StyledLine).flat_map { |line| line.spans.select(&.action.==(action)).map(&.text) }
  end

  # The left-out cells the layout recorded for the sum under header
  # ordinal *ordinal*, as source row indexes.
  def tta_left_out(ordinal : Int32) : Array(Int32)?
    structured_body_lines
    @table_total_left_out[ordinal]?
  end

  def tta_undo! : Nil
    @body_editor.undo
  end

  def tta_can_undo? : Bool
    @body_editor.can_undo?
  end

  def tta_body_text : String
    body_text
  end
end

private TTA_BODY = <<-MD
# Sprint estimates

| Task | Owner | Hours | Cost |
| --- | --- | ---: | ---: |
| parser | Paul | 3 | 120 |
| tables | lane-tbl | 5 | $200 |
| boards | lane-brd | 2.5 | TBD |
| docs | Paul | 1.5 |  |
| review | Paul | 2 | 240 |

After the table.
MD

private def with_tta_app(body : String = TTA_BODY, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Sprint estimates", body, format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.tta_select!(note.id)
        yield app, notes, note.id
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private def tta_stored(notes : Burl::Notes, id : Int64) : {String, Array(String)}
  {notes.find(id).not_nil!.body, notes.blocks.of(id).map(&.stable_id)}
end

# The body with *comment* on the line right after the table.
private def tta_with(comment : String) : String
  TTA_BODY.sub("| review | Paul | 2 | 240 |\n", "| review | Paul | 2 | 240 |\n#{comment}\n")
end

private def tta_total(ordinal : Int32) : String
  Burl::UI::App.table_total_action(ordinal)
end

describe "a total under a table's column, in the reading view" do
  it "draws a muted Σ under each column, and writes nothing (frame totals-control)" do
    with_tta_app do |app, notes, id|
      before = tta_stored(notes, id)
      (0...4).map { |k| app.tta_texts_of(tta_total(k)) }.should eq [["Σ"], ["Σ"], ["Σ"], ["Σ"]]
      tta_stored(notes, id).should eq before
    end
  end

  it "draws no strip under a table in a block quote" do
    with_tta_app("> | A | B |\n> | --- | --- |\n> | 1 | 2 |\n") do |app, _notes, _id|
      app.tta_texts_of(tta_total(0)).should be_empty
    end
  end

  it "writes the totals comment right after the table, one line, every other line keeping its identity" do
    with_tta_app do |app, notes, id|
      before_body, before_ids = tta_stored(notes, id)
      app.tta_step(tta_total(0))
      after_body, after_ids = tta_stored(notes, id)
      after_body.should eq tta_with("<!-- totals: Task count -->")
      (after_ids[0, 9] + after_ids[10..]).should eq before_ids
      app.tta_texts_of(tta_total(0)).should eq ["count 5"]
      before_body.should eq TTA_BODY
    end
  end

  it "cycles a column of numbers through count, sum and off, and the last off removes the comment" do
    with_tta_app do |app, notes, id|
      app.tta_step(tta_total(2))
      tta_stored(notes, id)[0].should eq tta_with("<!-- totals: Hours count -->")
      app.tta_step(tta_total(2))
      tta_stored(notes, id)[0].should eq tta_with("<!-- totals: Hours sum -->")
      app.tta_texts_of(tta_total(2)).should eq ["sum 14"]
      app.tta_step(tta_total(2))
      tta_stored(notes, id)[0].should eq TTA_BODY
      app.tta_texts_of(tta_total(2)).should eq ["Σ"]
    end
  end

  it "skips the sum for a column with no number in it" do
    with_tta_app do |app, notes, id|
      app.tta_step(tta_total(1))
      app.tta_step(tta_total(1))
      tta_stored(notes, id)[0].should eq TTA_BODY
    end
  end

  it "makes each click one undo entry, the removal included" do
    with_tta_app do |app, _notes, _id|
      app.tta_step(tta_total(2))
      app.tta_step(tta_total(2))
      app.tta_step(tta_total(2))
      app.tta_body_text.should eq TTA_BODY
      app.tta_undo!
      app.tta_body_text.should eq tta_with("<!-- totals: Hours sum -->")
      app.tta_undo!
      app.tta_body_text.should eq tta_with("<!-- totals: Hours count -->")
      app.tta_undo!
      app.tta_body_text.should eq TTA_BODY
      app.tta_can_undo?.should be_false
    end
  end

  it "says how many cells a sum left out, and records which (frame totals-mixed-text)" do
    with_tta_app(tta_with("<!-- totals: Cost sum -->")) do |app, _notes, _id|
      app.tta_texts_of(tta_total(3)).should eq ["sum 360"]
      app.tta_texts_of(Burl::UI::App.table_total_out_action(3)).should eq ["2 not numbers"]
      # tables ($200) and boards (TBD); docs' empty cell is neither.
      app.tta_left_out(3).should eq [2, 3]
    end
  end

  it "totals the rows a filter shows, and says so; a sort changes nothing (frame totals-filtered)" do
    with_tta_app(tta_with("<!-- totals: Hours sum; Cost sum -->")) do |app, _notes, _id|
      app.tta_step("table-filter:0,type:paul,table-filter-leave")
      app.tta_texts_of(tta_total(2)).should eq ["sum 6.5"]
      app.tta_texts_of(tta_total(3)).should eq ["sum 360"]
      app.tta_drawn.should contain("of the 3 rows shown")
      app.tta_step("table-sort-down:2")
      app.tta_texts_of(tta_total(2)).should eq ["sum 6.5"]
    end
  end

  it "says nothing about rows shown while no filter is on" do
    with_tta_app(tta_with("<!-- totals: Hours sum -->")) do |app, _notes, _id|
      app.tta_drawn.any?(&.starts_with?("of the")).should be_false
    end
  end

  it "keeps the comment right after the table when [ + row ] adds a row" do
    with_tta_app(tta_with("<!-- totals: Task count -->")) do |app, notes, id|
      app.tta_step("#{Burl::UI::App.table_add_row_action(0)},table-cell-cancel")
      body = tta_stored(notes, id)[0]
      body.should contain("| review | Paul | 2 | 240 |\n|  |  |  |  |\n<!-- totals: Task count -->\n")
      app.tta_texts_of(tta_total(0)).should eq ["count 5"]
    end
  end

  it "takes a column's total with it when its name is edited, in the same undo entry" do
    with_tta_app(tta_with("<!-- totals: Task count; Hours sum -->")) do |app, _notes, _id|
      app.tta_step("table-cell:2,type:X,table-cell-commit")
      app.tta_body_text.should eq tta_with("<!-- totals: Task count; HoursX sum -->").sub("| Hours |", "| HoursX |")
      app.tta_texts_of(tta_total(2)).should eq ["sum 14"]
      app.tta_undo!
      app.tta_body_text.should eq tta_with("<!-- totals: Task count; Hours sum -->")
    end
  end

  it "drops a renamed column's total when the new name cannot be stored, and the comment with its last entry" do
    with_tta_app(tta_with("<!-- totals: Hours sum -->")) do |app, _notes, _id|
      app.tta_step("table-cell:2,type:;x,table-cell-commit")
      app.tta_body_text.should eq TTA_BODY.sub("| Hours |", "| Hours;x |")
      app.tta_undo!
      app.tta_body_text.should eq tta_with("<!-- totals: Hours sum -->")
    end
  end

  it "leaves a column whose name cannot be stored muted, writes nothing on a click, and says why when pointed at" do
    odd = TTA_BODY.sub("| Hours |", "| Hours; spent |")
    with_tta_app(odd) do |app, notes, id|
      app.tta_step(tta_total(2))
      tta_stored(notes, id)[0].should eq odd
      app.tta_texts_of(tta_total(2)).should eq ["Σ"]
      app.tta_drawn.should_not contain(Burl::UI::App::UNSTORABLE_TOTAL_TEXT)
      app.tta_step("table-total-hover:2")
      app.tta_drawn.should contain(Burl::UI::App::UNSTORABLE_TOTAL_TEXT)
      app.tta_step("table-total-hover:1")
      app.tta_drawn.should_not contain(Burl::UI::App::UNSTORABLE_TOTAL_TEXT)
    end
  end
end
