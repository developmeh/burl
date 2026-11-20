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

  def br_open_cards!(line_ids : Array(String)) : Nil
    open_remark_cards!(line_ids)
  end

  def br_sync! : Nil
    sync_body_to_selection!
  end

  def br_open_updates_remarks! : Nil
    open_updates!(remarks: true)
  end

  def br_updates_remarked : Array(Burl::Updates::Row)
    @updates_remarked
  end

  # A press in the middle of the first row's target, as a click lands:
  # through `#updates_targets`, which is what carries a row's line.
  def br_press_first_updates_row! : Nil
    hit = updates_targets.find!(&.target.row?)
    x, y, w, h = hit.rect
    updates_click(x + w // 2, y + h // 2)
  end

  def br_back_offered? : Bool
    updates_back_offered?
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

  # S3 (item 3): the Updates view's remarks chip lists the note, and its
  # row lands on the remarked line with the card open, as the bell's does,
  # with '← Updates' offered back.
  it "lists remarked notes under the Updates view's remarks chip, and a row opens the line's card" do
    br_app do |app, _notes, id, lines|
      app.br_open_updates_remarks!
      list = app.br_updates_remarked
      list.map(&.note_id).should eq([id])
      list[0].remarks.should eq(3)
      list[0].remark_line.should eq(lines[2])
      app.br_press_first_updates_row!
      app.br_note_id.should eq(id)
      app.br_card_open?(lines[2]).should be_true
      app.br_back_offered?.should be_true
      app.br_bell.remarks.should eq(1)
    end
  end

  # Expand all opens many cards at once, and reads them all in one write
  # (burl-support2, on S2).
  it "reads every line opened at once, as Expand all opens them" do
    br_app do |app, _notes, id, lines|
      app.br_select!(id)
      app.br_open_cards!([lines[0], lines[2]])
      app.br_card_open?(lines[0]).should be_true
      app.br_card_open?(lines[2]).should be_true
      app.br_bell.remarks.should eq(0)
    end
  end
end
