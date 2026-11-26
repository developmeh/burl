require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 1009, TABLE-VIEW, through the app: sort and filter change only the
# drawing, so the note's bytes and every line's identity stay as they
# were; `[ + row ]` writes exactly one line, the one `BurlMd.add_row`
# computes; Esc never removes it; and Tab walks the rows as drawn.
class Burl::UI::App
  # The tree rebuilt first, so a note an example created is selectable.
  def tva_select!(id : Int64) : Nil
    @tree.replace_items(@notes.all)
    @tree.select_item(id)
    sync_body_to_selection!
  end

  def tva_step(step : String) : Nil
    run_script(step)
  end

  def tva_body_text : String
    body_text
  end

  # The reading view's lines, each as the text of its spans run together.
  def tva_drawn : Array(String)
    (structured_body_lines || [] of StyledLine).map { |line| line.spans.map(&.text).join }
  end

  # Every action a drawn span carries, in drawing order.
  def tva_drawn_actions : Array(String)
    (structured_body_lines || [] of StyledLine).flat_map { |line| line.spans.compact_map(&.action) }
  end

  def tva_focused_cell : Int32?
    @table_cell
  end

  # The first drawn line carrying *action*, or nil when none does.
  def tva_line_of(action : String) : Int32?
    (structured_body_lines || [] of StyledLine).index { |line| line.spans.any?(&.action.==(action)) }
  end

  # Each span on drawn line *line* that has text, with its x and width.
  def tva_spans_at(line : Int32) : Array({String, Int32, Int32, String?})
    lines = structured_body_lines || [] of StyledLine
    lines[line].spans.compact_map do |s|
      next if s.text.empty?
      {s.text, s.x || 0, span_width(s), s.action}
    end
  end

  # The per-frame settle a real frame runs before its keys.
  def tva_frame! : Nil
    settle_table_new_row!
  end

  # A pane too narrow for the filter field. An app with no font measures
  # every text 0 px, so only the pane's width can push a strip off its
  # one-line form.
  def tva_narrow_pane! : Nil
    @body_pane_width = body_gutter_w + 10
    recompute_body_wrap!
  end

  def tva_changes_view? : Bool
    changes_view?
  end

  # Lines put into the buffer at *row*, as an edit or a write from another
  # program would put them above a table.
  def tva_insert_lines!(row : Int32, lines : Array(String)) : Nil
    lines.reverse_each { |l| @body_editor.add_line(row, l) }
  end
end

private TVA_BODY = <<-MD
# Release tracker

| Version | Status | Owner | Due |
| --- | --- | --- | --- |
| v1.69.0 | open | burl-fb | 2026-11-07 |
| v1.68.1 | done | Paul | 2026-11-01 |
| tables | open | lane-tbl | 2026-11-14 |
| boards | blocked | lane-brd | 2026-11-21 |

after
MD

# The same table inside a block quote: drawn, but not a top-level table.
private TVA_QUOTED = <<-MD
> | Version | Status |
> | --- | --- |
> | v1.69.0 | open |
MD

