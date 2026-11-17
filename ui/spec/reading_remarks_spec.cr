require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# SLICE NAVREMARKS (plan 185, frames NR1-NR9, REVIEW 1340): a markdown
# note's remarks in the reading view, on a real `App` with no window, on
# `remark_editor_spec.cr`'s precedent.
#
# What is asserted here is where the producer puts things -- which row a
# triangle is on, where a card's rows start -- and which mode a press
# leaves the app in. Those are what a golden cannot name. How the
# triangles and cards look is the render scenarios' (`nav-remark-*`).
class Burl::UI::App
  def spec_nr_reload! : Bool
    reload_from_disk!
  end

  def spec_nr_select!(id : Int64) : Nil
    @tree.select_item(id)
    sync_body_to_selection!
  end

  def spec_nr_lines : Array(StyledLine)
    structured_body_lines || [] of StyledLine
  end

  def spec_nr_marks : Array(ReadingMark)
    spec_nr_lines
    @reading_marks
  end

  def spec_nr_cards : Array(ReadingCard)
    spec_nr_lines
    @reading_cards
  end

  def spec_nr_line(line_id : String) : ReadingLine?
    spec_nr_lines
    @reading_lines[line_id]?
  end

  # A 1280x800 window, the size the NR frames were drawn at, laid out as
  # a frame would before drawing (`guidance_scrollbar_spec.cr`'s helper:
  # `#recompute_layout!` reads 0 x 0 back from Raylib with no window).
  def spec_nr_window! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
    @visible_rows = 30
  end

  def spec_nr_mode : Mode
    @mode
  end

  def spec_nr_chip : String
    mode_chip
  end

  def spec_nr_body : RaylibWidgets::TextEditor
    @body_editor
  end

  def spec_nr_type!(text : String) : Nil
    text.each_char { |ch| type_char(ch) }
  end

  # The press the remark editor's frame answers, for the press outside.
  def spec_nr_remark_press!(line : String, mx : Int32, my : Int32) : Bool
    remark_press!(line, mx, my)
  end

  # Where a triangle on view row `row` answers a press, on the reading
  # view's grid with the body scrolled to its top.
  def spec_nr_mark_point(row : Int32) : {Int32, Int32}
    {@body_pane_x + READING_MARK_DX + 2, row * ROW_HEIGHT + body_text_top + 4}
  end
end

# Line 0 is a heading, 1-3 a list, 4 blank, and 5-6 one paragraph: the
# reading view joins lines 5 and 6 onto one row.
private NR_BODY = "# Release checklist\n- Run just check before the tag\n" \
                  "- Tag v1.64.0 once the check is green\n" \
                  "- Write the changelog from the merge bodies\n\n" \
                  "Ship after the check is green. The release notes go to the list\n" \
                  "and the tag goes to sr.ht last."

# The note open in the reading view (mode `Tree`), with `remarks` written
# against its lines by index before the view is laid out.
private def with_nr_app(remarks : Hash(Int32, Int32), body : String = NR_BODY, format : String = "markdown", &)
  previous = ENV["BURL_UI_SETTINGS"]?
  device = ENV["BURL_DEVICE_ID"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV["BURL_DEVICE_ID"] = "0123456789abcdef0123456789abcdef"
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "remarks", body, format: format)
        app = Burl::UI::App.new(notes, db)
        app.spec_nr_window!
        app.spec_nr_reload!
        app.spec_nr_select!(note.id)
        ids = Array(String).new(app.spec_nr_body.line_count) { |row| app.spec_nr_body.line_id(row).not_nil! }
        remarks.each do |row, count|
          count.times { |k| notes.annotate(note.id, ids[row], "remark #{k} on line #{row}") }
        end
        app.refresh_body_remarks!
        app.spec_nr_mode.should eq Burl::UI::App::Mode::Tree
        yield app, notes, note, ids
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      device ? (ENV["BURL_DEVICE_ID"] = device) : ENV.delete("BURL_DEVICE_ID")
    end
  end
end

# The view rows whose characters come from body line `row`.
private def nr_rows_of(app, row : Int32) : Array(Int32)
  start = 0
  row.times { |r| start += app.spec_nr_body.line(r).size + 1 }
  stop = start + app.spec_nr_body.line(row).size
  rows = [] of Int32
  app.spec_nr_lines.each_with_index do |line, i|
    hit = line.spans.any? { |s| s.src.try(&.any? { |o| o >= start && o < stop }) }
    rows << i if hit
  end
  rows
