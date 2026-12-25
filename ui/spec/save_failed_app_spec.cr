require "./spec_helper"
require "./support/app_helpers"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan SAVEKEEPS (Paul, 2026-12-24): a save that fails keeps the
# window and the text. The autosave, Ctrl+S, a rename, leaving a note, the
# queue of waiting changes and Quit, on a real `App` with no
# window, with the failure armed by the `save-fails:<kind>` script step.
# The frame's clocks are driven directly, as `autosave_freeze_spec.cr` does.
class Burl::UI::App
  def sk_open!(id : Int64) : Nil
    @tree.select_item(id)
    sync_body_to_selection!
  end

  def sk_type!(text : String) : Nil
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  def sk_write!(dt : Float64) : Nil
    @frame += SAVE_ANNOUNCE_FRAMES
    @elapsed += dt
    write_to_database!(dt)
  end

  def sk_body_dirty? : Bool
    @body_autosaver.dirty?
  end

  def sk_attempts : Int32
    @save_failed_attempts
  end

  def sk_begin_notebook_swap! : Nil
    begin_notebook_swap!
  end

  def sk_go!(id : Int64) : Nil
    @tree.select_item(id)
    sync_body_to_selection!
  end

  def sk_shown : Int64?
    @body_note_id
  end

  def sk_text : String
    @body_editor.text
  end

  def sk_rename!(title : String) : Nil
    begin_rename!
    title.each_char { |ch| rename_type_char(ch) }
  end

  def sk_renaming? : Bool
    @mode.rename?
  end

  def sk_drain!(dt : Float64) : Nil
    @elapsed += dt
    @frame += 1
    poll_held_elsewhere!
    drain_queue!
  end

  def sk_waiting? : Bool
    @write_queue.try(&.waiting?) || false
  end
end

private KEPT      = "could not save - your text is still here - Ctrl+S tries again"
private KEPT_FULL = "could not save - the disk is full - your text is still here - Ctrl+S tries again"

private record Kept, app : Burl::UI::App, notes : Burl::Notes, id : Int64, other : Int64, io : IO::Memory, recovered : String, path : String do
  def title : String
    notes.find(id).not_nil!.title
  end

  def body : String
    notes.find(id).not_nil!.body
  end

  def kept_text : String
    Dir.glob(File.join(recovered, "*.md")).map { |path| File.read(path) }.join
  end
end

