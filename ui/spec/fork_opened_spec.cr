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

  # The reload an outside write gets, then one frame of the open box.
  def from_home_spec_reload_and_frame! : Nil
    adopt_database_rows!
    update_edit_guidance
  end

  # The open box's text, as the editor holds it.
  def from_home_spec_text : String
    @guidance_editor.text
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
      # A switch leaves the window on a connection only this closes.
      app.try { |a| a.db.close unless a.db.same?(fork) }
      fork.close
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private def fork_top_guidance(fork : Burl::Database) : String
  top = Burl::Notes.new(fork.db).all.find! { |n| n.title == "Plan" }
  Burl::Guidance.new(fork.db).text(top.id) || ""
end

# The editor open on the fork's top note with "loosened" typed and the
# pin arrived while the box was open, so the next leave is refused: each
# arrival below is that first leave (plan 285, GUIDEHIDESTRAND). A second
# leave drops the text and goes, as F1b's line says.
private def refused_leave(app : Burl::UI::App, fork : Burl::Database) : Nil
  pin, device = fork.db.query_one("SELECT value, device FROM file_settings WHERE key = 'guidance_from_home'", as: {String, String})
  fork.db.exec("DELETE FROM file_settings WHERE key = 'guidance_from_home'")
  app.from_home_spec_refresh!
  app.from_home_spec_step("edit-guidance")
  fork.db.exec("INSERT INTO file_settings (key, value, device) VALUES ('guidance_from_home', ?, ?)", pin, device)
  app.from_home_spec_typed!("loosened")
end

# The from-home line up (the first leave refused), then the arrival in
# the block: afterwards the box is gone, the guidance is untouched, and
# "loosened" is in the recovered folder and on the clipboard.
private def kept_on_arrival(app : Burl::UI::App, fork : Burl::Database, switches = false, &) : Nil
  folder = File.join(File.dirname(fork.path), "recovered")
  previous = ENV[Burl::UI::Recovered::DIR_ENV]?
  ENV[Burl::UI::Recovered::DIR_ENV] = folder
  begin
    before = fork_top_guidance(fork)
    refused_leave(app, fork)
    app.from_home_spec_step("escape")
    app.guidance_write_failed.should eq(Burl::UI::App::GUIDANCE_NOT_SAVED_FROM_HOME)
    yield
    app.guidance_write_failed.should be_nil
    # J1 (GUIDEHIDESTRAND residuals): the footer still says where the
    # text went -- the keep's own line, not the arrival's, in the frame
    # the arrival happened.
    app.footer_file_details.should eq(Burl::UI::Footer.from_home_unsaved(Burl::UI::Recovered.dir_for_footer))
    kept = Dir.exists?(folder) ? Dir.children(folder).map { |name| File.read(File.join(folder, name)) }.join : ""
    kept.should contain("loosened")
    kept.should contain("comes from home")
    RaylibWidgets::Clipboard.read.should eq("loosened")
    fork_top_guidance(fork).should eq(before) unless switches
  ensure
    previous ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
  end
end

