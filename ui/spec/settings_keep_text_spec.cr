require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# settings.json keeps a key's text until the person changes that setting
# (Paul's ruling on plan 285's SETTINGWRONGTYPE and SETTINGCLAMPSAVE,
# 2026-10-30). A value burl cannot use -- the wrong type, or out of
# range -- is the default or the clamp in memory, and stays as written in
# the file.
#
# The panel's rows are driven through the setters they call, because a
# spec has no window to draw raygui in. On a frame nobody touches a
# spinner, raygui hands back the value the row showed it, clamped to the
# row's range; `#st_untouched_frame` passes exactly that to the row's
# setter. The same file opened in a real burl-ui, with the panel drawn,
# is the lane-settingtype handoff's display run.
class Burl::UI::App
  def st_action(name : String) : Nil
    @actions[name].call
  end

  def st_settings : Settings
    @settings
  end

  # One frame of the spinner row that edits `key`, untouched.
  def st_untouched_frame(key : String) : Nil
    s = @settings
    case key
    when "font_size"
      set_font_size!(s.font_size.clamp(Settings::MIN_FONT_SIZE, Settings::MAX_FONT_SIZE))
    when "autosave_interval_seconds"
      set_autosave_interval!(s.autosave_interval_seconds.clamp(
        Settings::MIN_AUTOSAVE_INTERVAL_SECONDS, Settings::MAX_AUTOSAVE_INTERVAL_SECONDS))
    when "attachment_link_threshold_mb"
      set_attachment_link_threshold_mb!(s.attachment_link_threshold_mb.clamp(
        Settings::MIN_ATTACHMENT_LINK_THRESHOLD_MB, Settings::MAX_ATTACHMENT_LINK_THRESHOLD_MB))
    when "tab_size"
      set_tab_size!(s.tab_size.clamp(Settings::MIN_TAB_SIZE, Settings::MAX_TAB_SIZE))
    when "idle_fps"
      set_idle_fps!(s.idle_fps.clamp(Settings::MIN_IDLE_FPS, Settings::MAX_IDLE_FPS))
    when "image_scale_percent"
      take_image_scale_spinner!(s.image_scale_percent_clamped.clamp(
        Settings::MIN_IMAGE_SCALE_PERCENT, Settings::MAX_IMAGE_SCALE_PERCENT))
    when "context_section_rows"
      SETTINGS_SECTION_ROW_IDS.each do |id|
        shown = s.context_section_rows_for(id) || Settings::CONTEXT_SECTION_ROWS_ALL
        set_section_rows_setting!(id, shown.clamp(Settings::CONTEXT_SECTION_ROWS_ALL, Settings::MAX_CONTEXT_SECTION_ROWS))
      end
    else
      raise "no spinner row for #{key}"
    end
  end

  # The person moves the Tab size spinner to `size`.
  def st_move_tab_size(size : Int32) : Nil
    set_tab_size!(size)
  end
end

