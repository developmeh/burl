require "./spec_helper"
require "../src/burl_ui/*"

# Plan 369, REVIEW 1522 S4 (items 4 and 5; Paul, 2026-11-18): Clear all in
# the bell's Changes and Remarks tabs and in the Updates view, each
# clearing only what its list shows, at once, with a strip whose Undo
# puts every mark back. What the frames draw is the render scenarios'
# `clear-all-*`; this file holds what a press decides. Helpers are
# prefixed `ca`.
class Burl::UI::App
  def ca_refresh! : Nil
    refresh_seen!
  end

  def ca_bell : Burl::Bell::Summary
    @bell.not_nil!
  end

  def ca_open_bell!(tab : BellFace::Tab) : Nil
    @actions["open-bell"].call
    @bell_tab = tab
  end

  # A press on the bell's target of `kind`, which must be offered now. By
  # kind and not by point: headless, no font measures a target's width.
  def ca_press_bell!(kind : BellTarget) : Nil
    _, _, payload = bell_targets.find!(&.[0].==(kind))
    press_bell_target!(kind, payload)
  end

  def ca_has_bell_target?(kind : BellTarget) : Bool
    bell_targets.any?(&.[0].==(kind))
  end

  def ca_open_updates! : Nil
    open_updates!
  end

  # The Updates view's target of `kind`, which must be offered now, pressed
  # through the view's own dispatch.
  def ca_press_updates!(target : UpdatesTarget) : Nil
    hit = updates_targets.find! { |h| h.target == target }
    press_updates_target!(hit)
  end

  def ca_strip(place : ClearPlace) : String?
    cleared_at(place).try(&.label)
  end

  def ca_updates_rows : Array(Burl::Updates::Row)
    @updates_rows
  end
end

private CA_AGENT = "burl-mcp on lenovo"

private def ca_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        a = notes.create(nil, "A", body: "a")
        b = notes.create(nil, "B", body: "b")
        Burl::Seen.new(db.db, notes).enable!
        sleep 3.milliseconds
        [a, b].each do |n|
          line = notes.blocks.of(n.id).first.stable_id
          notes.set_body_lines(n.id, [{line.as(String?), n.body}, {nil.as(String?), "more"}])
        end
        notes.annotate(a.id, notes.blocks.of(a.id).first.stable_id, "a remark", CA_AGENT)
        db.save
        app = Burl::UI::App.new(notes, db)
        app.ca_refresh!
        # The fixture fired: two notes changed, one remark new.
        app.ca_bell.changed.should eq(2)
        app.ca_bell.remarks.should eq(1)
        yield app
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "REVIEW 1522 S4: Clear all and its Undo" do
  it "clears the Changes tab's notes and nothing else, says so, and Undo brings them back" do
    ca_app do |app|
      app.ca_open_bell!(Burl::UI::BellFace::Tab::Changes)
      app.ca_press_bell!(Burl::UI::App::BellTarget::ClearAll)
      app.ca_bell.changed.should eq(0)
      app.ca_bell.remarks.should eq(1)
      app.ca_strip(Burl::UI::App::ClearPlace::BellChanges).should eq("Cleared 2 notes")
      app.ca_has_bell_target?(Burl::UI::App::BellTarget::OpenUpdates).should be_false
      app.ca_press_bell!(Burl::UI::App::BellTarget::Undo)
      app.ca_bell.changed.should eq(2)
      app.ca_strip(Burl::UI::App::ClearPlace::BellChanges).should be_nil
    end
  end

  it "clears the Remarks tab's remarks with its own Clear all, leaving changes" do
    ca_app do |app|
      app.ca_open_bell!(Burl::UI::BellFace::Tab::Remarks)
      app.ca_press_bell!(Burl::UI::App::BellTarget::ClearAll)
      app.ca_bell.remarks.should eq(0)
      app.ca_bell.changed.should eq(2)
      app.ca_strip(Burl::UI::App::ClearPlace::BellRemarks).should eq("Cleared 1 remark")
    end
  end

  it "clears notes and remarks alike from the Updates view's 'you looked' line" do
    ca_app do |app|
      app.ca_open_updates!
      app.ca_updates_rows.size.should eq(2)
      app.ca_press_updates!(Burl::UI::App::UpdatesTarget::ClearAll)
      app.ca_bell.changed.should eq(0)
      app.ca_bell.remarks.should eq(0)
      app.ca_updates_rows.should be_empty
      app.ca_strip(Burl::UI::App::ClearPlace::Updates).should eq("Cleared 2 notes")
      app.ca_press_updates!(Burl::UI::App::UpdatesTarget::Undo)
      app.ca_bell.changed.should eq(2)
      app.ca_bell.remarks.should eq(1)
    end
  end

  it "offers no strip in a popup opened again (the control: the strip stays only while it is open)" do
    ca_app do |app|
      app.ca_open_bell!(Burl::UI::BellFace::Tab::Changes)
      app.ca_press_bell!(Burl::UI::App::BellTarget::ClearAll)
      app.ca_open_bell!(Burl::UI::BellFace::Tab::Changes)
      app.ca_strip(Burl::UI::App::ClearPlace::BellChanges).should be_nil
      app.ca_has_bell_target?(Burl::UI::App::BellTarget::ClearAll).should be_false
    end
  end
end
