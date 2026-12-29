require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# SLICE MENUSHORT (Paul, 2026-12-27, REVIEW note 3106): the File menu
# holds saving and the exports behind "Save and export >", keeps "Collapse
# all", and has given "Show >" and "Held forks..." to Settings.
class Burl::UI::App
  def fms_menu : Array(String)
    file_menu_entries.map(&.label)
  end

  def fms_save_export : Array({String, String})
    save_export_entries.map { |e| {e.label, e.action} }
  end

  def fms_settings_rows : Array(String)
    settings_entries.map(&.label)
  end

  def fms_check(row : Int32) : {String, Bool}
    settings_check_value(row)
  end

  def fms_set_check(row : Int32, value : Bool) : Nil
    set_settings_check!(row, value)
  end

  def fms_run(action : String) : Nil
    @actions[action].call
  end
end

private def with_fms_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        yield Burl::UI::App.new(Burl::Notes.new(db.db), db)
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "the shorter File menu (MENUSHORT)" do
  it "lists these rows, saving and exports behind one of them" do
    with_fms_app do |app|
      rows = ["New database...", "Open database...", "Get notebook...",
              "Save and export >",
              "Import from a copy...", "Find", "Search", "Serve", "Settings",
              "Decorate", "Collapse all", "Notices"]
      rows << "Help" if Burl::UI::HelpText.available?
      rows << "Quit"
      # "Open recent >" is there when the settings file has a path to reopen.
      app.fms_menu.reject("Open recent >").should eq(rows)
    end
  end

  it "opens saving and the exports from that row, each with the action it had" do
    with_fms_app do |app|
      app.fms_save_export.should eq([
        {"Save", "save"},
        {"Save as...", "save-as"},
        {"Without attachments...", "export-stripped"},
        {"Export SQL...", "export-sql"},
        {"Export Markdown...", "export-markdown"},
        {"Publish HTML...", "export-html"},
      ])
    end
  end

  it "has Held forks in Settings, with no number while none is held" do
    with_fms_app do |app|
      app.fms_run("settings")
      app.fms_settings_rows.should eq(["Edit theme...", "Key bindings...", "Tracing...", "Held forks...", "Close"])
    end
  end

  it "shows and hides note ids and the frame view from Settings' check boxes" do
    with_fms_app do |app|
      ids = Burl::UI::App::SETTINGS_ROW_SHOW_NOTE_IDS
      frame = Burl::UI::App::SETTINGS_ROW_SHOW_FRAME_VIEW
      app.fms_check(ids).should eq({"Show note ids", false})
      app.fms_check(frame).should eq({"Show frame view", false})

      app.fms_set_check(ids, true)
      app.fms_set_check(ids, true) # a second frame with the box ticked changes nothing
      app.fms_check(ids).should eq({"Show note ids", true})

      app.fms_set_check(frame, true)
      app.fms_set_check(frame, true)
      app.frame_view_shown?.should be_true
      app.fms_set_check(frame, false)
      app.frame_view_shown?.should be_false
    end
  end
end