# Still editing the box, with its line and the text.
private def box_kept(app : Burl::UI::App) : Nil
  app.from_home_spec_mode.should eq(Burl::UI::App::Mode::EditGuidance)
  app.guidance_write_failed.should eq(Burl::UI::App::GUIDANCE_NOT_SAVED_FROM_HOME)
  app.from_home_spec_text.should eq("loosened")
  app.guidance_shown?.should be_true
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

  # `[ hide ]` leaves through the same leave (plan 285, GUIDEHIDESTRAND):
  # refused, the box stays shown with its line and the mode stays
  # editing it; the second press is the second leave, which drops the
  # text, and only then does the box hide.
  it "keeps the box shown on a refused hide, and hides on the second" do
    with_opened_fork do |app, fork|
      pin, device = fork.db.query_one("SELECT value, device FROM file_settings WHERE key = 'guidance_from_home'", as: {String, String})
      fork.db.exec("DELETE FROM file_settings WHERE key = 'guidance_from_home'")
      app.from_home_spec_refresh!
      app.from_home_spec_step("edit-guidance")
      fork.db.exec("INSERT INTO file_settings (key, value, device) VALUES ('guidance_from_home', ?, ?)", pin, device)
      before = fork_top_guidance(fork)
      app.from_home_spec_typed!("loosened")
      app.guidance_shown?.should be_true
      app.from_home_spec_step("toggle-guidance-box")
      app.guidance_write_failed.should eq(Burl::UI::App::GUIDANCE_NOT_SAVED_FROM_HOME)
      app.from_home_spec_mode.should eq(Burl::UI::App::Mode::EditGuidance)
      app.guidance_shown?.should be_true
      app.from_home_spec_step("toggle-guidance-box")
      app.from_home_spec_mode.should eq(Burl::UI::App::Mode::Tree)
      app.guidance_shown?.should be_false
      app.guidance_write_failed.should be_nil
      fork_top_guidance(fork).should eq(before)
    end
  end

  # The footer's `menu` fires on the release, after the press has tried
  # the leave (plan 285, GUIDEHIDESTRAND). Refused, the menu stays shut
  # and the box keeps its line and the text; once the second leave has
  # gone, the same release opens the menu.
  it "keeps the footer menu shut over a refused leave, and opens it after the second" do
    with_opened_fork do |app, fork|
      pin, device = fork.db.query_one("SELECT value, device FROM file_settings WHERE key = 'guidance_from_home'", as: {String, String})
      fork.db.exec("DELETE FROM file_settings WHERE key = 'guidance_from_home'")
      app.from_home_spec_refresh!
      app.from_home_spec_step("edit-guidance")
      fork.db.exec("INSERT INTO file_settings (key, value, device) VALUES ('guidance_from_home', ?, ?)", pin, device)
      app.from_home_spec_typed!("loosened")
      app.from_home_spec_step("escape")
      app.guidance_write_failed.should eq(Burl::UI::App::GUIDANCE_NOT_SAVED_FROM_HOME)
      app.footer_menu_pressed
      app.from_home_spec_mode.should eq(Burl::UI::App::Mode::EditGuidance)
      app.guidance_write_failed.should eq(Burl::UI::App::GUIDANCE_NOT_SAVED_FROM_HOME)
      app.from_home_spec_text.should eq("loosened")
      app.from_home_spec_step("escape")
      app.from_home_spec_mode.should eq(Burl::UI::App::Mode::Tree)
      app.footer_menu_pressed
      app.from_home_spec_mode.should eq(Burl::UI::App::Mode::FileMenu)
    end
  end

  # Arrivals that would take the window elsewhere while the box is open
  # (plan 285, GUIDEHIDESTRAND): each leaves the box first, and a refused
  # leave keeps it and does nothing. The control in each is the same
  # arrival after the second leave, which has gone, and then it acts.
  it "drops no file over a refused leave, and drops it after the second" do
    with_opened_fork do |app, fork|
      file = File.join(File.dirname(fork.path), "dropped.txt")
      File.write(file, "dropped")
      refused_leave(app, fork)
      app.drop_file!(file)
      box_kept(app)
      app.from_home_spec_step("escape")
      app.drop_file!(file)
      app.from_home_spec_mode.should eq(Burl::UI::App::Mode::EditBody)
    end
  end

  it "follows no burl link over a refused leave, and follows it after the second" do
    with_opened_fork do |app, fork|
      sid = fork.db.query_one("SELECT stable_id FROM notes WHERE title = 'Plan child'", as: String)
      refused_leave(app, fork)
      app.follow_burl_link!("burl://note/#{sid}#L1").should be_true
      box_kept(app)
      app.from_home_spec_step("escape")
      app.follow_burl_link!("burl://note/#{sid}#L1").should be_true
      app.from_home_spec_mode.should eq(Burl::UI::App::Mode::EditBody)
    end
  end

  it "takes no import link over a refused leave, and takes it after the second" do
    with_opened_fork do |app, fork|
      refused_leave(app, fork)
      app.receive_import_link!("burl://import/unreadable")
      box_kept(app)
      app.from_home_spec_step("escape")
      app.receive_import_link!("burl://import/unreadable")
      app.from_home_spec_mode.should eq(Burl::UI::App::Mode::Serve)
    end
  end

  # No control after the second leave: a switch that goes closes the
  # fork under `with_opened_fork`. Master switched here, so the arm that
  # stays is the one that was red.
  it "opens no other notebook over a refused leave" do
    with_opened_fork do |app, fork|
      other = File.join(File.dirname(fork.path), "other.burl")
      Burl::Database.create(other).close
      refused_leave(app, fork)
      app.open_database!(other)
      box_kept(app)
      app.db.path.should eq(fork.path)
    end
  end

  # After the from-home line, an arrival is not the person leaving again
  # (burl-coordinator, 2026-10-31): the text goes to the clipboard and the
  # recovered folder, never dropped, and the arrival goes ahead.
  {
    "a dropped file" => ->(app : Burl::UI::App, fork : Burl::Database) {
      file = File.join(File.dirname(fork.path), "dropped.txt")
      File.write(file, "dropped")
      app.drop_file!(file)
      app.from_home_spec_mode.should eq(Burl::UI::App::Mode::EditBody)
    },
    "a burl link" => ->(app : Burl::UI::App, fork : Burl::Database) {
      sid = fork.db.query_one("SELECT stable_id FROM notes WHERE title = 'Plan child'", as: String)
      app.follow_burl_link!("burl://note/#{sid}#L1").should be_true
      app.from_home_spec_mode.should eq(Burl::UI::App::Mode::EditBody)
    },
    "an import link" => ->(app : Burl::UI::App, _fork : Burl::Database) {
      app.receive_import_link!("burl://import/unreadable")
      app.from_home_spec_mode.should eq(Burl::UI::App::Mode::Serve)
    },
  }.each do |what, arrive|
    it "keeps the from-home text in the recovered folder when #{what} arrives over its line" do
      with_opened_fork do |app, fork|
        kept_on_arrival(app, fork) { arrive.call(app, fork) }
      end
    end
  end

  # Another program deleting the note moves the selection, and the next
  # frame leaves the box (burl-support H2). That is not the person leaving
  # either, so over the from-home line it keeps the text (K1).
  it "keeps the from-home text in the recovered folder when another program deletes its note" do
    with_opened_fork do |app, fork|
      kept_on_arrival(app, fork, switches: true) do
        top = Burl::Notes.new(fork.db).all.find! { |n| n.title == "Plan" }
        Burl::Notes.new(fork.db).delete(top.id)
        app.from_home_spec_reload_and_frame!
        app.from_home_spec_mode.should eq(Burl::UI::App::Mode::Tree)
      end
    end
  end

  # The switch closes the fork the fixture opened, so it is read back
  # before the fixture's own close, which then has nothing left to close.
  it "keeps the from-home text in the recovered folder when another notebook is opened over its line" do
    with_opened_fork do |app, fork|
      other = File.join(File.dirname(fork.path), "other.burl")
      Burl::Database.create(other).close
      kept_on_arrival(app, fork, switches: true) do
        app.open_database!(other)
        app.db.path.should eq(other)
      end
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
