require "./spec_helper"
require "file_utils"
require "../src/burl_ui/settings"

private def with_temp_path(&)
  path = File.tempname("burl-ui-settings-spec", ".json")
  begin
    yield path
  ensure
    File.delete(path) if File.exists?(path)
  end
end

describe Burl::UI::Settings do
  it "defaults to DEFAULT_FONT_SIZE when nothing is on disk yet" do
    with_temp_path do |path|
      File.exists?(path).should be_false
      settings = Burl::UI::Settings.load(path)
      settings.font_size.should eq(Burl::UI::Settings::DEFAULT_FONT_SIZE)
    end
  end

  it "round-trips a saved font size" do
    with_temp_path do |path|
      settings = Burl::UI::Settings.new(font_size: 14)
      settings.save(path)

      reloaded = Burl::UI::Settings.load(path)
      reloaded.font_size.should eq(14)
    end
  end

  it "creates parent directories on save" do
    dir = File.tempname("burl-ui-settings-spec-dir")
    path = File.join(dir, "nested", "settings.json")
    begin
      Burl::UI::Settings.new(font_size: 16).save(path)
      Burl::UI::Settings.load(path).font_size.should eq(16)
    ensure
      FileUtils.rm_rf(dir) if Dir.exists?(dir)
    end
  end

  it "falls back to defaults rather than crash on a corrupt file" do
    with_temp_path do |path|
      File.write(path, "not json")
      settings = Burl::UI::Settings.load(path)
      settings.font_size.should eq(Burl::UI::Settings::DEFAULT_FONT_SIZE)
    end
  end

  it "clamps font size increases at MAX_FONT_SIZE" do
    settings = Burl::UI::Settings.new(font_size: Burl::UI::Settings::MAX_FONT_SIZE)
    settings.increase_font!
    settings.font_size.should eq(Burl::UI::Settings::MAX_FONT_SIZE)
  end

  it "clamps font size decreases at MIN_FONT_SIZE" do
    settings = Burl::UI::Settings.new(font_size: Burl::UI::Settings::MIN_FONT_SIZE)
    settings.decrease_font!
    settings.font_size.should eq(Burl::UI::Settings::MIN_FONT_SIZE)
  end

  it "increases and decreases within range" do
    settings = Burl::UI::Settings.new(font_size: 16)
    settings.increase_font!
    settings.font_size.should eq(17)
    settings.decrease_font!
    settings.decrease_font!
    settings.font_size.should eq(15)
  end

  it "BURL_UI_SETTINGS overrides the default path" do
    with_temp_path do |path|
      ENV["BURL_UI_SETTINGS"] = path
      begin
        Burl::UI::Settings.default_path.should eq(path)
      ensure
        ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end
end
