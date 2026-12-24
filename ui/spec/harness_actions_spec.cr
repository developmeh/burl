require "./spec_helper"
require "./support/app_helpers"

# The actions that make a state up for a photograph (`serve-pin-asked`):
# a harness run has them and nothing else does, and no key can name one.

private def ha_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    db = Burl::Database.create(File.join(dir, "n.burl"))
    begin
      yield Burl::UI::App.new(Burl::Notes.new(db.db), db)
    ensure
      db.close
    end
  end
ensure
  previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
end

describe "harness actions" do
  it "are not in an ordinary window's table" do
    ha_app do |app|
      Burl::UI::App::HARNESS_ACTION_NAMES.each { |name| app.spec_actions[name]?.should be_nil }
    end
  end

  it "are in a harness run's table" do
    ha_app do |app|
      app.harness_run = true
      Burl::UI::App::HARNESS_ACTION_NAMES.each { |name| app.spec_actions[name]?.should_not be_nil }
    end
  end

  it "cannot be bound to a key" do
    default = Burl::Keys::Keymap.default
    Burl::UI::App::HARNESS_ACTION_NAMES.each do |name|
      default.rows.map(&.action).should_not contain(name)
      overrides = {"everywhere:F9" => name, "tree:F9" => name}
      Burl::Keys::Layer.entries(overrides, default).should be_empty
    end
  end
end
