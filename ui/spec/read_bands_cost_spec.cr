require "./spec_helper"
require "../src/burl_ui/*"

# Plan 285, BUG READSEL (todo 2136): Ctrl+F in the reading view of a long
# note cost about 1.5 s a frame on Paul's machine (note 284: 56 KB of
# markdown). Every frame called `#read_selection_rows` once per match, and
# each call walked every laid-out row of the whole note and allocated an
# array per row. So the cost was matches x rows, every frame, even with
# nothing changing.
#
# This file holds the cost: what one frame of find bands allocates, which
# rows a frame works out, and when the kept bands are worked out again. The
# band geometry is checked in `read_bands_spec.cr` and by the render
# scenarios (`note-find-*`, `read-selection-*`): an app with no window
# measures every glyph as 0 wide, so here no band has any width to draw.
class Burl::UI::App
  def rbc_select!(id : Int64) : Nil
    @tree.replace_items(@notes.all)
    @tree.select_item(id)
    sync_body_to_selection!
  end

  def rbc_find!(query : String) : Nil
    run_script("note-find")
    @note_find_field.set(query)
  end

  def rbc_lines : Array(StyledLine)
    read_caret_lines || raise "no reading view"
  end

  def rbc_match_count : Int32
    refresh_note_find!
    @note_find_matches.size
  end

  # One frame's find bands, and the bytes it allocated. The lines are
  # fetched inside the frame, as `#draw_body_pane` fetches them: working
  # out the matches lays the note out again with its done tasks shown
  # (`#note_find_reading_text`), so the frame after a recompute draws from
  # a new array and pays for one layout. The examples measure the frame
  # after that one.
  def rbc_frame_bytes : Int64
    before = GC.stats.total_bytes
    draw_note_find_reading(rbc_lines)
    (GC.stats.total_bytes - before).to_i64
  end

  def rbc_scroll_by!(rows : Int32) : Nil
    lines = rbc_lines
    @body_scroll.update(lines.size, body_visible_rows)
    @body_scroll.scroll_to(@body_scroll.offset + rows)
  end

  def rbc_scroll_offset : Int32
    @body_scroll.offset
  end

  def rbc_rows_in_view : Range(Int32, Int32)
    read_rows_in_view(rbc_lines)
  end

  def rbc_visible_rows : Int32
    body_visible_rows
  end
end

# 800 list items, each its own laid-out row, with "the" twice in each.
private RBC_BODY = (1..800).map { |i| "- item #{i}: the cat and the dog" }.join('\n') + "\n"

private def with_rbc_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Long", RBC_BODY, format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.rbc_select!(note.id)
        yield app
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# Well above what a frame of ~20 visible rows needs, and far below the
# matches x rows of the old path (1,600 x 800 array allocations, tens of MB).
private RBC_FRAME_LIMIT = 256 * 1024

describe "the reading view's find bands (BUG READSEL)" do
  it "has the note and the matches this file is about" do
    with_rbc_app do |app|
      app.rbc_find!("the")
      app.rbc_lines.size.should be >= 800
      app.rbc_match_count.should eq 1600
    end
  end

  it "allocates almost nothing on a frame where nothing changed" do
    with_rbc_app do |app|
      app.rbc_find!("the")
      2.times { app.rbc_frame_bytes }
      app.rbc_frame_bytes.should be < RBC_FRAME_LIMIT
    end
  end

  it "pays for the rows in view, not the note, when the pane scrolls" do
    with_rbc_app do |app|
      app.rbc_find!("the")
      2.times { app.rbc_frame_bytes }
      app.rbc_scroll_by!(400)
      app.rbc_scroll_offset.should be > 0
      app.rbc_frame_bytes.should be < RBC_FRAME_LIMIT
    end
  end

  # With no window the pane holds one row, so a frame that worked out every
  # row of the note would still allocate too little for the limit above to
  # notice. So the rows a frame works out are asked for directly.
  it "works out the rows in view and no others" do
    with_rbc_app do |app|
      app.rbc_find!("the")
      app.rbc_frame_bytes
      app.rbc_scroll_by!(400)
      offset = app.rbc_scroll_offset
      offset.should be > 0
      app.rbc_rows_in_view.should eq(offset...(offset + app.rbc_visible_rows))
    end
  end
end

describe Burl::UI::App::ReadBandsMemo do
  it "works the bands out again only when the lines, the ranges or the rows move" do
    memo = Burl::UI::App::ReadBandsMemo.new
    lines = [] of Burl::UI::App::StyledLine
    ranges = [{0, 4}, {9, 12}]
    computed = 0
    fetch = ->(l : Array(Burl::UI::App::StyledLine), r : Array({Int32, Int32}), rows : Range(Int32, Int32)) do
      memo.fetch(l, r, rows) { computed += 1; [] of Burl::UI::App::ReadBand }
    end

    fetch.call(lines, ranges, 0...20)
    fetch.call(lines, ranges.dup, 0...20)
    computed.should eq 1

    ranges << {20, 22}
    fetch.call(lines, ranges, 0...20)
    computed.should eq 2
    # Kept as a copy: the caller's array changing under it is a move.
    ranges.pop
    fetch.call(lines, ranges, 0...20)
    computed.should eq 3

    fetch.call(lines, ranges, 1...21)
    computed.should eq 4

    # Equal but not the same array: new lines, laid out again.
    fetch.call([] of Burl::UI::App::StyledLine, ranges, 1...21)
    computed.should eq 5
  end
end
