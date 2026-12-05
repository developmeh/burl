require "./spec_helper"
require "../src/burl_ui/*"

# Plan 1857 G4 (REVIEW 2047 item 3 read-back A; REVIEW 2053 items 1 and 2):
# Text contrast, how far text over a ground changes color (plan 1857 TEXT-ADAPT). It follows the person through
# settings.json, and a file can pin it as it pins font size.

private alias GcApp = Burl::UI::App

private def gc_settings_from(json : String) : Burl::UI::Settings
  path = File.tempname("burl-gc-settings", ".json")
  File.write(path, json)
  begin
    Burl::UI::Settings.load(path)
  ensure
    File.delete(path)
  end
end

class Burl::UI::App
  def gc_settings : Burl::UI::Settings
    @settings
  end

  def gc_ratio : Float32?
    text_adapt_ratio
  end

  def gc_run(action : String) : Nil
    @actions[action].call
  end
end

# An app over `db` whose settings.json is `settings_path`: one machine.
private def gc_app(db : Burl::Database, settings_path : String) : Burl::UI::App
  ENV["BURL_UI_SETTINGS"] = settings_path
  Burl::UI::App.new(Burl::Notes.new(db.db), db)
end

private def with_gc_dir(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    begin
      with_test_db { |db| yield dir, db }
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "Text contrast in settings.json (plan 1857 G4)" do
  it "defaults to 4.5:1" do
    s = gc_settings_from("{}")
    s.ground_contrast.should eq("4.5")
    s.ground_contrast_ratio.should eq(4.5f32)
  end

  it "reads off as nil, and each ratio as its number" do
    gc_settings_from(%({"ground_contrast":"off"})).ground_contrast_ratio.should be_nil
    gc_settings_from(%({"ground_contrast":"3"})).ground_contrast_ratio.should eq(3f32)
    gc_settings_from(%({"ground_contrast":"7"})).ground_contrast_ratio.should eq(7f32)
  end

  # A garbled level must never take the guard away.
  it "reads an unknown or garbled level as the default, never as off" do
    gc_settings_from(%({"ground_contrast":"21"})).ground_contrast.should eq("4.5")
    gc_settings_from(%({"ground_contrast":"OFF"})).ground_contrast.should eq("4.5")
    gc_settings_from(%({"ground_contrast":""})).ground_contrast_ratio.should eq(4.5f32)
  end

  it "round-trips under its own key" do
    JSON.parse(gc_settings_from(%({"ground_contrast":"3"})).to_json)["ground_contrast"].as_s.should eq("3")
  end

  it "names each level as the row and the pin button show it" do
    Burl::UI::Settings::GROUND_CONTRAST_OPTIONS.map { |v| Burl::UI::Settings.ground_contrast_label(v) }
      .should eq(["Off", "3:1", "4.5:1", "7:1"])
    Burl::UI::Settings::GROUND_CONTRAST_LABELS.split(';').size.should eq(Burl::UI::Settings::GROUND_CONTRAST_OPTIONS.size)
  end
end

describe "Text contrast pinned by a file (plan 1857 G4)" do
  it "is pinnable and portable" do
    Burl::UI::Settings::PINNABLE.should contain("ground_contrast")
    Burl::FileSettings.portable?("ground_contrast").should be_true
  end

  it "reads the pin over the person's own level, and the person's past a pin it cannot read" do
    s = gc_settings_from(%({"ground_contrast":"3"}))
    s.pin!("ground_contrast", "7")
    s.ground_contrast_ratio.should eq(7f32)
    s.effective("ground_contrast").should eq("7")
    s.pin!("ground_contrast", "nine")
    s.ground_contrast.should eq("3")
  end
end

describe "Burl::UI::App's Text contrast row (plan 1857 G4)" do
  it "sits after the animation rows, with its pin after Theme's and What changed after that" do
    GcApp::SETTINGS_ROW_GROUND_CONTRAST.should eq(GcApp::SETTINGS_ROW_ANIMATION_COST + 1)
    GcApp::SETTINGS_ROW_IMAGE_SCALE.should eq(GcApp::SETTINGS_ROW_GROUND_CONTRAST + 1)
    GcApp::SETTINGS_ROW_PIN_GROUND_CONTRAST.should eq(GcApp::SETTINGS_ROW_PIN_THEME + 1)
    GcApp::SETTINGS_ROW_CHANGES.should eq(GcApp::SETTINGS_ROW_PIN_GROUND_CONTRAST + 1)
  end

  it "steps Off, 3:1, 4.5:1, 7:1 and round, saving each, and text over grounds follows" do
    with_gc_dir do |dir, db|
      path = File.join(dir, "settings.json")
      app = gc_app(db, path)
      app.gc_ratio.should eq(4.5f32)
      app.gc_run("ground-contrast-next")
      app.gc_ratio.should eq(7f32)
      app.gc_run("ground-contrast-next")
      app.gc_ratio.should be_nil
      JSON.parse(File.read(path))["ground_contrast"].as_s.should eq("off")
      app.gc_run("ground-contrast-next")
      app.gc_ratio.should eq(3f32)
    end
  end

  # The AC: "I pin 7:1 in a file, open it on another machine, and see 7:1 there."
  it "pins 7:1 into the file, and another machine opening the file draws at 7:1" do
    with_gc_dir do |dir, db|
      here = gc_app(db, File.join(dir, "here.json"))
      here.gc_run("ground-contrast-next") # 4.5:1 to 7:1, in here.json
      here.gc_run("pin-ground-contrast")
      Burl::FileSettings.new(db.db, db.merkle).get("ground_contrast").should eq("7")

      there = gc_app(db, File.join(dir, "there.json"))
      there.gc_settings.pinned?("ground_contrast").should be_true
      there.gc_ratio.should eq(7f32)
      # Its own settings.json still holds the default: the 7:1 came with the file.
      there.gc_settings.@ground_contrast.should eq("4.5")
    end
  end

  it "edits the pin, not settings.json, while the file pins it" do
    with_gc_dir do |dir, db|
      path = File.join(dir, "settings.json")
      app = gc_app(db, path)
      app.gc_run("pin-ground-contrast")
      app.gc_run("ground-contrast-next")
      app.gc_settings.pins["ground_contrast"].should eq("7")
      app.gc_settings.@ground_contrast.should eq("4.5")
      app.gc_run("unpin-ground-contrast")
      app.gc_ratio.should eq(4.5f32)
    end
  end

  it "keeps text in its own colors under the text-adapt-off step whatever the setting says" do
    with_gc_dir do |dir, db|
      app = gc_app(db, File.join(dir, "settings.json"))
      app.text_adapt_off!
      app.gc_ratio.should be_nil
    end
  end
end