private def with_open_note(queue : Bool = false, &)
  saved = {"BURL_UI_SETTINGS", "BURL_UI_RECOVERED_DIR", "BURL_UI_CRASH_DIR"}.map { |name| {name, ENV[name]?} }
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV["BURL_UI_RECOVERED_DIR"] = recovered = File.join(dir, "recovered")
    ENV["BURL_UI_CRASH_DIR"] = File.join(dir, "crashes")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Typed", "first line", format: "markdown")
        other = notes.create(nil, "Other", "other line", format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.spec_without_queue! unless queue
        io = IO::Memory.new
        app.action_failure_io = io
        app.sk_open!(note.id)
        yield Kept.new(app, notes, note.id, other.id, io, recovered, db.path)
      end
    ensure
      saved.each { |(name, value)| value ? (ENV[name] = value) : ENV.delete(name) }
    end
  end
end

# Another program holding the notebook's write lock.
private def sk_hold_lock(path : String, &)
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

private def fails_and_keeps(kind : String, line : String) : Nil
  with_open_note do |t|
    t.app.spec_run_script_step("save-fails:#{kind}")
    t.app.sk_type!("typed ")
    t.app.sk_write!(4.0)

    t.app.footer_file_details.should eq line
    t.app.footer_file_error?.should be_true
    t.app.footer_save_state.should eq "not saved"
    t.app.footer_save_error?.should be_true
    t.app.sk_body_dirty?.should be_true
    t.body.should eq "first line"
    t.kept_text.should contain "typed first line"
    t.io.to_s.lines.first.should start_with "burl: could not save and kept running: "
  end
end

describe "a save that fails keeps the window and the text" do
  it "keeps the text of an autosave that hits a full disk, and says the disk is full" do
    fails_and_keeps("full", KEPT_FULL)
  end

  it "keeps the text of an autosave that fails on an error that is not SQLite's" do
    fails_and_keeps("error", KEPT)
  end

  it "keeps the text of an autosave when the rewrite of the file's end fails" do
    fails_and_keeps("tail", KEPT)
  end

  it "says so at Ctrl+S too, and raises nothing" do
    {"full" => KEPT_FULL, "disk" => KEPT, "error" => KEPT}.each do |kind, line|
      with_open_note do |t|
        t.app.spec_run_script_step("save-fails:#{kind}")
        t.app.sk_type!("typed ")
        t.app.spec_run_script_step("save")

        t.app.footer_file_details.should eq line
        t.app.footer_save_state.should eq "not saved"
        t.body.should eq "first line"
      end
    end
  end

  it "lets typing go on, and lands all of it at the next save that works" do
    with_open_note do |t|
      t.app.spec_run_script_step("save-fails:full")
      t.app.sk_type!("one ")
      t.app.sk_write!(4.0)
      t.app.sk_type!("two ")
      t.app.spec_run_script_step("save-works")
      t.app.sk_write!(4.0)
      t.app.sk_write!(4.0)

      t.body.should eq "one two first line"
      t.app.footer_file_details.should_not contain "could not save"
      t.app.footer_save_state.should_not eq "not saved"
    end
  end

  it "tries again at the next change once the typing pauses, not at each frame or key" do
    with_open_note do |t|
      t.app.spec_run_script_step("save-fails:full")
      t.app.sk_type!("one ")
      t.app.sk_write!(4.0)
      t.app.sk_write!(1.0)
      t.app.sk_write!(4.0)
      t.app.sk_attempts.should eq 1

      t.app.sk_type!("two ")
      t.app.sk_write!(0.1)
      t.app.sk_attempts.should eq 1
      t.app.sk_write!(4.0)
      t.app.sk_attempts.should eq 2
    end
  end

  it "tries again every 30 seconds with nothing typed" do
    with_open_note do |t|
      t.app.spec_run_script_step("save-fails:error")
      t.app.sk_type!("one ")
      t.app.sk_write!(4.0)
      t.app.sk_write!(29.0)
      t.app.sk_attempts.should eq 1
      t.app.spec_run_script_step("save-works")
      t.app.sk_write!(2.0)
      t.app.sk_write!(1.0)

      t.body.should eq "one first line"
      t.app.footer_save_state.should_not eq "not saved"
    end
  end

  it "after a disk failure, tries again only on Ctrl+S" do
    {"disk", "tail"}.each do |kind|
      with_open_note do |t|
        t.app.spec_run_script_step("save-fails:#{kind}")
        t.app.sk_type!("one ")
        t.app.sk_write!(4.0)
        t.app.spec_run_script_step("save-works")
        t.app.sk_type!("two ")
        t.app.sk_write!(4.0)
        t.app.sk_write!(60.0)
        t.body.should eq "first line"

        t.app.spec_run_script_step("save")
        t.body.should eq "one two first line"
        t.app.footer_save_state.should_not eq "not saved"
      end
    end
  end

  it "says one line on stderr for one kind of failure, however often it happens" do
    with_open_note do |t|
      t.app.spec_run_script_step("save-fails:full")
      t.app.sk_type!("one ")
      t.app.sk_write!(4.0)
      t.app.sk_write!(31.0)
      t.app.sk_attempts.should eq 2
      t.io.to_s.lines.count(&.starts_with?("burl:")).should eq 1
    end
  end

  it "takes a damaged file to the read-only window, with the text kept" do
    with_open_note do |t|
      t.app.spec_run_script_step("save-fails:damaged")
      t.app.sk_type!("typed ")
      t.app.sk_write!(4.0)

      t.app.damaged?.should be_true
      t.app.footer_save_state.should start_with "damaged - read only: "
      t.kept_text.should contain "typed first line"
    end
  end

  # Its control: a held lock is not a failed save, and keeps today's retries.
  it "leaves a held lock to today's quick retry" do
    with_open_note do |t|
      t.app.spec_run_script_step("save-fails:busy")
      t.app.sk_type!("one ")
      t.app.sk_write!(4.0)

      t.app.sk_attempts.should eq 0
      t.app.footer_save_state.should_not eq "not saved"
      t.io.to_s.should be_empty
    end
  end

  it "still ends the process when a notebook switch is half done" do
    with_open_note do |t|
      t.app.spec_run_script_step("save-fails:error")
      t.app.sk_type!("one ")
      t.app.sk_begin_notebook_swap!
      expect_raises(Burl::UI::App::SaveFault) { t.app.sk_write!(4.0) }
    end
  end

  it "keeps the rename field and the typed title when the rename fails" do
    with_open_note do |t|
      t.app.spec_run_script_step("save-fails:error")
      t.app.sk_rename!("New name")
      t.app.commit_rename!

      t.app.sk_renaming?.should be_true
      t.app.rename_text.should eq "New name"
      t.app.footer_file_details.should eq KEPT
      t.app.footer_save_state.should eq "not saved"
      t.title.should eq "Typed"
      t.kept_text.should contain "New name"

      t.app.spec_run_script_step("save-works")
      t.app.commit_rename!
      t.title.should eq "New name"
      t.app.sk_renaming?.should be_false
      t.app.footer_save_state.should_not eq "not saved"
    end
  end

  it "tries the rename again on Ctrl+S, and does not call it saved while it fails" do
    with_open_note do |t|
      t.app.spec_run_script_step("save-fails:full")
      t.app.sk_rename!("New name")
      t.app.commit_rename!
      t.app.spec_run_script_step("save")

      t.app.sk_renaming?.should be_true
      t.app.footer_save_state.should eq "not saved"

      t.app.spec_run_script_step("save-works")
      t.app.spec_run_script_step("save")
      t.title.should eq "New name"
      t.app.sk_renaming?.should be_false
    end
  end

  it "stays on a note that cannot be saved on the way out, until it can" do
    with_open_note do |t|
      t.app.spec_run_script_step("save-fails:full")
      t.app.sk_type!("typed ")
      t.app.sk_go!(t.other)

      t.app.sk_shown.should eq t.id
      t.app.sk_text.should eq "typed first line"
      t.app.footer_file_details.should eq KEPT_FULL
      t.body.should eq "first line"
      t.kept_text.should contain "typed first line"

      t.app.spec_run_script_step("save-works")
      t.app.sk_go!(t.other)
      t.app.sk_shown.should eq t.other
      t.app.footer_save_state.should_not eq "not saved"
      t.body.should eq "typed first line"
    end
  end

  it "refuses the first quit that cannot save, and the second leaves with the text kept" do
    with_open_note do |t|
      t.app.spec_run_script_step("save-fails:full")
      t.app.sk_type!("typed ")

      t.app.ready_to_quit?.should be_false
      t.app.footer_file_details.should eq "not quit - a copy is in #{Burl::UI::Recovered.dir_for_footer} - your text could not be saved - quit again to leave"
      t.app.footer_save_state.should eq "not saved"
      t.kept_text.should contain "typed first line"

      t.app.ready_to_quit?.should be_true
      t.body.should eq "first line"
    end
  end

  it "says the text is left behind when no copy of it could be written" do
    with_open_note do |t|
      # A file where the recovered folder would be made.
      File.write(t.recovered, "")
      t.app.spec_run_script_step("save-fails:full")
      t.app.sk_type!("typed ")

      t.app.ready_to_quit?.should be_false
      t.app.footer_file_details.should eq "not quit - your text could not be saved - quit again to leave without it"
      t.app.ready_to_quit?.should be_true
    end
  end

  it "saves and leaves at a quit once the save works again" do
    with_open_note do |t|
      t.app.spec_run_script_step("save-fails:error")
      t.app.sk_type!("typed ")
      t.app.ready_to_quit?.should be_false
      t.app.spec_run_script_step("save-works")

      t.app.ready_to_quit?.should be_true
      t.body.should eq "typed first line"
    end
  end

  it "leaves at once when nothing is unsaved" do
    with_open_note do |t|
      t.app.spec_run_script_step("save-fails:error")
      t.app.ready_to_quit?.should be_true
    end
  end

  it "keeps a waiting change in the queue when it cannot land, and lands it later" do
    with_open_note(queue: true) do |t|
      t.app.sk_type!("typed ")
      sk_hold_lock(t.path) { t.app.sk_write!(4.0) }
      t.app.sk_waiting?.should be_true

      t.app.spec_run_script_step("save-fails:full")
      t.app.sk_drain!(5.0)
      t.app.sk_waiting?.should be_true
      t.app.footer_file_details.should eq KEPT_FULL
      t.app.footer_save_state.should eq "not saved"
      t.body.should eq "first line"

      t.app.spec_run_script_step("save-works")
      t.app.sk_drain!(31.0)
      t.app.sk_waiting?.should be_false
      t.body.should eq "typed first line"
    end
  end
end

private def sk_reports : Array(String)
  Dir.glob(File.join(ENV["BURL_UI_CRASH_DIR"], "*"))
end

# burl's own refusals are errors of SQLite's class, so an arm that takes
# every such error takes them too.
describe "a refusal is not a save that failed" do
  {"busy", "queue-ahead", "from-home"}.each do |kind|
    it "says no failure and writes no report when an autosave or Ctrl+S meets #{kind}" do
      with_open_note do |t|
        t.app.sk_type!("typed ")
        t.app.spec_run_script_step("save-fails:#{kind}")
        t.app.sk_write!(4.0)
        t.app.spec_run_script_step("save")
        t.app.footer_save_state.should_not eq "not saved"
        t.io.to_s.should_not contain "could not save"
        sk_reports.should be_empty
      end
    end

    it "writes no report when the save at the close meets #{kind}" do
      with_open_note do |t|
        t.app.spec_run_script_step("save-fails:#{kind}")
        t.app.close_database!
        t.io.to_s.should_not contain "could not save"
        sk_reports.should be_empty
      end
    end
  end

  # The control: the same close, on a full disk, does leave its one report.
  it "writes one report when the save at the close meets a full disk" do
    with_open_note do |t|
      t.app.spec_run_script_step("save-fails:full")
      t.app.close_database!
      sk_reports.size.should eq 1
    end
  end

  {"busy", "queue-ahead"}.each do |kind|
    it "refuses a quit that meets #{kind} without calling it a failure" do
      with_open_note do |t|
        t.app.sk_type!("typed ")
        t.app.spec_run_script_step("save-fails:#{kind}")
        t.app.ready_to_quit?.should be_false
        t.io.to_s.should_not contain "could not save"
        sk_reports.should be_empty
      end
    end
  end
end
