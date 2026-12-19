require "./spec_helper"
require "./support/app_helpers"
require "../src/burl_ui/*"

# The guidance editor writes to the note it was opened on, never to
# whichever note is selected when the write happens (plan 285,
# GUIDEHIDESTRAND). The selection can move under an open box: a delete by
# another program clamps the tree's selection onto the next row, and the
# leave then wrote this text over that note's guidance. A note that is
# gone or archived when the write happens gets nothing, and the text goes
# to the recovered folder and the clipboard instead.

class Burl::UI::App
  def target_spec_step(step : String) : Nil
    run_script(step)
  end

  def target_spec_mode : Mode
    @mode
  end

  def target_spec_typed!(text : String) : Nil
    @guidance_editor = RaylibWidgets::TextEditor.new(text)
  end

  # The reload an outside write gets, without a frame: the tree is
  # rebuilt from the database and the selection put back by id.
  def target_spec_reload! : Nil
    adopt_database_rows!
  end

  def target_spec_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def target_spec_selected_title : String?
    @tree.selected_row.try(&.item.title)
  end

  # One frame of the box being edited, with no key or button down.
  def target_spec_frame! : Nil
    update_edit_guidance
  end

  def target_spec_box_shown? : Bool
    guidance_shown?
  end

  # Ctrl+S in the box, which the key handler calls (`app_body.cr`).
  def target_spec_ctrl_s! : Nil
    save_guidance_in_place!
  end

  # The body has an edit waiting, so the quit's flush has a write to make.
  def target_spec_body_edited! : Nil
    @body_autosaver.edited
  end
end

# Another connection holding the write lock, as another program would.
private def target_spec_hold_lock(path : String, &)
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |holder|
    holder.using_connection do |conn|
      conn.exec "BEGIN IMMEDIATE"
      begin
        yield
      ensure
        conn.exec "ROLLBACK"
      end
    end
  end
end

# Alpha and Beta, root notes in that order; Beta has its own guidance.
# Yields the App, its database, and the two notes' ids, with the
# recovered folder pointed into the test directory.
private def with_two_notes(&)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    db = Burl::Database.create(File.join(dir, "two.burl"))
    begin
      notes = Burl::Notes.new(db.db)
      alpha = notes.create(nil, "Alpha", body: "alpha body")
      beta = notes.create(nil, "Beta", body: "beta body")
      Burl::Guidance.new(db.db).set(beta.id, ["beta rule"])
      app = Burl::UI::App.new(Burl::Notes.new(db.db), db).spec_without_queue!
      app.target_spec_select!(alpha.id)
      yield app, db, alpha.id, beta.id, File.join(dir, "recovered")
    ensure
      db.close
      {"BURL_UI_SETTINGS", Burl::UI::Recovered::DIR_ENV}.each_with_index do |key, i|
        (value = previous[i]) ? (ENV[key] = value) : ENV.delete(key)
      end
    end
  end
end

private def guidance_of(db : Burl::Database, id : Int64) : Array(String)
  Burl::Guidance.new(db.db).of(id).map(&.text)
end

private def recovered_text(folder : String) : String
  return "" unless Dir.exists?(folder)
  Dir.children(folder).map { |name| File.read(File.join(folder, name)) }.join
end

