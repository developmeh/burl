require "./spec_helper"
require "../src/burl_ui/*"

# A fork opened in burl (plan 412, F1b; frame fork-opened on REVIEW 924,
# mark 3): GUIDANCE on the fork's top note says "from home, read-only",
# and an edit to that guidance is refused with that reason, never with
# the full-disk sentence a write that failed for no reason gets.

class Burl::UI::App
  def from_home_spec_step(step : String) : Nil
    run_script(step)
  end

  def from_home_spec_mode : Mode
    @mode
  end

  # The frame's body load and guidance rebuild, forced: a spec has no
  # frame loop, and GUIDANCE has no rows until a note's body is loaded.
  def from_home_spec_refresh! : Nil
    sync_body_to_selection!
    refresh_guidance_marks!
  end

  # Ctrl+S in the box, which the key handler calls (`app_body.cr`).
  def from_home_spec_ctrl_s! : Nil
    save_guidance_in_place!
  end

  # What a person typed into the open box.
  def from_home_spec_typed!(text : String) : Nil
    @guidance_editor = RaylibWidgets::TextEditor.new(text)
  end
end

# Home: Rules > Plan > Plan child, Rules and Plan with accepted
# guidance, forked at Plan with the boxes as the dialog starts them.
# Yields an App on the FORK.
private def with_opened_fork(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    home = Burl::Database.create(File.join(dir, "home.burl"))
    fork_path = File.join(dir, "plan.burl")
    begin
      notes = Burl::Notes.new(home.db)
      guidance = Burl::Guidance.new(home.db)
      rules = notes.create(nil, "Rules")
      plan = notes.create(rules.id, "Plan", body: "plan line")
      notes.create(plan.id, "Plan child", body: "child line")
      guidance.set(rules.id, ["never push"])
      guidance.set(plan.id, ["plan rule"])
      [rules, plan].each { |n| guidance.accept!(n.id) }
      home.save
      Burl::Fork.write!(home, plan.id, fork_path)
    ensure
      home.close
    end
    fork = Burl::Database.open(fork_path)
    begin
      app = Burl::UI::App.new(Burl::Notes.new(fork.db), fork)
      app.from_home_spec_refresh!
      yield app, fork
    ensure
      fork.close
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private def fork_top_guidance(fork : Burl::Database) : String
  top = Burl::Notes.new(fork.db).all.find! { |n| n.title == "Plan" }
  Burl::Guidance.new(fork.db).text(top.id) || ""
end

describe "A fork's guidance from home, in the window (plan 412, F1b)" do
  it "marks it \"from home, read-only\" in GUIDANCE, above the show button" do
    with_opened_fork do |app, _|
      app.guidance_context_titles.first(2).should eq([Burl::UI::App::GUIDANCE_FROM_HOME_MARK, "[ show ]"])
      Burl::UI::App::GUIDANCE_FROM_HOME_MARK.should eq("from home, read-only")
    end
  end

  it "refuses to open the editor on it, and says why in the footer" do
    with_opened_fork do |app, fork|
      before = fork_top_guidance(fork)
      app.from_home_spec_step("edit-guidance")
      app.from_home_spec_mode.should_not eq(Burl::UI::App::Mode::EditGuidance)
      app.footer_file_details.should eq(Burl::UI::Footer.guidance_from_home_refused)
      app.footer_file_error?.should be_true
      fork_top_guidance(fork).should eq(before)
    end
  end

  # The door above is the screen's guard; the backend's refusal is the
  # file's. A pin that arrives while the box is open (it cannot today,
  # short of another program writing file_settings) still gets its own
  # reason rather than "the file could not be written".
  it "names the reason when the write itself is refused" do
    with_opened_fork do |app, fork|
      pin, device = fork.db.query_one("SELECT value, device FROM file_settings WHERE key = 'guidance_from_home'", as: {String, String})
      fork.db.exec("DELETE FROM file_settings WHERE key = 'guidance_from_home'")
      app.from_home_spec_refresh!
      app.from_home_spec_step("edit-guidance")
      app.from_home_spec_mode.should eq(Burl::UI::App::Mode::EditGuidance)
      fork.db.exec("INSERT INTO file_settings (key, value, device) VALUES ('guidance_from_home', ?, ?)", pin, device)
      before = fork_top_guidance(fork)
      app.from_home_spec_typed!("loosened")
      app.from_home_spec_step("escape")
      app.guidance_write_failed.should eq(Burl::UI::App::GUIDANCE_NOT_SAVED_FROM_HOME)
      app.from_home_spec_mode.should eq(Burl::UI::App::Mode::EditGuidance)
      fork_top_guidance(fork).should eq(before)
      # Ctrl+S is not a leave: it writes, is refused again, and the line
      # and the box stand (burl-support, S1).
      app.from_home_spec_ctrl_s!
      app.guidance_write_failed.should eq(Burl::UI::App::GUIDANCE_NOT_SAVED_FROM_HOME)
      app.from_home_spec_mode.should eq(Burl::UI::App::Mode::EditGuidance)
      fork_top_guidance(fork).should eq(before)
      # No retry can succeed, so the second leave goes, as the line says.
      app.from_home_spec_step("escape")
      app.from_home_spec_mode.should eq(Burl::UI::App::Mode::Tree)
      app.guidance_write_failed.should be_nil
      fork_top_guidance(fork).should eq(before)
    end
  end

  # The door asks the file, not the last frame's answer: here the cached
  # one is stale (no pin when it was taken) and the door still refuses.
  it "refuses at the door on the pin as the file has it now" do
    with_opened_fork do |app, fork|
      pin, device = fork.db.query_one("SELECT value, device FROM file_settings WHERE key = 'guidance_from_home'", as: {String, String})
      fork.db.exec("DELETE FROM file_settings WHERE key = 'guidance_from_home'")
      app.from_home_spec_refresh!
      app.guidance_from_home?.should be_false
      fork.db.exec("INSERT INTO file_settings (key, value, device) VALUES ('guidance_from_home', ?, ?)", pin, device)
      app.from_home_spec_step("edit-guidance")
      app.from_home_spec_mode.should_not eq(Burl::UI::App::Mode::EditGuidance)
      app.footer_file_details.should eq(Burl::UI::Footer.guidance_from_home_refused)
    end
  end

  # The control: the same fork, a note the pin does not name.
  it "draws no mark and opens the editor on a note whose guidance is the fork's own" do
    with_opened_fork do |app, _|
      app.from_home_spec_step("expand-all")
      app.from_home_spec_step("down")
      app.from_home_spec_refresh!
      app.guidance_context_titles.first.should eq("[ show ]")
      app.from_home_spec_step("edit-guidance")
      app.from_home_spec_mode.should eq(Burl::UI::App::Mode::EditGuidance)
    end
  end
end
