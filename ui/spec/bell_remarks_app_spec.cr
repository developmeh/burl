require "./spec_helper"
require "../src/burl_ui/*"

# Plan 369, REVIEW 1522 S2: a Remarks row opens its line's card with the
# caret on it, and opening a card -- from the bell, the gutter or CONTEXT --
# is reading it (item 2), so the line's remarks stop being new. What the
# frames draw is in the render scenarios `bell-remarks-*`; this file holds
# what the click and the card decide. Helpers are prefixed `br`, since every
# ui spec shares one binary.
class Burl::UI::App
  def br_refresh! : Nil
    refresh_seen!
  end

  def br_bell : Burl::Bell::Summary
    @bell.not_nil!
  end

  def br_click_remark_row!(index : Int32) : Nil
    @bell_tab = BellFace::Tab::Remarks
    open_bell_remark!(index)
  end

  def br_note_id : Int64?
    @body_note_id
  end

  def br_card_open?(line_id : String) : Bool
    remark_card_open?(line_id)
  end

  def br_open_card!(line_id : String) : Nil
    open_remark_card!(line_id)
  end

  def br_sync! : Nil
    sync_body_to_selection!
  end

  def br_select!(id : Int64) : Nil
    navigate_to!(id)
    sync_body_to_selection!
  end
end

private BR_AGENT = "burl-mcp on lenovo"

private def br_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Other", body: "Nothing remarked here.")
        host = notes.create(nil, "Host", body: "first line\nsecond line\nthird line")
        lines = notes.blocks.of(host.id).map(&.stable_id)
        notes.annotate(host.id, lines[0], "on the first", BR_AGENT)
        notes.annotate(host.id, lines[2], "on the third", BR_AGENT)
        notes.annotate(host.id, lines[2], "a reply", BR_AGENT)
        db.save
        app = Burl::UI::App.new(notes, db)
        app.br_refresh!
        # The fixture fired: three remarks are new, on two lines.
        app.br_bell.remarks.should eq(3)
        app.br_bell.remarking.size.should eq(2)
        yield app, notes, host.id, lines
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "REVIEW 1522 S2: the bell's Remarks rows and reading a card" do
  it "opens a row's note with its line's card open, and the line's remarks stop being new" do
    br_app do |app, _notes, id, lines|
      row = app.br_bell.remarking.index! { |r| r.line_id == lines[2] }
      app.br_click_remark_row!(row)
      app.br_note_id.should eq(id)
      app.br_card_open?(lines[2]).should be_true
      app.br_bell.remarks.should eq(1)
      app.br_bell.remarking.map(&.line_id).should eq([lines[0]])
    end
  end

  it "reads a line opened from anywhere, not only the bell: its card opened directly" do
    br_app do |app, _notes, id, lines|
      app.br_select!(id)
      app.br_open_card!(lines[0])
      app.br_bell.remarks.should eq(2)
      app.br_bell.remarking.map(&.line_id).should eq([lines[2]])
    end
  end
end