private def with_tva_app(body : String = TVA_BODY, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Release tracker", body, format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.tva_select!(note.id)
        yield app, notes, note.id
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# The note as the database holds it: its body and each line's identity.
private def tva_stored(notes : Burl::Notes, id : Int64) : {String, Array(String)}
  {notes.find(id).not_nil!.body, notes.blocks.of(id).map(&.stable_id)}
end

# Where each of the four rows draws, by its first cell, in drawing order.
private def tva_row_order(app : Burl::UI::App) : Array(String)
  names = ["v1.69.0", "v1.68.1", "tables", "boards"]
  app.tva_drawn.compact_map { |line| names.find { |n| line.starts_with?(n) } }
end

describe "a table's sort and filter in the reading view" do
  it "draws the line over a top-level table, with its filter and [ + row ] (frame T1)" do
    with_tva_app do |app, _notes, _id|
      # Where the line wraps, and whether the field fits, depend on the
      # pane and the font, which an app with no window does not have; the
      # `markdown-table-view*` scenarios and `markdown-table-wikilink`
      # assert them at 1280, 800 and 780 pixels wide. Here: the count
      # starts a line, and [ + row ] and the sort controls are drawn.
      app.tva_drawn.any?(&.starts_with?("4 rows")).should be_true
      app.tva_drawn_actions.should contain(Burl::UI::App.table_add_row_action(0))
      app.tva_drawn_actions.should contain(Burl::UI::App.table_sort_action(3, Burl::UI::TableView::Direction::Rising))
    end
  end

  # The cells under each name are long, so a short right- or
  # centre-aligned name has room to move. Aligned across the whole cell
  # rather than the part left of ^ and v, it lands under them.
  it "keeps a right- or centre-aligned column's name left of its ^ and v" do
    body = "| Task | Hours | Mid |\n| --- | ---: | :---: |\n| parser | 3.5 hours estimated | centred and long |\n"
    with_tva_app(body) do |app, _notes, _id|
      rising = ->(k : Int32) { Burl::UI::App.table_sort_action(k, Burl::UI::TableView::Direction::Rising) }
      line = app.tva_line_of(rising.call(1)).not_nil!
      spans = app.tva_spans_at(line)
      {1 => "Hours", 2 => "Mid"}.each do |k, name|
        _, name_x, name_w, _ = spans.find { |s| s[0] == name }.not_nil!
        _, up_x, _, _ = spans.find { |s| s[3] == rising.call(k) }.not_nil!
        (name_x + name_w).should be <= up_x
      end
    end
  end

  it "draws no such line or controls over a table in a block quote" do
    with_tva_app(TVA_QUOTED) do |app, notes, id|
      before = tva_stored(notes, id)
      app.tva_drawn.any?(&.includes?("[ + row ]")).should be_false
      app.tva_drawn_actions.any?(&.starts_with?("table-sort-")).should be_false
      app.tva_step(Burl::UI::App.table_add_row_action(0))
      tva_stored(notes, id).should eq(before)
    end
  end

  it "sorts by Due rising and falling and back, and the note's bytes never change" do
    with_tva_app do |app, notes, id|
      before = tva_stored(notes, id)
      tva_row_order(app).should eq(["v1.69.0", "v1.68.1", "tables", "boards"])
      up = Burl::UI::App.table_sort_action(3, Burl::UI::TableView::Direction::Rising)
      down = Burl::UI::App.table_sort_action(3, Burl::UI::TableView::Direction::Falling)

      app.tva_step(up)
      tva_row_order(app).should eq(["v1.68.1", "v1.69.0", "tables", "boards"])
      app.tva_step(down)
      tva_row_order(app).should eq(["boards", "tables", "v1.69.0", "v1.68.1"])
      app.tva_step(down)
      tva_row_order(app).should eq(["v1.69.0", "v1.68.1", "tables", "boards"])

      app.tva_body_text.should eq(TVA_BODY)
      tva_stored(notes, id).should eq(before)
    end
  end

  it "filters by typing, says what it hides, and the note's bytes never change (frame T2)" do
    with_tva_app do |app, notes, id|
      before = tva_stored(notes, id)
      app.tva_step(Burl::UI::App.table_filter_action(0))
      app.tva_step("type:OPEN")
      tva_row_order(app).should eq(["v1.69.0", "tables"])
      app.tva_drawn.should contain("2 rows hidden by the filter. The note's text is unchanged.")
      app.tva_drawn.first(4).join.should contain("2 of 4 rows")

      app.tva_step("table-filter-leave")
      tva_row_order(app).should eq(["v1.69.0", "tables"])
      app.tva_step("type:x")
      tva_row_order(app).should eq(["v1.69.0", "tables"])

      app.tva_body_text.should eq(TVA_BODY)
      tva_stored(notes, id).should eq(before)
    end
  end

  it "forgets the sort and filter when another note is selected" do
    with_tva_app do |app, notes, id|
      app.tva_step(Burl::UI::App.table_sort_action(3, Burl::UI::TableView::Direction::Falling))
      tva_row_order(app).should eq(["boards", "tables", "v1.69.0", "v1.68.1"])
      other = notes.create(nil, "Other", "plain", format: "markdown")
      app.tva_select!(other.id)
      # The frame that draws the other note, as every selection gets.
      app.tva_drawn
      app.tva_select!(id)
      tva_row_order(app).should eq(["v1.69.0", "v1.68.1", "tables", "boards"])
    end
  end

  it "keeps a table's sort on that table when another table is put above it" do
    # burl-support's V2: keyed by index, the sort moved to the table that
    # slid into index 0, and the release table drew unsorted.
    with_tva_app do |app, _notes, _id|
      app.tva_step(Burl::UI::App.table_sort_action(3, Burl::UI::TableView::Direction::Falling))
      tva_row_order(app).should eq(["boards", "tables", "v1.69.0", "v1.68.1"])
      app.tva_insert_lines!(2, ["| Other |", "| --- |", "| zzz |", "| aaa |", ""])
      tva_row_order(app).should eq(["boards", "tables", "v1.69.0", "v1.68.1"])
      other = app.tva_drawn.select { |l| l == "zzz" || l == "aaa" }
      other.should eq(["zzz", "aaa"])
    end
  end

  it "draws no sort controls or line over a table whose header is past the cell cap" do
    # burl-support's V4: controls past MAX_TABLE_CELLS drew and did
    # nothing, since no action is registered for their ordinals.
    big = (["| A | B |", "| --- | --- |"] + (1..260).map { |i| "| a#{i} | b#{i} |" }).join('\n')
    with_tva_app(big + "\n\n" + "| C | D |\n| --- | --- |\n| c | d |\n") do |app, _notes, _id|
      actions = app.tva_drawn_actions
      # The first table is viewed, with its sort controls; it has no
      # [ + row ] only because its rows already reach the cap (R1, below).
      actions.should contain(Burl::UI::App.table_sort_action(0, Burl::UI::TableView::Direction::Rising))
      actions.should_not contain(Burl::UI::App.table_add_row_action(1))
      actions.any? { |a| a.starts_with?("table-sort-") && a.split(':').last.to_i >= Burl::UI::App::MAX_TABLE_CELLS }.should be_false
      app.tva_drawn.count(&.starts_with?("1 row")).should eq(0)
    end
  end

  it "offers [ + row ] only while the new row's cells are under the cell cap" do
    # burl-support's R1: a row added past MAX_TABLE_CELLS got no caret.
    # 255 rows of 2 cells end at ordinal 510, so one more row fits
    # exactly (510 + 2 = 512); 256 rows end at 512, and it would not.
    rows = ->(n : Int32) { (["| A | B |", "| --- | --- |"] + (1..n).map { |i| "| a#{i} | b#{i} |" }).join('\n') }
    with_tva_app(rows.call(254)) do |app, _notes, _id|
      app.tva_drawn_actions.should contain(Burl::UI::App.table_add_row_action(0))
    end
    with_tva_app(rows.call(255)) do |app, notes, id|
      before = tva_stored(notes, id)
      app.tva_drawn_actions.should contain(Burl::UI::App.table_sort_action(0, Burl::UI::TableView::Direction::Rising))
      app.tva_drawn_actions.should_not contain(Burl::UI::App.table_add_row_action(0))
      app.tva_step(Burl::UI::App.table_add_row_action(0))
      tva_stored(notes, id).should eq(before)
    end
  end

  it "draws a table in the changes view in note order, whatever the reading view's filter" do
    # burl-support's R2: the filter set while reading hid the row whose
    # change the view exists to show.
    with_tva_app do |app, _notes, _id|
      app.tva_step(Burl::UI::App.table_filter_action(0))
      app.tva_step("type:v1.69")
      app.tva_step("table-filter-leave")
      tva_row_order(app).should eq(["v1.69.0"])
      app.tva_step("enable-changes")
      app.tva_step("remote-set:5:| v1.68.1 | shipped | Paul | 2026-11-01 |")
      app.tva_step("toggle-changes")
      app.tva_changes_view?.should be_true
      drawn = app.tva_drawn
      old = drawn.index("v1.68.1donePaul2026-11-01").not_nil!
      fresh = drawn.index("v1.68.1shippedPaul2026-11-01").not_nil!
      (old - fresh).abs.should eq(1)
      {old, fresh}.min.should be > drawn.index("v1.69.0openburl-fb2026-11-07").not_nil!
      {old, fresh}.max.should be < drawn.index("tablesopenlane-tbl2026-11-14").not_nil!
      drawn.any?(&.includes?("hidden by the filter")).should be_false
    end
  end

  it "walks Tab down the rows as drawn" do
    with_tva_app do |app, _notes, _id|
      app.tva_step(Burl::UI::App.table_sort_action(3, Burl::UI::TableView::Direction::Rising))
      # Row 2 (v1.68.1) draws first; its Due cell is ordinal 2 * 4 + 3.
      app.tva_step(Burl::UI::App.table_cell_action(11))
      app.tva_step("table-cell-next")
      # The next row drawn is row 1 (v1.69.0), whose first cell is 4.
      app.tva_focused_cell.should eq(4)
    end
  end
end

describe "[ + row ] in the reading view" do
  it "writes exactly one line after the table's last row, and every other line keeps its identity (frame T3)" do
    with_tva_app do |app, notes, id|
      before_body, before_ids = tva_stored(notes, id)
      app.tva_step(Burl::UI::App.table_add_row_action(0))
      after_body, after_ids = tva_stored(notes, id)

      lines = before_body.split('\n')
      lines.insert(8, "|  |  |  |  |")
      after_body.should eq(lines.join('\n'))
      after_ids.size.should eq(before_ids.size + 1)
      (after_ids[0, 8] + after_ids[9..]).should eq(before_ids)
      # The caret is in the new row's first cell: row 5, column 0.
      app.tva_focused_cell.should eq(5 * 4)
    end
  end

  it "keeps the new row when Esc leaves it" do
    with_tva_app do |app, notes, id|
      app.tva_step(Burl::UI::App.table_add_row_action(0))
      added = tva_stored(notes, id)
      app.tva_step("table-cell-cancel")
      app.tva_focused_cell.should be_nil
      tva_stored(notes, id).should eq(added)
    end
  end

  it "draws the new row last while the table is sorted and the caret is in it" do
    with_tva_app do |app, _notes, _id|
      app.tva_step(Burl::UI::App.table_sort_action(0, Burl::UI::TableView::Direction::Rising))
      app.tva_step(Burl::UI::App.table_add_row_action(0))
      tva_row_order(app).should eq(["boards", "tables", "v1.68.1", "v1.69.0"])
      app.tva_drawn.any?(&.starts_with?("5 rows")).should be_true
      # The new row, by its first cell's action, draws below every other.
      new_row = app.tva_line_of(Burl::UI::App.table_cell_action(5 * 4)).not_nil!
      new_row.should be > app.tva_line_of(Burl::UI::App.table_cell_action(1 * 4)).not_nil!
    end
  end

  it "draws no empty row over a full table when the pane has room for neither the field nor a link" do
    # TABLEVIEW2: a table at MAX_TABLE_CELLS offers no `[ + row ]`, and in a
    # pane too narrow for the field the strip's second line came back with
    # nothing in it. The count stands alone. The asserts on the actions are
    # the fixture's own check: with a field or a link drawn the example
    # proves nothing. 127 body rows of 4 columns, with the header, are 512
    # cells.
    header = "| a | b | c | d |\n| --- | --- | --- | --- |"
    rows = (1..127).map { |i| "| #{i} | x | y | z |" }.join('\n')
    body = "# Full\n\n#{header}\n#{rows}\n\nafter"
    with_tva_app(body) do |app, _notes, _id|
      app.tva_narrow_pane!
      app.tva_drawn_actions.should_not contain(Burl::UI::App.table_add_row_action(0))
      app.tva_drawn_actions.should_not contain(Burl::UI::App.table_filter_action(0))
      drawn = app.tva_drawn
      at = drawn.index(&.starts_with?("127 rows")).not_nil!
      drawn[at + 1].should_not be_empty
    end
  end

  it "keeps the new row drawn while the caret is in it, when a line lands above the table" do
    # burl-support's V3: pinned by source line, the row lost its pin when
    # a line was inserted above, and the filter hid the row the caret was in.
    with_tva_app do |app, _notes, _id|
      app.tva_step(Burl::UI::App.table_filter_action(0))
      app.tva_step("type:v1.6")
      app.tva_step(Burl::UI::App.table_add_row_action(0))
      app.tva_line_of(Burl::UI::App.table_cell_action(5 * 4)).should_not be_nil
      app.tva_insert_lines!(0, ["a line written above"])
      app.tva_frame!
      app.tva_focused_cell.should eq(5 * 4)
      app.tva_line_of(Burl::UI::App.table_cell_action(5 * 4)).should_not be_nil
    end
  end

  it "filters the new row like any other once the caret has left it" do
    with_tva_app do |app, _notes, _id|
      app.tva_step(Burl::UI::App.table_add_row_action(0))
      app.tva_step(Burl::UI::App.table_filter_action(0))
      app.tva_step("type:v1.6")
      # Held last until a frame sees the caret is out of it: the empty row
      # has no "v1.6" in it and draws anyway.
      app.tva_line_of(Burl::UI::App.table_cell_action(5 * 4)).should_not be_nil
      app.tva_frame!
      app.tva_line_of(Burl::UI::App.table_cell_action(5 * 4)).should be_nil
      tva_row_order(app).should eq(["v1.69.0", "v1.68.1"])
    end
  end
end
