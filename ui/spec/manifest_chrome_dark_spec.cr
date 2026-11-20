require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"
require "./support/app_helpers"
require "json"

# Plan 186 backlog (#250 residue): the render manifest's theme carried the
# seventeen `slots` and not `burl01`, the chrome's dark ink, so no `.rules`
# could say which dark ink a frame's borders were drawn with.
private def manifest_theme(theme : String) : JSON::Any
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    settings = File.join(dir, "settings.json")
    File.write(settings, {theme: theme}.to_json)
    ENV["BURL_UI_SETTINGS"] = settings
    begin
      with_test_db do |db|
        app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
        path = File.join(dir, "manifest.json")
        app.write_manifest(path)
        return JSON.parse(File.read(path))["theme"]
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
  raise "unreachable"
end

describe "the render manifest's chrome dark ink (plan 186 backlog)" do
  it "carries burl01 and the dark ink it resolves to, under burl" do
    theme = manifest_theme("burl")
    theme["id"].as_s.should eq("burl")
    theme["burl01"].as_s?.should eq("#505050")
    theme["chrome_dark"].as_s.should eq("#505050")
  end

  # One Light sets no burl01, so the ink is base05 moved 30% toward base00.
  it "says burl01 is unset under one-light, and gives the derived ink" do
    theme = manifest_theme("one-light")
    theme["id"].as_s.should eq("one-light")
    theme["burl01"].raw.should be_nil
    theme["chrome_dark"].as_s.should eq("#727479")
  end
end
