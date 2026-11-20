require "./spec_helper"

# Plan 285, LEAKGUARD-CONFIGBLIND, burl-coordinator's option A: every
# example has its own settings file (`support/suite_dirs.cr`). The first two
# examples run in order and are the guarantee: one saves a setting through
# the default path, and the next reads the default back. With one shared
# settings file the second would read the first's 16 (in range: font sizes clamp to 10..20).
describe "every UI example has its own settings file" do
  it "saves a setting through the default path" do
    settings = Burl::UI::Settings.load
    settings.font_size = 16
    settings.save.should be_true
    Burl::UI::Settings.load.font_size.should eq(16) # the fixture fired
  end

  it "reads the default in the next example: nothing carried over" do
    Burl::UI::Settings.load.font_size.should eq(Burl::UI::Settings::DEFAULT_FONT_SIZE)
  end

  it "points the default path at a file of this example's own, inside the suite's dir" do
    Burl::UI::Settings.default_path.should start_with(SUITE_DIR + "/")
    Burl::UI::Settings.default_path.should_not start_with(File.join(ENV["HOME"], ".config"))
  end

  it "keeps a settings path the example sets itself" do
    with_test_dir do |dir|
      own = File.join(dir, "own.json")
      ENV["BURL_UI_SETTINGS"] = own
      Burl::UI::Settings.default_path.should eq(own)
      settings = Burl::UI::Settings.load
      settings.font_size = 14
      settings.save.should be_true
      File.exists?(own).should be_true
      Burl::UI::Settings.load(own).font_size.should eq(14)
    end
  end
end