# Yields an `App` opened over a settings.json holding `text`, the file's
# path, and the text as written (with `%DB%` replaced). Recent already
# names the database, so opening it changes no key.
private def with_settings_text(text : String, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    path = File.join(dir, "settings.json")
    ENV["BURL_UI_SETTINGS"] = path
    begin
      with_test_db do |db|
        written = text.sub("%DB%", File.expand_path(db.path))
        File.write(path, written)
        yield Burl::UI::App.new(Burl::Notes.new(db.db), db), path, written
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# Each spinner row's key, out of range, as a person might hand-edit it.
SETTINGS_KEEP_TEXT_OUT_OF_RANGE = {
  "font_size"                    => "30",
  "autosave_interval_seconds"    => "100000",
  "attachment_link_threshold_mb" => "100000",
  "tab_size"                     => "99",
  "idle_fps"                     => "999",
  "image_scale_percent"          => "150",
  "context_section_rows"         => %({"context.backlinks": 99, "context.attachments": -4}),
}

describe "settings.json keeps a key's text until the person changes it" do
  it "is not written when burl opens over values it cannot use" do
    seeded = %({\n  "show_note_ids": "yes",\n  "recent_paths": ["%DB%"],\n  "image_scale_percent": 150\n}\n)
    with_settings_text(seeded) do |_app, path, written|
      File.read(path).should eq(written)
    end
  end

  SETTINGS_KEEP_TEXT_OUT_OF_RANGE.each do |key, value|
    it "leaves the file byte-identical when the panel opens and closes over an out-of-range #{key}" do
      seeded = %({\n  "recent_paths": ["%DB%"],\n  "#{key}": #{value}\n}\n)
      with_settings_text(seeded) do |app, path, written|
        app.st_action("settings")
        3.times { app.st_untouched_frame(key) }
        app.st_action("escape")
        File.read(path).should eq(written)
      end
    end
  end

  it "uses an out-of-range value as its clamp while the file keeps it" do
    with_settings_text(%({"recent_paths":["%DB%"],"image_scale_percent":150,"font_size":30})) do |app, _path, _written|
      app.st_settings.image_scale_percent.should eq(Burl::UI::Settings::MAX_IMAGE_SCALE_PERCENT)
      app.st_settings.font_size.should eq(Burl::UI::Settings::MAX_FONT_SIZE)
    end
  end

  it "rewrites only the key a row changes, in the file's own key order" do
    seeded = %({\n  "zz_from_a_newer_burl": [1, 2],\n  "show_note_ids": "yes",\n) +
             %(  "recent_paths": ["%DB%"],\n  "image_scale_percent": 150,\n  "tab_size": 4\n}\n)
    with_settings_text(seeded) do |app, path, written|
      before = JSON.parse(written).as_h
      app.st_action("settings")
      app.st_untouched_frame("image_scale_percent")
      app.st_move_tab_size(2)
      app.st_action("escape")

      after = JSON.parse(File.read(path)).as_h
      after.keys.should eq(before.keys)
      after["tab_size"].should eq(JSON::Any.new(2_i64))
      after.reject("tab_size").should eq(before.reject("tab_size"))
    end
  end

  it "keeps a key it does not know, and null, through a save that changes another" do
    with_test_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, %({"font_size":14,"show_note_ids":null,"zz_unknown":5}))
      settings = Burl::UI::Settings.load(path)
      settings.set_tab_size!(2)
      settings.save(path)
      File.read(path).should eq(%({"font_size":14,"show_note_ids":null,"zz_unknown":5,"tab_size":2}))
    end
  end
end

describe "a settings.json value of the wrong type" do
  [%("yes"), "1", %(["a"])].each do |bad|
    it "costs only its own key when show_note_ids is #{bad}" do
      with_settings_text(%({"font_size":14,"show_note_ids":#{bad},"recent_paths":["%DB%"],) +
                         %("theme":"solarized-light","tab_size":2})) do |app, _path, _written|
        s = app.st_settings
        s.font_size.should eq(14)
        s.theme.should eq("solarized-light")
        s.tab_size.should eq(2)
        s.recent_paths.size.should eq(1)
        s.show_note_ids.should eq(Burl::UI::Settings::DEFAULT_SHOW_NOTE_IDS)
      end
    end
  end

  it "keeps the bad key's text and every other key through the next save" do
    seeded = %({"font_size":14,"show_note_ids":"yes","recent_paths":["%DB%"],"theme":"solarized-light"})
    with_settings_text(seeded) do |app, path, before|
      # A save with nothing changed writes nothing.
      app.st_settings.save(path)
      File.read(path).should eq(before)

      # The window state at shutdown is a save that changes three keys.
      app.st_settings.set_window_state!(1100, 700, false)
      app.st_settings.save(path)
      after = JSON.parse(File.read(path)).as_h
      after["show_note_ids"].should eq(JSON::Any.new("yes"))
      after.reject(%w[window_width window_height window_maximized]).should eq(JSON.parse(before).as_h)
      after["window_width"].should eq(JSON::Any.new(1100_i64))
    end
  end

  it "keeps a number too large for its field, and loads every other key" do
    with_settings_text(%({"font_size":99999999999,"recent_paths":["%DB%"],"theme":"solarized-light"})) do |app, path, before|
      app.st_settings.font_size.should eq(Burl::UI::Settings::DEFAULT_FONT_SIZE)
      app.st_settings.theme.should eq("solarized-light")
      app.st_settings.spellcheck = !app.st_settings.spellcheck
      app.st_settings.save(path)
      JSON.parse(File.read(path))["font_size"].should eq(JSON.parse(before)["font_size"])
    end
  end

  # `JSON::Any` calls 16 and 16.0 equal, so a value compare would skip
  # this write and the next launch would be back at the default.
  it "writes a person's choice over a refused value that compares equal to it" do
    with_test_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, %({"font_size":16.0,"theme":"solarized-light"}))
      settings = Burl::UI::Settings.load(path)
      settings.font_size.should eq(Burl::UI::Settings::DEFAULT_FONT_SIZE)
      settings.set_font_size!(16)
      settings.save(path)
      File.read(path).should eq(%({"font_size":16,"theme":"solarized-light"}))
      Burl::UI::Settings.load(path).font_size.should eq(16)
    end
  end
end

describe "settings.json cases that behave as before" do
  it "writes every key on the first save when there is no file" do
    with_test_dir do |dir|
      path = File.join(dir, "settings.json")
      settings = Burl::UI::Settings.load(path)
      settings.font_size.should eq(Burl::UI::Settings::DEFAULT_FONT_SIZE)
      settings.save(path)
      JSON.parse(File.read(path)).as_h.keys.should eq(JSON.parse(Burl::UI::Settings.new.to_json).as_h.keys)
    end
  end

  it "loads null as the default" do
    with_test_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, %({"font_size":14,"show_note_ids":null}))
      settings = Burl::UI::Settings.load(path)
      settings.font_size.should eq(14)
      settings.show_note_ids.should eq(Burl::UI::Settings::DEFAULT_SHOW_NOTE_IDS)
    end
  end

  it "replaces a file that is not a JSON object on the next save" do
    with_test_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, "not json")
      settings = Burl::UI::Settings.load(path)
      settings.save(path)
      Burl::UI::Settings.load(path).font_size.should eq(Burl::UI::Settings::DEFAULT_FONT_SIZE)
      JSON.parse(File.read(path)).as_h.has_key?("font_size").should be_true
    end
  end
end
