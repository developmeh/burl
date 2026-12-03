require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 185 S2b: the source editor's visual rows are one list, `BodyRows`,
# and a row that is not in the buffer (a card slot) moves every reader
# of a row together. Nothing draws a slot yet; the annotation card is
# S2c. So the app-level examples plant a synthetic slot through the spec
# hook below, and each is written so the pre-S2b arithmetic gives a
# DIFFERENT answer: "visual row = offset + (y - top) // ROW_HEIGHT, used
# as a wrapped index" lands N lines low under an N-row slot, and
# "follow the wrapped index" scrolls the caret under the slot.
#
# Fit for which buffer line a click resolves to and where the scroll
# goes. Not fit for pixels: there is no window, so every click is at the
# text's left edge, where `#visual_column_for_pixel` answers column 0
# without measuring a glyph.
class Burl::UI::App
  def spec_rows_setup!(slots : Array(BodyRows::Slot), visible_rows : Int32) : Nil
    @body_card_slots = slots
    @body_wrap = RaylibWidgets::TextEditor::WrapWidth.columns(200)
    @visible_rows = visible_rows
  end

  def spec_rows_select!(id : Int64) : Nil
    @tree.select_item(id)
    sync_body_to_selection!
  end

  def spec_rows_reload! : Bool
    reload_from_disk!
  end

  # Where visual row `visual` is drawn, by the same `BodyRows` the draw
  # pass uses, so the click below aims at a row and not at a formula.
  def spec_rows_y(visual : Int32) : Int32
    body_rows.y_of(visual, @body_scroll.offset, body_text_top)
  end

  def spec_rows_click!(visual : Int32) : Nil
    position_body_cursor(body_text_x, spec_rows_y(visual) + 1, false)
  end

  def spec_rows_caret_row : Int32
    @body_editor.cursor.row
  end

  def spec_rows_put_caret!(row : Int32) : Nil
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, 0))
  end

  def spec_rows_move!(kind : Symbol) : Nil
    input_move_visual(kind, false)
  end

  # The link picker anchors under the caret; its y is the row the caret
  # is DRAWN on. Column 0, so the x half measures an empty prefix.
  def spec_rows_picker_y : Int32?
    link_picker_caret_pixel.try(&.[1])
  end

  # What the draw pass does before it draws: the scrollbar counts visual
  # rows and follows the primary caret.
  def spec_rows_follow! : Int32
    wrapped = body_wrapped_lines
    caret = body_layout.visual_index_of(display_pos(@body_editor.cursor), wrapped) || 0
    scroll_body_to_caret!(body_rows(wrapped), caret)
    @body_scroll.offset
  end
end

private def wl(row : Int32, start : Int32, text : String) : RaylibWidgets::TextEditor::WrappedLine
  RaylibWidgets::TextEditor::WrappedLine.new(row, start, text)
end

private def rows_of(n : Int32) : Array(RaylibWidgets::TextEditor::WrappedLine)
  (0...n).map { |i| wl(i, 0, "line #{i}") }
end

private def with_rows_app(slots : Array(Burl::UI::BodyRows::Slot), visible_rows : Int32, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "rows", (0...8).map { |i| "line #{i}" }.join('\n'))
        app = Burl::UI::App.new(notes, db)
        app.spec_rows_reload!
        app.spec_rows_select!(note.id)
        app.spec_rows_setup!(slots, visible_rows)
        yield app
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# A 3-row slot under buffer line 1: lines 0 and 1 are visual rows 0 and
# 1, the slot is 2..4, and line 2 is visual row 5.
private SLOT_UNDER_1 = [Burl::UI::BodyRows::Slot.new(after_row: 1, rows: 3)]

