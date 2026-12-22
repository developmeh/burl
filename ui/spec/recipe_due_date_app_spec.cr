require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# Plan 430, slice DUEDATE: the window's once-a-minute due-check, with a
# todo.txt line whose date does not exist and with an error. Each `dd_`
# helper is this file's own: every ui spec compiles into one binary.
class Burl::UI::App
  # One due-check, as a frame of a new minute, or a new window, makes it.
  def dd_due_check! : Nil
    @schedule_checked = nil
    run_due_recipes!
  end

  def dd_status : String?
    @link_status
  end
end

private def dd_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        tidy = notes.create(nil, "Tidy", format: "recipe", body: "Recipe: Tidy\n  Archive [[Inbox]]")
        notes.create(nil, "Inbox")
        Burl::Recipe::Acceptance.new(db.db, notes).accept!(tidy.id)
        yield db, notes
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "the window's due-check (plan 430, DUEDATE)" do
  # Predicted: nothing raised, run or said, at this start and the next, and
  # the line as it was written.
  {"due:2026-02-30", "due:2026-02-30 rec:1d", "due:2026-01-05 rec:99999999999d"}.each do |date|
    it "runs nothing for #{date}, at this start and the next" do
      dd_app do |db, notes|
        todo = notes.create(nil, "Todo", format: "todotxt", body: "Run [[Tidy]] #{date}")
        2.times do
          app = Burl::UI::App.new(notes, db)
          app.dd_due_check!
          app.dd_status.should be_nil
        end
        notes.find(todo.id).not_nil!.body.should end_with date
        notes.all.find! { |note| note.title == "Inbox" }.archived?.should be_false
      end
    end
  end

  # Predicted: the control. A date that exists runs, and the footer says so.
  it "runs a line whose date exists" do
    dd_app do |db, notes|
      notes.create(nil, "Todo", format: "todotxt", body: "Run [[Tidy]] due:2026-01-05")
      app = Burl::UI::App.new(notes, db)
      app.dd_due_check!
      app.dd_status.should eq "Ran Tidy (00:00)"
    end
  end

  # Predicted: the footer names the one that ran. The one it put away did
  # not run, and is not counted.
  it "says only what ran" do
    dd_app do |db, notes|
      first = notes.create(nil, "Put away", format: "recipe", body: "Recipe: Put away\n  Archive [[Tidy]]")
      Burl::Recipe::Acceptance.new(db.db, notes).accept!(first.id)
      notes.create(nil, "Todo", format: "todotxt", body: "Run [[Put away]] due:2026-01-05\nRun [[Tidy]] due:2026-01-05")
      app = Burl::UI::App.new(notes, db)
      app.dd_due_check!
      app.dd_status.should eq "Ran Put away (00:00)"
    end
  end

  # Predicted: an error in the check itself is said in the footer and on
  # stderr, as a failed action's is, and the window goes on.
  it "survives an error in the check" do
    dd_app do |db, notes|
      notes.create(nil, "Todo", format: "todotxt", body: "Run [[Tidy]] due:2026-01-05")
      app = Burl::UI::App.new(notes, db)
      io = IO::Memory.new
      app.action_failure_io = io
      db.db.exec("DROP TABLE recipe_runs")
      app.dd_due_check!
      app.dd_status.should eq "run due recipes failed - see stderr"
      io.to_s.should contain "recipe_runs"
    end
  end
end
