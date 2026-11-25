require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Note ids in the tree (#354): off by default, toggled by the
# `note-ids-toggle` verb that both the chord and the File-menu row call,
# and kept in `settings.json` across a restart. The drawing is held by
# the `note-ids-*` render scenarios; this holds the setting.
#
# A restart here is a second `App` built on the same `BURL_UI_SETTINGS`
# file, which is what a relaunch reads.
class Burl::UI::App
  def ni_show_note_ids? : Bool
    @settings.show_note_ids
  end

  def ni_action(name : String) : Nil
    @actions[name].call
  end

  def ni_file_menu_labels : Array(String)
    file_menu_entries.map(&.label)
  end

  def ni_show_labels : Array(String)
    show_menu_entries.map(&.label)
  end

  def ni_mode : Mode
    @mode
  end

  # The row's own path: what a click or Return on that row runs.
  def ni_choose_menu_row(action : String) : Nil
    dispatch_file_menu_entry(action)
  end
end

private def with_settings_file(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    path = File.join(dir, "settings.json")
    ENV["BURL_UI_SETTINGS"] = path
    begin
      with_test_db do |db|
        yield db, path
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "note ids in the tree (#354)" do
  it "starts with ids off" do
    with_settings_file do |db, _path|
      app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
      app.ni_show_note_ids?.should be_false
      Burl::UI::Settings.new.show_note_ids.should be_false
    end
  end

  it "keeps ids on across a restart once toggled on" do
    with_settings_file do |db, path|
      first = Burl::UI::App.new(Burl::Notes.new(db.db), db)
      first.ni_action("note-ids-toggle")
      first.ni_show_note_ids?.should be_true
      File.read(path).should contain(%("show_note_ids":true))

      second = Burl::UI::App.new(Burl::Notes.new(db.db), db)
      second.ni_show_note_ids?.should be_true

      # Off again is kept too, so the file is not stuck on.
      second.ni_action("note-ids-toggle")
      third = Burl::UI::App.new(Burl::Notes.new(db.db), db)
      third.ni_show_note_ids?.should be_false
    end
  end

  it "loads a settings file written before the setting existed, with ids off" do
    with_settings_file do |_db, path|
      File.write(path, %({"font_size":14}))
      Burl::UI::Settings.load(path).show_note_ids.should be_false
    end
  end

  # Under "Show >" since REVIEW 1532 Q6 (Paul, 2026-11-18): the File menu
  # has "Show >" where this row was, and the row is in the list it opens.
  it "names the row after what a click will do, in the list Show > opens" do
    with_settings_file do |db, _path|
      app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
      labels = app.ni_file_menu_labels
      labels.index!("Decorate").should eq(labels.index!("Settings") + 1)
      labels.index!("Show >").should eq(labels.index!("Decorate") + 1)
      labels.none?(&.ends_with?("note ids")).should be_true
      app.ni_show_labels.should contain("Show note ids")

      app.ni_action("note-ids-toggle")
      app.ni_show_labels.should contain("Hide note ids")
      app.ni_show_labels.should_not contain("Show note ids")
    end
  end

  # A File-menu row that opens no mode and no menu of its own gives the
  # keys back to the tree. On master both rows left `Mode::FileMenu` in
  # place with no menu drawn, so the arrows went nowhere until Escape.
  # "Settings" is the presence case: it opens a mode, which is kept.
  it "returns to the tree after a menu row that opens nothing of its own" do
    with_settings_file do |db, _path|
      app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
      {"save", "note-ids-toggle"}.each do |row|
        app.ni_action("file-menu")
        app.ni_mode.should eq(Burl::UI::App::Mode::FileMenu)
        app.ni_choose_menu_row(row)
        app.ni_mode.should eq(Burl::UI::App::Mode::Tree)
      end
      app.ni_action("file-menu")
      app.ni_choose_menu_row("settings")
      app.ni_mode.should eq(Burl::UI::App::Mode::Settings)
    end
  end
end
