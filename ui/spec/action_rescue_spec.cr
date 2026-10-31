require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 285, rescue per action (Paul, 2026-10-30): an action that raises an
# error no rescue arm lists leaves the window open, the notebook as the
# action left it, a stderr line with the backtrace, and the footer line.
#
# On a real `App` with no window, driven through the script route, which
# reaches a verb through the same table a key or a menu entry does
# (`action_table_app_spec.cr`). With the rescue arm made to re-raise, the
# first example's step raises `ActionFault` out of `run_script_step`: in
# the running app that is the process ending. Removing the guard instead
# proves nothing, because the fault is injected by the guard too.
class Burl::UI::App
  def spec_actions : RaylibCompose::ActionTable
    @actions
  end

  def spec_run_script_step(step : String) : Nil
    run_script_step(step)
  end

  def spec_footer_status : String?
    @link_status
  end

  def spec_note_count : Int32
    @db.db.scalar("SELECT count(*) FROM notes").as(Int64).to_i
  end

  def spec_begin_notebook_swap! : Nil
    begin_notebook_swap!
  end

  def spec_end_notebook_swap! : Nil
    end_notebook_swap!
  end
end

# A SQLite error with a chosen primary code, as `NewerFileRefused` makes
# its own.
private class SpecSqliteFault < SQLite3::Exception
  def initialize(code : Int32)
    @message = "spec fault, code #{code}"
    @code = code
  end
end

private def with_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
        io = IO::Memory.new
        app.action_failure_io = io
        yield app, io
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "rescue per action (plan 285)" do
  it "survives a failed action, keeping what it committed, with a stderr line, its backtrace and the footer line" do
    with_app do |app, io|
      before = app.spec_note_count
      app.spec_run_script_step("action-fails:create-sibling")
      app.spec_run_script_step("create-sibling")

      # The verb ran before the fault: its note is in the file.
      app.spec_note_count.should eq before + 1
      app.spec_footer_status.should eq "create-sibling failed - see stderr"
      lines = io.to_s.lines
      lines.first.should start_with %(burl: action "create-sibling" failed and burl kept running: )
      lines.first.should end_with "(Burl::UI::App::ActionFault)"
      lines.size.should be > 1
      lines[1..].each(&.should(start_with("  from ")))
    end
  end

  it "runs a second action normally after one failed" do
    with_app do |app, io|
      app.spec_run_script_step("action-fails:create-sibling")
      app.spec_run_script_step("create-sibling")
      app.spec_run_script_step("escape")
      failed_output = io.to_s
      before = app.spec_note_count

      app.spec_run_script_step("create-sibling")

      app.spec_note_count.should eq before + 1
      io.to_s.should eq failed_output
    end
  end

  it "passes the frame loop's refusals through to the arms that answer them" do
    with_app do |app, io|
      app.spec_actions.register("spec-newer-file", -> { raise Burl::NewerFileRefused.new; nil })
      expect_raises(Burl::NewerFileRefused) { app.spec_run_script_step("spec-newer-file") }
      io.to_s.should be_empty
    end
  end

  {10 => "IOERR", 11 => "CORRUPT", 26 => "NOTADB"}.each do |code, label|
    it "still ends the process on SQLite #{label}, extended codes included" do
      with_app do |app, io|
        extended = code | (1 << 8)
        app.spec_actions.register("spec-fatal", -> { raise SpecSqliteFault.new(extended); nil })
        expect_raises(SpecSqliteFault) { app.spec_run_script_step("spec-fatal") }
        io.to_s.should be_empty
      end
    end
  end

  it "still ends the process when the tail rewrite's own write fails" do
    with_app do |app, io|
      app.spec_actions.register("spec-tail-write", -> { raise Burl::MainFile::Error.new("x.burl", "write_at", 10); nil })
      expect_raises(Burl::MainFile::Error) { app.spec_run_script_step("spec-tail-write") }
      io.to_s.should be_empty
    end
  end

  # The support seat's R1: between closing the old notebook and finishing
  # `#reset_to!`, `@db` and the tree can name different notebooks, so an
  # error there is not survived.
  it "still ends the process when a notebook switch fails partway" do
    with_app do |app, io|
      app.spec_actions.register("spec-half-switch", -> {
        app.spec_begin_notebook_swap!
        raise "broke between the close and the rebuild"
        nil
      })
      expect_raises(Exception, /between the close/) { app.spec_run_script_step("spec-half-switch") }
      io.to_s.should be_empty
    end
  end

  # Its control: a switch that finished leaves later failures survivable.
  it "survives an error after a notebook switch has finished" do
    with_app do |app, io|
      app.spec_actions.register("spec-after-switch", -> {
        app.spec_begin_notebook_swap!
        app.spec_end_notebook_swap!
        raise "broke after the rebuild"
        nil
      })
      app.spec_run_script_step("spec-after-switch")
      io.to_s.should contain %(action "spec-after-switch" failed)
    end
  end

  # The absence control for the three above: a SQLite error that is not on
  # the list is survived like any other.
  it "survives a SQLite error whose code is not on the fatal list" do
    with_app do |app, io|
      app.spec_actions.register("spec-full", -> { raise SpecSqliteFault.new(13); nil })
      app.spec_run_script_step("spec-full")
      io.to_s.should contain %(action "spec-full" failed)
    end
  end

  it "stops the whole gesture at a failed inner verb, and says it once, under the outer name" do
    with_app do |app, io|
      ran = [] of String
      actions = app.spec_actions
      actions.register("spec-inner", -> { raise "inner broke"; nil })
      actions.register("spec-outer", -> {
        ran << "before"
        actions["spec-inner"].call
        ran << "after"
        nil
      })
      app.spec_run_script_step("spec-outer")
      ran.should eq ["before"]
      io.to_s.lines.count(&.starts_with?("burl:")).should eq 1
      app.spec_footer_status.should eq "spec-outer failed - see stderr"
    end
  end

  # The guard re-raises every class `App#loop_refusal?` names, so that
  # ui.cr's arms answer it. A class one list names and the other does not
  # is either survived with the wrong footer line or ends the process, and
  # nothing at compile time would say so.
  it "names the same refusals ui.cr's frame loop rescues" do
    root = File.expand_path("../src", __DIR__)
    refusal_text = File.read(File.join(root, "burl_ui/app_action_rescue.cr"))[/def loop_refusal\?.*?\n          true\n/m]
    passed = refusal_text.scan(/Burl::[\w:]+/).map(&.[0]).to_set

    loop_text = File.read(File.join(root, "ui.cr"))
    frame_loop = loop_text[/^  begin\n    app\.update\n(.*?)^  end\n/m, 1]
    rescued = frame_loop.lines.select(&.lstrip.starts_with?("rescue "))
      .flat_map(&.scan(/Burl::[\w:]+/).map(&.[0])).to_set

    rescued.should_not be_empty
    passed.should eq rescued
  end
end
