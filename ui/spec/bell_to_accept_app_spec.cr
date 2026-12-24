require "./spec_helper"
require "../src/burl_ui/*"

# The bell's To accept tab (REVIEW 3022): what a press on it does and when
# its list is read. What the frames draw is in the render scenarios
# `bell-to-accept-*`. Helpers are prefixed `bta`, since every ui spec
# shares one binary.
class Burl::UI::App
  def bta_refresh! : Nil
    refresh_seen!
  end

  def bta_open_tab! : Nil
    @actions["open-bell"].call
    press_bell_target!(BellTarget::Tab, BellFace::Tab::ToAccept.value.to_i64)
  end

  def bta_tab : BellFace::Tab
    @bell_tab
  end

  def bta_rows : Array(String)
    to_accept_items.map { |item| item.kind.row? ? "#{item.text}|#{item.word}" : item.text }
  end

  # Every target the tab's rows add, at a fixed place: its kind and note.
  def bta_targets : Array({BellTarget, Int64?})
    to_accept_targets(0, 0, 440).map { |(kind, _, id)| {kind, id} }
  end

  def bta_press_row!(id : Int64) : Nil
    press_bell_target!(BellTarget::Row, id)
  end

  def bta_note_id : Int64?
    @body_note_id
  end

  def bta_bell : Burl::Bell::Summary
    @bell.not_nil!
  end
end

private BTA_SCHEDULED = "Recipe: r\n  Schedule: every day at 07:00\n  Archive [[Inbox]]"
private BTA_BY_HAND   = "Recipe: r\n  Archive [[Inbox]]"

private def bta_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Inbox")
        tidy = notes.create(nil, "Tidy", body: BTA_SCHEDULED, format: "recipe")
        notes.create(nil, "By hand", body: BTA_BY_HAND, format: "recipe")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.bta_refresh!
        yield app, notes, db, tidy
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "REVIEW 3022: the bell's To accept tab" do
  it "lists a scheduled recipe that is not accepted here, and not one that runs by hand" do
    bta_app do |app, _notes, _db, _tidy|
      app.bta_open_tab!
      app.mode.bell?.should be_true
      app.bta_tab.should eq(Burl::UI::BellFace::Tab::ToAccept)
      app.to_accept_count.should eq(1)
      app.bta_rows.should eq(["RECIPES THAT START BY THEMSELVES", "Tidy|schedule"])
    end
  end

  it "opens the row's note and accepts nothing" do
    bta_app do |app, notes, db, tidy|
      app.bta_open_tab!
      app.bta_targets.should eq([{Burl::UI::App::BellTarget::Row, tidy.id.as(Int64?)}])
      app.bta_press_row!(tidy.id)
      app.mode.bell?.should be_false
      app.bta_note_id.should eq(tidy.id)
      Burl::Recipe::Acceptance.new(db.db, notes).accepted?(tidy.id).should be_false
      db.db.scalar("SELECT COUNT(*) FROM recipe_acceptance").should eq(0)
    end
  end

  it "does not count in the bell's summary, and the popup never opens on it by itself" do
    bta_app do |app, _notes, _db, _tidy|
      app.to_accept_count.should eq(1)
      bell = app.bta_bell
      {bell.open, bell.remarks}.should eq({0, 0})
      app.bta_open_tab!
      app.close_bell!
      app.reset_bell_tab!
      app.bta_tab.should_not eq(Burl::UI::BellFace::Tab::ToAccept)
    end
  end

  it "reads the list when the popup asks, and again only after the notebook is refreshed or the popup reopens" do
    bta_app do |app, notes, _db, _tidy|
      app.bta_open_tab!
      app.to_accept_count.should eq(1)
      notes.create(nil, "Sweep", body: BTA_SCHEDULED, format: "recipe")
      app.to_accept_count.should eq(1)
      app.bta_refresh!
      app.to_accept_count.should eq(2)
      notes.create(nil, "Dust", body: BTA_SCHEDULED, format: "recipe")
      app.to_accept_count.should eq(2)
      app.close_bell!
      app.bta_open_tab!
      app.to_accept_count.should eq(3)
    end
  end

  it "says nothing waits once the recipe is accepted" do
    bta_app do |app, notes, db, tidy|
      Burl::Recipe::Acceptance.new(db.db, notes).accept!(tidy.id).should be_true
      app.bta_open_tab!
      app.to_accept_count.should eq(0)
      app.bta_rows.should be_empty
    end
  end
end