end

describe "remarks in the reading view (SLICE NAVREMARKS)" do
  describe "the triangles" do
    it "puts one on the row each remarked line starts, and none elsewhere (NR1)" do
      with_nr_app({1 => 3, 3 => 1, 5 => 1}) do |app, _, _, ids|
        marks = app.spec_nr_marks
        marks.map(&.line_ids).should eq [[ids[1]], [ids[3]], [ids[5]]]
        marks.map(&.row).should eq [nr_rows_of(app, 1).first, nr_rows_of(app, 3).first, nr_rows_of(app, 5).first]
        # The unremarked lines of the same list and paragraph have none.
        marks.flat_map(&.line_ids).should_not contain ids[2]
        marks.flat_map(&.line_ids).should_not contain ids[6]
      end
    end

    it "puts none on a note with no remarks (the absence control)" do
      with_nr_app({} of Int32 => Int32) do |app|
        app.spec_nr_marks.should be_empty
        app.spec_nr_cards.should be_empty
      end
    end

    it "gives a row where two remarked lines start one triangle holding both, in line order" do
      # Lines 5 and 6 share the paragraph's first row.
      with_nr_app({5 => 1, 6 => 1}) do |app, _, _, ids|
        nr_rows_of(app, 6).first.should eq nr_rows_of(app, 5).first
        app.spec_nr_marks.map(&.line_ids).should eq [[ids[5], ids[6]]]
      end
    end

    it "is not drawn for a note that is not markdown" do
      with_nr_app({0 => 1}, body: "plain line\nanother", format: "plain") do |app|
        app.reading_remarks_shown?.should be_false
        app.spec_nr_marks.should be_empty
      end
    end
  end

  describe "the cards" do
    it "opens none while every line is collapsed, as every note opens" do
      with_nr_app({1 => 3, 5 => 1}) do |app|
        app.spec_nr_cards.should be_empty
      end
    end

    it "opens a list item's card directly under its item (NR3)" do
      with_nr_app({1 => 3, 3 => 1}) do |app, _, _, ids|
        item = nr_rows_of(app, 1)
        app.toggle_reading_mark!(app.spec_nr_marks.first)
        card = app.spec_nr_cards.find(&.line_id.==(ids[1])).not_nil!
        card.first.should eq item.last + 1
        # Header, a time row and a text row per remark, "+ add remark".
        card.rows.should eq 1 + 3 * 2 + 1
        # The next item follows the card.
        nr_rows_of(app, 2).first.should eq card.first + card.rows
      end
    end

    it "opens a paragraph line's card after the whole paragraph, and bands only that line (NR6a)" do
      with_nr_app({5 => 1}) do |app, _, _, ids|
        paragraph = (nr_rows_of(app, 5) + nr_rows_of(app, 6)).uniq.sort
        app.toggle_reading_mark!(app.spec_nr_marks.first)
        card = app.spec_nr_cards.first
        card.line_id.should eq ids[5]
        card.first.should eq paragraph.last + 1
        app.spec_nr_line(ids[5]).not_nil!.whole.should be_false
      end
    end

    it "bands a line alone on its row across the row (the control for the above)" do
      with_nr_app({1 => 1}) do |app, _, _, ids|
        app.spec_nr_line(ids[1]).not_nil!.whole.should be_true
      end
    end

    it "opens both cards of a shared row, in line order, and closes them together" do
      with_nr_app({5 => 1, 6 => 2}) do |app, _, _, ids|
        mark = app.spec_nr_marks.first
        app.toggle_reading_mark!(mark)
        cards = app.spec_nr_cards
        cards.map(&.line_id).should eq [ids[5], ids[6]]
        cards[1].first.should eq cards[0].first + cards[0].rows
        app.toggle_reading_mark!(app.spec_nr_marks.first)
        app.spec_nr_cards.should be_empty
      end
    end

    it "is the source editor's card set: kept open across views (REVIEW 1340 item 6)" do
      with_nr_app({1 => 1}) do |app, _, _, ids|
        app.toggle_reading_mark!(app.spec_nr_marks.first)
        app.remark_card_open?(ids[1]).should be_true
      end
    end
  end

  describe "a press" do
    it "on a triangle opens and closes its card, and stays in the reading view" do
      with_nr_app({1 => 1}) do |app, _, _, ids|
        x, y = app.spec_nr_mark_point(app.spec_nr_marks.first.row)
        app.reading_remark_press!(x, y).should be_true
        app.remark_card_open?(ids[1]).should be_true
        app.spec_nr_mode.should eq Burl::UI::App::Mode::Tree
        app.reading_remark_press!(x, y).should be_true
        app.remark_card_open?(ids[1]).should be_false
      end
    end

    it "one row below the triangle is not the triangle's (the control)" do
      with_nr_app({1 => 1}) do |app, _, _, ids|
        x, y = app.spec_nr_mark_point(app.spec_nr_marks.first.row + 1)
        app.reading_remark_press!(x, y).should be_false
        app.remark_card_open?(ids[1]).should be_false
      end
    end
  end

  describe "replying from the reading view (NR4)" do
    it "keeps the note in the reading view while the remark has the keyboard" do
      with_nr_app({1 => 1}) do |app, _, _, ids|
        app.toggle_reading_mark!(app.spec_nr_marks.first)
        app.begin_remark!(ids[1])
        app.spec_nr_mode.should eq Burl::UI::App::Mode::EditRemark
        app.remark_reading?.should be_true
        app.reading_remarks_shown?.should be_true
        app.spec_nr_lines.should_not be_empty
        app.spec_nr_chip.should eq Burl::UI::Footer::NAV
      end
    end

    it "lays the editor's rows into the card in place of the add row" do
      with_nr_app({1 => 1}) do |app, _, _, ids|
        app.toggle_reading_mark!(app.spec_nr_marks.first)
        closed = app.spec_nr_cards.first.rows
        app.begin_remark!(ids[1])
        card = app.spec_nr_cards.first
        card.editor.should_not be_nil
        card.rows.should eq closed - 1 + app.remark_editor_rows(1000)
      end
    end

    it "returns to the reading view, not the editor, on cancel" do
      with_nr_app({1 => 1}) do |app, _, _, ids|
        app.toggle_reading_mark!(app.spec_nr_marks.first)
        app.begin_remark!(ids[1])
        app.cancel_remark!
        app.spec_nr_mode.should eq Burl::UI::App::Mode::Tree
        app.remark_reading?.should be_false
      end
    end

    it "writes the remark, returns to the reading view, and shows it in the open card" do
      with_nr_app({1 => 1}) do |app, notes, note, ids|
        app.toggle_reading_mark!(app.spec_nr_marks.first)
        before = app.spec_nr_cards.first.rows
        app.begin_remark!(ids[1])
        app.spec_nr_type!("and close the ticket")
        body = app.spec_nr_body.text
        app.commit_remark!.should be_true
        app.spec_nr_mode.should eq Burl::UI::App::Mode::Tree
        notes.annotations(note.id).map(&.text).should contain "and close the ticket"
        # The memo was rebuilt for the new remark: two more rows.
        app.spec_nr_cards.first.rows.should eq before + 2
        # Typing into the remark never reached the body.
        app.spec_nr_body.text.should eq body
      end
    end

    it "hands a press outside the editor to the reading view's click, not the source editor" do
      with_nr_app({1 => 1, 3 => 1}) do |app, _, _, ids|
        app.toggle_reading_mark!(app.spec_nr_marks.first)
        app.begin_remark!(ids[1])
        # The press lands on line 3's triangle, outside the editor. Only the
        # reading view's click opens line 3's card; the source editor's
        # frame would leave it closed, and the mode alone could not tell
        # the two apart (both end outside EditRemark here).
        mark = app.spec_nr_marks.find(&.line_ids.includes?(ids[3])).not_nil!
        x, y = app.spec_nr_mark_point(mark.row)
        app.spec_nr_remark_press!(ids[1], x, y).should be_true
        app.spec_nr_mode.should eq Burl::UI::App::Mode::Tree
        app.remark_card_open?(ids[3]).should be_true
        # The editor stays open, unfocused, with its draft (S2d's rule).
        app.remark_editing_line.should eq ids[1]
      end
    end

    it "is refused in the reading view of a note that is not markdown" do
      with_nr_app({0 => 1}, body: "plain line\nanother", format: "plain") do |app, _, _, ids|
        app.begin_remark!(ids[0])
        app.spec_nr_mode.should eq Burl::UI::App::Mode::Tree
      end
    end
  end

  # burl-support's F1, ruled (a) by the coordinator on 2026-11-16 and put
  # to Paul as REVIEW 1340's as-built item: a line the reading view draws
  # no character of takes the nearest drawn row of its block.
  describe "a remark on a line the view draws no text for (F1)" do
    # The mark holding `line_id`, or nil: every remarked line must have one.
    mark_of = ->(app : Burl::UI::App, line_id : String) { app.spec_nr_marks.find(&.line_ids.includes?(line_id)) }

    it "puts an opening fence's triangle on the first code row, and a closing fence's on the last" do
      with_nr_app({0 => 1, 3 => 1}, body: "```crystal\nputs 1\nputs 2\n```\n\nafter") do |app, _, _, ids|
        mark_of.call(app, ids[0]).not_nil!.row.should eq nr_rows_of(app, 1).first
        mark_of.call(app, ids[3]).not_nil!.row.should eq nr_rows_of(app, 2).last
      end
    end

    # A table's cells carry no `src`, so every line of it shares the
    # header row's triangle: the header, the delimiter and a body row.
    it "puts a table's delimiter and body rows on its header row's triangle" do
      with_nr_app({0 => 1, 1 => 1, 2 => 1}, body: "| a | b |\n|---|---|\n| 1 | 2 |\n\nafter") do |app, _, _, ids|
        marks = app.spec_nr_marks
        marks.size.should eq 1
        marks.first.line_ids.should eq [ids[0], ids[1], ids[2]]
        app.spec_nr_lines[marks.first.row].spans.should_not be_empty
      end
    end

    it "puts a blank line's on the next block's first row, sharing its triangle" do
      # Line 4 is the blank line between the list and the paragraph.
      with_nr_app({4 => 1, 5 => 1}) do |app, _, _, ids|
        mark = mark_of.call(app, ids[4]).not_nil!
        mark.row.should eq nr_rows_of(app, 5).first
        mark.line_ids.should eq [ids[4], ids[5]]
      end
    end

    it "puts a blank line at the note's end on the last drawn row" do
      with_nr_app({2 => 1}, body: "only line\n\n") do |app, _, _, ids|
        mark_of.call(app, ids[2]).not_nil!.row.should eq nr_rows_of(app, 0).last
      end
    end

    it "gives a thematic break, a link reference definition, an HTML comment and an empty heading a triangle" do
      body = "before\n\n---\n\n[x]: https://example.com\n\n<!-- aside -->\n\n#\n\nsee [x] after"
      with_nr_app({2 => 1, 4 => 1, 6 => 1, 8 => 1}, body: body) do |app, _, _, ids|
        [2, 4, 6, 8].each { |line| mark_of.call(app, ids[line]).should_not be_nil }
        # Each lands at or after the drawn line before it, and no later than
        # the last row: never on an earlier block.
        mark_of.call(app, ids[2]).not_nil!.row.should be > nr_rows_of(app, 0).last
      end
    end

    it "opens the card of a line with no drawn text after its block" do
      with_nr_app({0 => 1}, body: "```crystal\nputs 1\n```\n\nafter") do |app, _, _, ids|
        app.toggle_reading_mark!(mark_of.call(app, ids[0]).not_nil!)
        card = app.spec_nr_cards.first
        card.line_id.should eq ids[0]
        card.first.should eq nr_rows_of(app, 1).last + 1
      end
    end
  end

  # The box's golden run, after the rebase onto ae97d8de: the six away-*
  # render scenarios crashed with `PathEmptyRefused`. The producer read
  # the remarks from the database inside the body's memo, and with the
  # notebook moved away that read was refused (the refusal is raised
  # where a connection is opened). It now lays them out from
  # `#refresh_body_remarks!`' last read, the same read the memo's key
  # (`@remark_signature`) is made from. When a read opens a connection
  # is not something a spec here can arrange, so the away-* scenarios
  # witness the crash; this example, that the producer reads nothing.
  describe "the remarks it lays out" do
    it "are the last refresh's, not a read of its own" do
      with_nr_app({1 => 1}) do |app, notes, note, ids|
        notes.annotate(note.id, ids[1], "a second remark, with no refresh after it")
        # The open card changes the memo's key, so the producer runs.
        app.open_remark_card!(ids[1])
        before = app.spec_nr_cards.first.rows
        # The control: once refreshed, the card has the second remark's rows.
        app.refresh_body_remarks!
        after = app.spec_nr_cards.first.rows
        after.should be > before
      end
    end
  end
end
