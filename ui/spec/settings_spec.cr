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

  # --- the three settings this item added ---------------------------

  it "defaults the new fields to the documented values" do
    with_temp_path do |path|
      settings = Burl::UI::Settings.load(path)
      settings.autosave_interval_seconds.should eq(Burl::UI::Settings::DEFAULT_AUTOSAVE_INTERVAL_SECONDS)
      settings.autosave_interval_seconds.should eq(30)
      settings.save_on_close.should be_true
      settings.wrap_at.should eq("window")
    end
  end

  it "round-trips every field through the same JSON file" do
    with_temp_path do |path|
      Burl::UI::Settings.new(font_size: 14,
        autosave_interval_seconds: 45,
        save_on_close: false,
        wrap_at: "80",
        attachment_link_threshold_mb: 25).save(path)

      reloaded = Burl::UI::Settings.load(path)
      reloaded.font_size.should eq(14)
      reloaded.autosave_interval_seconds.should eq(45)
      reloaded.save_on_close.should be_false
      reloaded.wrap_at.should eq("80")
      reloaded.attachment_link_threshold_mb.should eq(25)
    end
  end

  # The upgrade path, which is the one that would break silently: every
  # settings.json written before this item holds `font_size` and nothing
  # else, and `JSON::Serializable` raises on a missing key unless the
  # instance variable carries a default. Reading a file rather than
  # constructing one, because that raise happens during parsing.
  it "loads a settings file written before these fields existed" do
    with_temp_path do |path|
      File.write(path, %({"font_size":14}))
      settings = Burl::UI::Settings.load(path)
      settings.font_size.should eq(14)
      settings.autosave_interval_seconds.should eq(30)
      settings.save_on_close.should be_true
      settings.wrap_at.should eq("window")
    end
  end

  it "clamps the autosave interval at both ends" do
    settings = Burl::UI::Settings.new
    settings.set_autosave_interval!(1)
    settings.autosave_interval_seconds.should eq(Burl::UI::Settings::MIN_AUTOSAVE_INTERVAL_SECONDS)
    settings.set_autosave_interval!(100_000)
    settings.autosave_interval_seconds.should eq(Burl::UI::Settings::MAX_AUTOSAVE_INTERVAL_SECONDS)
    settings.set_autosave_interval!(45)
    settings.autosave_interval_seconds.should eq(45)
  end

  it "clamps a font size set outright, not only one stepped into range" do
    settings = Burl::UI::Settings.new
    settings.set_font_size!(999)
    settings.font_size.should eq(Burl::UI::Settings::MAX_FONT_SIZE)
    settings.set_font_size!(0)
    settings.font_size.should eq(Burl::UI::Settings::MIN_FONT_SIZE)
  end

  # `wrap_columns` is what `App#update` reads to decide
  # `body_wrap_columns`: `nil` keeps the measure-the-pane estimate burl
  # has always used, an integer replaces it outright.
  it "reads wrap_at as a column count, or nil for the window" do
    Burl::UI::Settings.new(wrap_at: "window").wrap_columns.should be_nil
    Burl::UI::Settings.new(wrap_at: "80").wrap_columns.should eq(80)
  end

  it "degrades an unusable wrap_at to the window rather than raising" do
    # A hand-edited file, or one from a version that grew another
    # option. Losing the setting is the right cost; refusing to draw a
    # body is not.
    Burl::UI::Settings.new(wrap_at: "sixty").wrap_columns.should be_nil
    Burl::UI::Settings.new(wrap_at: "0").wrap_columns.should be_nil
    Burl::UI::Settings.new(wrap_at: "-40").wrap_columns.should be_nil
    Burl::UI::Settings.new(wrap_at: "sixty").wrap_at_index.should eq(0)
  end

  it "cycles wrap_at through its options by index" do
    settings = Burl::UI::Settings.new
    settings.wrap_at_index.should eq(0)
    settings.set_wrap_at_index!(1)
    settings.wrap_at.should eq(Burl::UI::Settings::WRAP_AT_OPTIONS[1])
    # Past the end wraps around rather than clamping -- one verb steps
    # through the whole list (see `Settings#set_wrap_at_index!`).
    settings.set_wrap_at_index!(Burl::UI::Settings::WRAP_AT_OPTIONS.size)
    settings.wrap_at.should eq("window")
  end

  # raygui takes a dropdown's options as one `;`-separated string and an
  # index into it, so the labels and the values are two lists that must
  # stay the same length and the same order. Nothing else would catch
  # them drifting: a mismatch shows up as the dropdown quietly setting
  # the wrong value.
  it "keeps the raygui dropdown labels aligned with the option values" do
    labels = Burl::UI::Settings::WRAP_AT_LABELS.split(';')
    labels.size.should eq(Burl::UI::Settings::WRAP_AT_OPTIONS.size)
    labels[0].should eq("window")
    Burl::UI::Settings::WRAP_AT_OPTIONS.each_with_index do |value, i|
      next if value == "window"
      labels[i].should start_with(value)
    end
  end

  # --- the attachment threshold (D5) --------------------------------

  it "defaults the attachment link threshold to the mockup's own number" do
    with_temp_path do |path|
      settings = Burl::UI::Settings.load(path)
      settings.attachment_link_threshold_mb
        .should eq(Burl::UI::Settings::DEFAULT_ATTACHMENT_LINK_THRESHOLD_MB)
      settings.attachment_link_threshold_mb.should eq(50)
    end
  end

  it "round-trips the attachment link threshold through the JSON file" do
    with_temp_path do |path|
      Burl::UI::Settings.new(attachment_link_threshold_mb: 12).save(path)
      Burl::UI::Settings.load(path).attachment_link_threshold_mb.should eq(12)
    end
  end

  # Same upgrade path the three fields above already guard: every
  # settings.json written before this item has no `attachment_link_threshold_mb`
  # key, and `JSON::Serializable` raises on a missing key unless the
  # instance variable carries a default.
  it "loads a settings file written before the attachment threshold existed" do
    with_temp_path do |path|
      File.write(path, %({"font_size":14,"autosave_interval_seconds":45,) +
                       %("save_on_close":false,"wrap_at":"80"}))
      settings = Burl::UI::Settings.load(path)
      settings.font_size.should eq(14)
      settings.attachment_link_threshold_mb.should eq(50)
    end
  end

  it "clamps the attachment link threshold at both ends" do
    settings = Burl::UI::Settings.new
    settings.set_attachment_link_threshold_mb!(0)
    settings.attachment_link_threshold_mb
      .should eq(Burl::UI::Settings::MIN_ATTACHMENT_LINK_THRESHOLD_MB)
    settings.set_attachment_link_threshold_mb!(-5)
    settings.attachment_link_threshold_mb
      .should eq(Burl::UI::Settings::MIN_ATTACHMENT_LINK_THRESHOLD_MB)
    settings.set_attachment_link_threshold_mb!(10_000)
    settings.attachment_link_threshold_mb
      .should eq(Burl::UI::Settings::MAX_ATTACHMENT_LINK_THRESHOLD_MB)
    settings.set_attachment_link_threshold_mb!(20)
    settings.attachment_link_threshold_mb.should eq(20)
  end

  # The ceiling is not a taste decision: `backend/db/schema.sql`'s tier-1
  # `sqlar` table carries `CHECK (sz <= 67108864)`. A threshold above 64
  # would be the settings panel authorising an embed the schema then
  # refuses, so this asserts the relationship rather than the number --
  # under either reading of "MB", and with the default inside the range.
  it "keeps the threshold ceiling under the schema's own sqlar CHECK" do
    sqlar_check_bytes = 67_108_864
    max = Burl::UI::Settings::MAX_ATTACHMENT_LINK_THRESHOLD_MB
    (max * 1000 * 1000).should be <= sqlar_check_bytes
    (max * 1024 * 1024).should be <= sqlar_check_bytes
    Burl::UI::Settings::MIN_ATTACHMENT_LINK_THRESHOLD_MB.should be > 0
    Burl::UI::Settings::DEFAULT_ATTACHMENT_LINK_THRESHOLD_MB
      .should be <= max
    Burl::UI::Settings::DEFAULT_ATTACHMENT_LINK_THRESHOLD_MB
      .should be >= Burl::UI::Settings::MIN_ATTACHMENT_LINK_THRESHOLD_MB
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