describe "The guidance editor's target (plan 285, GUIDEHIDESTRAND)" do
  it "writes to the note it opened on when the selection has moved" do
    with_two_notes do |app, db, alpha, beta, _|
      app.target_spec_step("edit-guidance")
      app.target_spec_mode.should eq(Burl::UI::App::Mode::EditGuidance)
      app.target_spec_typed!("alpha rule")
      app.target_spec_select!(beta)
      app.target_spec_step("escape")
      app.target_spec_mode.should eq(Burl::UI::App::Mode::Tree)
      guidance_of(db, alpha).should eq(["alpha rule"])
      guidance_of(db, beta).should eq(["beta rule"])
    end
  end

  # The live path: another program deletes the note, the reload clamps
  # the selection onto Beta, and the leave used to write onto Beta.
  it "keeps the text when its note was deleted, and writes nothing onto the next one" do
    with_two_notes do |app, db, alpha, beta, folder|
      app.target_spec_step("edit-guidance")
      app.target_spec_typed!("alpha rule")
      Burl::Notes.new(db.db).delete(alpha)
      app.target_spec_reload!
      app.target_spec_selected_title.should eq("Beta")
      app.target_spec_step("escape")
      app.target_spec_mode.should eq(Burl::UI::App::Mode::Tree)
      guidance_of(db, beta).should eq(["beta rule"])
      recovered_text(folder).should contain("alpha rule")
      recovered_text(folder).should contain("Alpha")
    end
  end

  # Archived in place: the selection stays, and the backend refuses the
  # write, which used to read as "the file could not be written" on every
  # leave, so the box could never be left.
  it "keeps the text when its note was archived, and leaves" do
    with_two_notes do |app, db, alpha, beta, folder|
      app.target_spec_step("edit-guidance")
      app.target_spec_typed!("alpha rule")
      Burl::Notes.new(db.db).set_archived(alpha, true)
      app.target_spec_reload!
      app.target_spec_step("escape")
      app.target_spec_mode.should eq(Burl::UI::App::Mode::Tree)
      app.guidance_write_failed.should be_nil
      guidance_of(db, alpha).should eq([] of String)
      guidance_of(db, beta).should eq(["beta rule"])
      recovered_text(folder).should contain("alpha rule")
    end
  end

  # The same keep at quit writes and does not leave (GUIDEHIDESTRAND
  # residual N2): every quit keep is the write without the leave, because
  # the render harness writes its manifest after the quit from the frame
  # it photographed (the comment above `App#keep_edits_for_quit`).
  it "keeps the text at quit when its note was archived, and leaves the mode as it was" do
    with_two_notes do |app, db, alpha, beta, folder|
      app.target_spec_step("edit-guidance")
      app.target_spec_typed!("alpha rule")
      Burl::Notes.new(db.db).set_archived(alpha, true)
      app.target_spec_reload!
      app.ready_to_quit?.should be_true
      app.target_spec_mode.should eq(Burl::UI::App::Mode::EditGuidance)
      guidance_of(db, alpha).should eq([] of String)
      guidance_of(db, beta).should eq(["beta rule"])
      recovered_text(folder).should contain("alpha rule")
      app.guidance_write_failed.should be_nil
    end
  end

  # ...and keeps it once, however often a held lock makes the quit ask
  # again (burl-support N1). Before, the keep ran on every retry -- the
  # mode it no longer leaves still says EditGuidance -- and wrote one
  # recovered file each time.
  it "keeps the text at quit once while a held lock makes the quit retry" do
    with_two_notes do |app, db, alpha, _beta, folder|
      app.target_spec_step("edit-guidance")
      app.target_spec_typed!("alpha rule")
      Burl::Notes.new(db.db).set_archived(alpha, true)
      app.target_spec_reload!
      app.target_spec_body_edited!
      target_spec_hold_lock(db.path) do
        app.ready_to_quit?.should be_false
        app.ready_to_quit?.should be_false
      end
      app.target_spec_mode.should eq(Burl::UI::App::Mode::EditGuidance)
      Dir.children(folder).size.should eq(1)
      recovered_text(folder).should contain("alpha rule")
    end
  end

  # ...but text typed while the quit waits is new text, and is kept too
  # (burl-support T1). Frames run during the wait, and the box still takes
  # typing, so a guard that only remembered "kept once" let the quit
  # finish with the later text in no file and no clipboard.
  it "keeps text typed while the quit waits, as well as the text it kept first" do
    with_two_notes do |app, db, alpha, _beta, folder|
      app.target_spec_step("edit-guidance")
      app.target_spec_typed!("alpha rule")
      Burl::Notes.new(db.db).set_archived(alpha, true)
      app.target_spec_reload!
      app.target_spec_body_edited!
      target_spec_hold_lock(db.path) do
        app.ready_to_quit?.should be_false
        app.target_spec_typed!("alpha rule, typed while waiting")
        app.ready_to_quit?.should be_false
      end
      app.ready_to_quit?.should be_true
      app.target_spec_mode.should eq(Burl::UI::App::Mode::EditGuidance)
      # Two guidance keeps, one per text. The released lock also lets the
      # waiting body edit flush into the archived note, and that is kept
      # by the body's own keep in a file of its own, not counted here.
      guidance_files = Dir.children(folder).count { |name| File.read(File.join(folder, name)).includes?("The guidance being edited") }
      guidance_files.should eq(2)
      recovered_text(folder).should contain("typed while waiting")
      # Not the clipboard: the body's keep comes after and puts the body
      # there, which is its own behaviour, not this one's.
    end
  end

  # The next frame does not leave a box nobody can see (burl-support
  # H2): the delete moved the selection off it, so the editor leaves at
  # once, keeping the text, with no key pressed.
  it "leaves on the next frame when the selection moved off its note" do
    with_two_notes do |app, db, alpha, beta, folder|
      app.target_spec_step("edit-guidance")
      app.target_spec_typed!("alpha rule")
      Burl::Notes.new(db.db).delete(alpha)
      app.target_spec_reload!
      app.target_spec_box_shown?.should be_false
      app.target_spec_frame!
      app.target_spec_mode.should eq(Burl::UI::App::Mode::Tree)
      guidance_of(db, beta).should eq(["beta rule"])
      recovered_text(folder).should contain("alpha rule")
    end
  end

  # Nothing typed is nothing to keep (burl-support H1): the box opened on
  # Beta's own guidance and was left as it was, so the clipboard stays the
  # person's and no file is written.
  it "keeps nothing and leaves the clipboard alone when nothing was typed" do
    with_two_notes do |app, db, _, beta, folder|
      app.target_spec_select!(beta)
      app.target_spec_step("edit-guidance")
      RaylibWidgets::Clipboard.write("mine")
      Burl::Notes.new(db.db).set_archived(beta, true)
      app.target_spec_reload!
      app.target_spec_step("escape")
      app.target_spec_mode.should eq(Burl::UI::App::Mode::Tree)
      RaylibWidgets::Clipboard.read.should eq("mine")
      recovered_text(folder).should eq("")
    end
  end

  # A Ctrl+S that keeps also leaves, so the same text is kept once
  # (burl-support L1).
  it "keeps the text once on Ctrl+S and leaves the box" do
    with_two_notes do |app, db, alpha, _, folder|
      app.target_spec_step("edit-guidance")
      app.target_spec_typed!("alpha rule")
      Burl::Notes.new(db.db).set_archived(alpha, true)
      app.target_spec_reload!
      app.target_spec_ctrl_s!
      app.target_spec_mode.should eq(Burl::UI::App::Mode::Tree)
      Dir.children(folder).size.should eq(1)
      recovered_text(folder).should contain("alpha rule")
    end
  end
end
