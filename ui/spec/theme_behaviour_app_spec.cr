require "./spec_helper"
require "../src/burl_ui/*"

# Plan 285, SLICE TREEBAR (b): ticking a behaviour field in Edit theme forks
# the shipped theme into the custom scheme, stores only what differs, and
# resets with "Reset all". Helpers prefixed `tb_`: every ui spec shares one binary.
class Burl::UI::App
  def tb_toggle!(name : String) : Nil
    toggle_theme_behaviour!(name)
  end

  def tb_stored : Hash(String, Bool)?
    @settings.custom_theme_behaviour
  end

  def tb_theme_id : String
    @settings.theme
  end

  def tb_reset! : Nil
    reset_theme!
  end
end

private def tb_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    with_test_db do |home|
      yield Burl::UI::App.new(Burl::Notes.new(home.db), home)
    end
  ensure
    previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
  end
end

describe "SLICE TREEBAR (b): behaviour fields in Edit theme" do
  it "forks the shipped theme and stores only the field that differs" do
    tb_app do |app|
      app.tb_theme_id.should_not eq Burl::UI::Theme::CUSTOM_ID # the fixture fired: a shipped theme
      app.tb_toggle!("autohide_notes")
      app.tb_theme_id.should eq Burl::UI::Theme::CUSTOM_ID
      app.tb_stored.should eq({"autohide_notes" => true})
      Burl::UI::Palette.current.behaviour.autohide_notes.should be_true
      Burl::UI::Palette.current.behaviour.autohide_tree.should be_true
    end
  end

  it "stores nothing once the field is back to the parent's" do
    tb_app do |app|
      app.tb_toggle!("autohide_tree")
      app.tb_stored.should eq({"autohide_tree" => false})
      app.tb_toggle!("autohide_tree")
      app.tb_stored.should be_nil
    end
  end

  it "is cleared by Reset all" do
    tb_app do |app|
      app.tb_toggle!("autohide_context")
      app.tb_reset!
      app.tb_stored.should be_nil
      Burl::UI::Palette.current.behaviour.should eq Burl::UI::Theme::Behaviour.default
    end
  end
end
