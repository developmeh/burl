require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# Plan 2875, slice BADDATE (note 2910): a date that is not a date has a
# wave under it in a todo.txt note, read or edited, and the pointer resting
# on it opens one sentence. Each `bt_` helper is this file's own: every ui
# spec compiles into one binary.
class Burl::UI::App
  # Opens the note, as the tree does. Until one is open the pane is empty.
  def bt_open!(id : Int64) : Nil
    # 7 px a character: a headless App has no font, so its own measure is 0.
    @path_row_measure = ->(s : String) { s.size * 7 }
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(INITIAL_TREE_PANE_WIDTH)
    @tree.replace_items(@notes.all)
    @tree.reveal(id)
    sync_body_to_selection!
  end

  def bt_text : String
    @body_editor.text
  end

  # The dates marked in the reading view, as drawn: the token and the value.
  def bt_read : Array({String, String})
    (structured_body_lines || [] of StyledLine).flat_map(&.spans).compact_map do |span|
      span.bad_date.try { |spot| {span.text, spot.date.value} }
    end
  end

  # The dates marked in the editor, by row.
  def bt_edited : Array({Int32, String})
    edited_bad_dates(body_layout).each_with_index.flat_map { |bad, row| bad.map { |b| {row, b.value} } }.to_a
  end

  # A frame's drawing puts a date at these pixels.
  def bt_drawn!(row : Int32, date : Burl::BadDates::BadDate, x : Int32, y : Int32, w : Int32) : Nil
    @drawn_bad_dates << DrawnBadDate.new(BadDateSpot.new(row, date), x, y, w)
  end

  def bt_at(x : Int32, y : Int32) : String?
    bad_date_at(x, y).try(&.date.value)
  end

  def bt_rest!(x : Int32, y : Int32, seconds : Float64) : String?
    bad_date_tick!(bad_date_at(x, y), seconds, false)
    @bad_date_tip.shown.try(&.date.message)
  end

  def bt_edit! : Nil
    @mode = Mode::EditBody
  end
end

private def bt_app(body : String, format : String = "todotxt", &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Todo", format: format, body: body)
        app = Burl::UI::App.new(notes, db)
        app.bt_open!(note.id)
        yield app
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "a date that is not a date (note 2910)" do
  it "is marked in the reading view, on its own line's token alone" do
    bt_app("Call Mom due:2026-08-30\nPay rent due:2026-02-30 rec:1m\nBook flights due:tomorrow @errands\nx Renew due:2026-02-31") do |app|
      app.bt_read.should eq([{"due:2026-02-30", "2026-02-30"}, {"due:tomorrow", "tomorrow"}])
    end
  end

  # Predicted: the reading view leaves a creation date out, so it has none
  # to mark; the editor shows the line as it is written.
  it "is marked at the start of a line only while the note is edited" do
    bt_app("2026-13-01 Pay rent due:2026-08-30") do |app|
      app.bt_read.should be_empty
      app.bt_edit!
      app.bt_edited.should eq([{0, "2026-13-01"}])
    end
  end

  it "is not marked in a markdown checkbox or a plain note" do
    {"markdown", "plain"}.each do |format|
      bt_app("- [ ] Pay rent due:2026-02-30", format) do |app|
        app.bt_text.should eq "- [ ] Pay rent due:2026-02-30"
        app.bt_read.should be_empty
        app.bt_edit!
        app.bt_edited.flat_map(&.[1]).should be_empty
      end
    end
  end

  it "opens its sentence after a second of rest, and closes it when the pointer leaves" do
    bt_app("Pay rent due:2026-02-30") do |app|
      bad = Burl::BadDates.of(Todotxt.parse_line("Pay rent due:2026-02-30"))[0]
      app.bt_drawn!(0, bad, 500, 60, 80)
      app.bt_at(499, 65).should be_nil
      app.bt_at(500, 65).should eq "2026-02-30"
      app.bt_at(580, 65).should be_nil
      app.bt_rest!(510, 65, 0.0).should be_nil
      app.bt_rest!(510, 65, 0.9).should be_nil
      app.bt_rest!(510, 65, 0.2).should eq "2026-02-30 is not a date."
      app.bt_rest!(400, 65, 0.0).should be_nil
    end
  end
end