describe Burl::UI::BodyRows do
  it "with no slots, is the arithmetic it replaced: every visual row is its wrapped index" do
    rows = Burl::UI::BodyRows.new(rows_of(5), Burl::UI::BodyRows::NO_SLOTS, 22)
    rows.size.should eq 5
    5.times do |i|
      rows.visual_of(i).should eq i
      rows.wrapped_at(i).should eq i
      rows.slot_at(i).should be_nil
      rows.y_of(i, 2, 40).should eq((i - 2) * 22 + 40)
      rows.visual_at(rows.y_of(i, 2, 40) + 21, 2, 40).should eq i
    end
  end

  it "puts a slot's rows after its line and moves every row below it" do
    rows = Burl::UI::BodyRows.new(rows_of(4), SLOT_UNDER_1, 22)
    rows.size.should eq 7
    rows.visual_of(1).should eq 1
    rows.visual_of(2).should eq 5
    rows.visual_of(3).should eq 6
    (2..4).each do |v|
      rows.wrapped_at(v).should be_nil
      rows.slot_at(v).should eq SLOT_UNDER_1[0]
    end
    rows.wrapped_at(5).should eq 2
  end

  it "hangs a slot under a wrapped line's LAST segment, not its first" do
    wrapped = [wl(0, 0, "aaaa"), wl(0, 4, "bbbb"), wl(1, 0, "next")]
    rows = Burl::UI::BodyRows.new(wrapped, [Burl::UI::BodyRows::Slot.new(after_row: 0, rows: 2)], 22)
    rows.wrapped_at(0).should eq 0
    rows.wrapped_at(1).should eq 1
    rows.slot_at(2).should_not be_nil
    rows.slot_at(3).should_not be_nil
    rows.visual_of(2).should eq 4
  end

  it "stacks two slots on one line in the order given" do
    a = Burl::UI::BodyRows::Slot.new(after_row: 0, rows: 1)
    b = Burl::UI::BodyRows::Slot.new(after_row: 0, rows: 2)
    rows = Burl::UI::BodyRows.new(rows_of(2), [a, b], 22)
    rows.slot_at(1).should eq a
    rows.slot_at(2).should eq b
    rows.slot_at(3).should eq b
    rows.visual_of(1).should eq 4
  end

  it "ignores a slot under a line the buffer does not have" do
    rows = Burl::UI::BodyRows.new(rows_of(2), [Burl::UI::BodyRows::Slot.new(after_row: 9, rows: 3)], 22)
    rows.size.should eq 2
  end

  it "answers nil above the first row and past the last" do
    rows = Burl::UI::BodyRows.new(rows_of(2), SLOT_UNDER_1, 22)
    rows.wrapped_at(-1).should be_nil
    rows.slot_at(-1).should be_nil
    rows.wrapped_at(rows.size).should be_nil
  end

  # A row above the first is no slot's, even when the last row is one: a
  # negative index into the row list would count from its end, and name
  # the card hanging under the last line.
  it "names no slot owner above the first row, with a card under the last line" do
    rows = Burl::UI::BodyRows.new(rows_of(2), SLOT_UNDER_1, 22)
    rows.slot_index_at(rows.size - 1).should eq 0
    rows.slot_index_at(-1).should be_nil
    rows.slot_index_at(rows.size).should be_nil
  end

  it "rounds a slot's pixel height UP to whole rows, and never to zero" do
    Burl::UI::BodyRows.slot_rows(0, 22).should eq 1
    Burl::UI::BodyRows.slot_rows(1, 22).should eq 1
    Burl::UI::BodyRows.slot_rows(22, 22).should eq 1
    Burl::UI::BodyRows.slot_rows(23, 22).should eq 2
  end
end

describe "the source editor over a card slot (plan 185 S2b)" do
  it "control: with no slot, a click on visual row 5 lands on line 5" do
    with_rows_app(Burl::UI::BodyRows::NO_SLOTS, 20) do |app|
      app.spec_rows_click!(5)
      app.spec_rows_caret_row.should eq 5
    end
  end

  it "a click on the row a line is drawn on, below a slot, lands on that line" do
    # Line 2 is drawn on visual row 5. The old arithmetic read row 5 as
    # wrapped index 5 and put the caret on line 5.
    with_rows_app(SLOT_UNDER_1, 20) do |app|
      app.spec_rows_click!(5)
      app.spec_rows_caret_row.should eq 2
    end
  end

  it "a click on a slot's row moves no caret" do
    with_rows_app(SLOT_UNDER_1, 20) do |app|
      app.spec_rows_put_caret!(6)
      app.spec_rows_click!(3)
      app.spec_rows_caret_row.should eq 6
    end
  end

  it "Up and Down step over the slot: they move by buffer line" do
    with_rows_app(SLOT_UNDER_1, 20) do |app|
      app.spec_rows_put_caret!(1)
      app.spec_rows_move!(:down)
      app.spec_rows_caret_row.should eq 2
      app.spec_rows_move!(:up)
      app.spec_rows_caret_row.should eq 1
    end
  end

  it "the view follows the caret's DRAWN row, so a slot above cannot hide it" do
    # Four rows visible. Line 4 is drawn on visual row 7 (3 slot rows
    # above it), so the view must start at 4 or later. Following the
    # wrapped index 4 instead gives offset 1, and rows 1..4 do not
    # include row 7.
    with_rows_app(SLOT_UNDER_1, 4) do |app|
      app.spec_rows_put_caret!(4)
      offset = app.spec_rows_follow!
      offset.should be <= 7
      (offset + 4).should be > 7
    end
  end

  it "the scrollbar counts the slot's rows, so the last line can still be reached" do
    # Eight lines plus three slot rows is eleven visual rows, and the
    # last line is drawn on row 10. A scrollbar told "8 rows" clamps the
    # offset at 8 - 4 = 4, and rows 4..7 do not include row 10.
    with_rows_app(SLOT_UNDER_1, 4) do |app|
      app.spec_rows_put_caret!(7)
      offset = app.spec_rows_follow!
      offset.should be <= 10
      (offset + 4).should be > 10
    end
  end

  it "the link picker anchors on the row the caret is drawn on, below a slot" do
    # Caret on line 2, drawn on visual row 5. The old arithmetic put the
    # picker on row 2's y, inside the slot.
    with_rows_app(SLOT_UNDER_1, 20) do |app|
      app.spec_rows_put_caret!(2)
      app.spec_rows_follow!
      app.spec_rows_picker_y.should eq app.spec_rows_y(5)
    end
  end
end
