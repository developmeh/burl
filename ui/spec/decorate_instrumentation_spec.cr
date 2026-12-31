require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"
require "./support/app_helpers"

# Plan 186 backlog (burl-ff, 2026-10-16; mechanics ruled by burl-fb):
# Decorate offered regions recorded only for render assertions -- a field's
# caret, its selection, its text -- as things to pick and bind. A person
# sees the field, never its caret's box, so those are not candidates.
class Burl::UI::App
  # A frame that drew every promised region, each at one rect, as the
  # draw would record them. A headless app draws nothing of its own.
  def spec_drew_every_promised_region : Nil
    @drawn_regions = Regions::PROMISED.map { |name| Regions::Region.new(name, 10, 10, 100, 20) }
  end

  def spec_freeze(panel : String) : Nil
    freeze_decorate_panel!(panel)
  end

  # Whether choosing `name` draws something: the panel itself, or a shell
  # with a size.
  def spec_shows?(name : String) : Bool
    return true if name == "panel"
    freeze_decorate_panel!(name)
    return true if decorate_frozen_real_panel(name)
    decorate_shell?(name) && decorate_shell_rect(name)[2] > 0
  end

  # The frozen panel as the kit draws it, and the rectangle it takes.
  def spec_frozen_kit : RaylibCompose::Panel?
    decorate_frozen_kit_panel
  end

  # A headless app has no window: give it the harness's.
  def spec_window! : Nil
    @window_w = 1280
    @window_h = 800
  end

  def spec_count_bell! : Nil
    refresh_seen!
  end

  def spec_say(text : String) : Nil
    @notice_log.record(text, "12:00")
  end

  def spec_candidate_names : Array(String)
    decorate_candidates.map(&.name)
  end
end

private def with_app(&)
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

describe "Decorate's candidates (plan 186 backlog, instrumentation regions)" do
  it "offers the frozen Serve panel and its field, never the field's caret, selection or text" do
    with_app do |app|
      app.spec_drew_every_promised_region
      app.spec_freeze("panel.serve")
      names = app.spec_candidate_names
      names.should contain("panel.serve")
      names.should contain("panel.serve.field")
      names.should_not contain("panel.serve.caret")
      names.should_not contain("panel.serve.selection")
      names.should_not contain("panel.serve.field_text")
    end
  end
end

private def shell_rect(app, name)
  app.spec_step("decorate")
  app.spec_window!
  app.spec_freeze(name)
  panel = app.spec_frozen_kit.should be_a(Burl::UI::ShellPanel)
  app.decorate_shell_rect(panel.name)
end

describe "Decorate's panel list" do
  it "offers no name that would freeze nothing" do
    with_app do |app|
      app.spec_count_bell!
      empty = Burl::UI::App::DECORATE_PANELS.reject { |name| app.spec_shows?(name) }
      empty.should be_empty
    end
  end

  # Note 2987: the question before leaving a run has no panel to freeze
  # and its title is made per run, so its shell is the grey line alone at
  # the box's own centred rectangle.
  it "offers the leave box, as a shell where the box is drawn" do
    Burl::UI::App::DECORATE_PANELS.should contain("panel.leave")
    with_app do |app|
      shell_rect(app, "panel.leave").should eq({410, 325, 460, 150})
    end
  end

  it "draws Identity as a shell in the dialog's place" do
    with_app do |app|
      shell_rect(app, "panel.identity").should eq({420, 90, 440, 600})
    end
  end

  it "freezes the History of notices, with the notices said so far" do
    with_app do |app|
      app.spec_say("saved a copy")
      app.spec_step("decorate")
      app.spec_freeze("panel.notices")
      panel = app.spec_frozen_kit.should be_a(Burl::UI::NoticesPanel)
      app.spec_shows?("panel.notices").should be_true
      panel.name.should eq("panel.notices")
    end
  end

  it "freezes the bell's popup where the file has a count" do
    with_app do |app|
      app.spec_count_bell!
      app.spec_step("decorate")
      app.spec_freeze("panel.bell")
      app.spec_frozen_kit.should be_a(Burl::UI::HostPanel)
    end
  end

  it "draws the bell as a shell before the file has a count" do
    with_app do |app|
      shell_rect(app, "panel.bell").should eq(app.bell_popup_bounds)
    end
  end
end

describe "Burl::UI::Regions.instrumentation?" do
  it "names every promised caret, selection and field text, and no pane, panel, border or field" do
    Burl::UI::Regions::PROMISED.select { |n| Burl::UI::Regions.instrumentation?(n) }.should_not be_empty
    {"body", "panel", "panel.serve", "panel.serve.border", "panel.serve.field", "divider",
     "panel.serve.disc.status", "tree.rename_field"}.each do |name|
      Burl::UI::Regions.instrumentation?(name).should be_false
    end
    {"body.caret", "panel.serve.caret", "panel.serve.selection", "panel.serve.field_text",
     "tree.rename_field.text", "panel.serve.disc.status_room"}.each do |name|
      Burl::UI::Regions.instrumentation?(name).should be_true
    end
  end

  # The registry, enumerated: with each panel frozen in turn and with none,
  # no instrumentation region is ever a candidate.
  it "is never a Decorate candidate, whichever panel is frozen" do
    with_app do |app|
      app.spec_drew_every_promised_region
      (app.spec_candidate_names.select { |n| Burl::UI::Regions.instrumentation?(n) }).should be_empty
    end
    Burl::UI::Regions::PROMISED.select { |n| n.starts_with?("panel.") && n.count('.') == 1 }.each do |panel|
      with_app do |app|
        app.spec_drew_every_promised_region
        app.spec_freeze(panel)
        offered = app.spec_candidate_names
        offered.should contain(panel)
        offered.select { |n| Burl::UI::Regions.instrumentation?(n) }.should be_empty
      end
    end
  end
end
