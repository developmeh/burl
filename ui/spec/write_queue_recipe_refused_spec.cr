require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# A run by hand whose step the write lock refuses (plan 2623 slice 5b, R1,
# R9 and R10): the run pauses before that step, the first as any later one,
# the footer says why, no step is left in the queue, and continue finishes
# the run with each step written once. The proof on master is
# `write_queue_recipe_twice_spec.cr`, on lane-writequeue-runtwice.

# The window's notes, which call `after_create` once a note is made and its
# write has ended, where another process could take the lock: a step may make
# its note inside a larger write of its own. A subclass, because `create`
# replaced in `Burl::Notes` itself does not compile for another spec's
# subclass of it.
private class WqrrNotes < Burl::Notes
  property after_create : Proc(Nil)? = nil
  @writes = 0
  @made = false

  def create(parent_id : Int64?, title : String, body : String = "",
             icon : String? = nil, sort_key : String? = nil,
             format : String = "markdown", extension : String? = nil) : Burl::Note
    super.tap { @made = true; write_ended }
  end

  def atomically(&)
    @writes += 1
    begin
      result = super { |conn| yield conn }
    ensure
      @writes -= 1
    end
    write_ended
    result
  end

  private def write_ended : Nil
    return unless @made && @writes.zero?
    @made = false
    @after_create.try(&.call)
  end
end

class Burl::UI::App
  def wqrr_open!(title : String) : Nil
    @queue_frame_budget = 1.hour
    @tree.select_item(@db.db.query_one("SELECT id FROM notes WHERE title = ?", title, as: Int64))
    reload_body_from_tree!
  end

  # A click on one of the run bar's buttons, as ui.cr's frame loop runs it.
  def wqrr_click!(action : String) : Nil
    Burl::WriteTransaction.with_busy_timeout(0) { recipe_bar_act!(action) }
  rescue ex : Burl::Queued
    note_queued!(ex)
  end

  def wqrr_land! : Nil
    4.times do
      @elapsed += HELD_PROBE_SECONDS
      Burl::WriteTransaction.with_busy_timeout(0) { drain_queue! }
    end
  end

  # The bar's words on the right, and its buttons' names.
  def wqrr_bar : {String, Array(String)}
    parts = recipe_run_bar_parts
    {parts[2], parts[1].map(&.[0])}
  end

  def wqrr_said : String?
    @link_status
  end
end

private WQRR_REFUSED = "could not run the recipe - another program is writing"
private WQRR_MAKE    = %(  Make markdown note "First" under [[Lists]]\n  Make markdown note "Second" under [[Lists]])
private WQRR_ARCHIVE = %(  Archive [[Old]]\n  Make markdown note "Second" under [[Lists]])
private WQRR_CALL    = %(  Make both under [[Lists]])
private WQRR_VERB    = %(Verb: Make both under {n: note}\n  Doc: Makes two notes.\n  n: where they go\n  Make markdown note "First" under n\n  Make markdown note "Second" under n)

private record WqrrWindow, app : Burl::UI::App, notes : WqrrNotes, path : String, db : Burl::Database, lock : DB::Connection do
  def hold : Nil
    lock.exec "BEGIN IMMEDIATE"
  end

  def free : Nil
    lock.exec "ROLLBACK"
  end

  def queued : Array(String)
    file = Burl::WriteQueue.path_for(path)
    File.exists?(file) ? Burl::WriteQueue.read(file).lines.map(&.kind) : [] of String
  end

  def made : Array(String)
    db.db.query_all("SELECT title FROM notes WHERE title IN ('First', 'Second') ORDER BY title", as: String)
  end

  def archived? : Bool
    Burl::Notes.new(db.db).all.any? { |note| note.title == "Old" && note.archived? }
  end
end

# A window on an accepted recipe of `steps`, and a second connection to
# take the write lock with.
private def wqrr_window(steps : String, &)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    path = File.join(dir, "n.burl")
    db = Burl::Database.create(path)
    notes = WqrrNotes.new(db.db)
    {"Lists", "Old", "Kept"}.each { |title| notes.create(nil, title) }
    notes.create(nil, "Make both", WQRR_VERB, format: "recipe")
    recipe = notes.create(nil, "Weekly", "Recipe: Weekly\n" + steps, format: "recipe")
    Burl::Recipe::Acceptance.new(db.db, notes).accept!(recipe.id)
    db.save
    app = Burl::UI::App.new(notes, db)
    begin
      app.wqrr_open!("Weekly")
      DB.open("sqlite3://#{URI.encode_path(path)}") do |other|
        other.using_connection { |lock| yield WqrrWindow.new(app, notes, path, db, lock) }
      end
    ensure
      app.close_database!
    end
  ensure
    previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
    previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
  end
end

describe "a run by hand whose first step the write lock refuses (plan 2623, 5b R1 and R9)" do
  # Predicted: for a step that makes a note, whose write used to be queued,
  # and one that archives, which writes in a window of its own; by run and
  # by step through. None done, so the count is 0.
  {"run" => "recipe-run", "step through" => "recipe-step"}.each do |name, action|
    {"makes a note" => WQRR_MAKE, "archives a note" => WQRR_ARCHIVE}.each do |kind, steps|
      it "pauses before a step that #{kind}, by #{name}, and continue finishes it" do
        wqrr_window(steps) do |win|
          win.hold
          win.app.wqrr_click!(action)
          win.app.wqrr_bar.should eq({"step 0 of 2  .  real run, paused", ["step", "continue", "stop"]})
          win.app.wqrr_said.should eq(WQRR_REFUSED)
          win.queued.should be_empty
          win.free
          win.app.wqrr_land!
          win.made.should be_empty
          win.app.wqrr_click!("recipe-continue")
          win.app.wqrr_bar[0].should start_with("done")
          win.app.wqrr_said.should_not eq(WQRR_REFUSED)
          win.made.should eq(steps == WQRR_MAKE ? ["First", "Second"] : ["Second"])
          win.archived?.should eq(steps == WQRR_ARCHIVE)
        end
      end
    end
  end

  # Predicted: `QueueAhead` said "recipe-run failed - see stderr" here.
  it "says the same while a change waits, and continue finishes it once that lands" do
    wqrr_window(WQRR_ARCHIVE) do |win|
      win.hold
      win.app.wqrr_open!("Kept")
      begin
        Burl::WriteTransaction.with_busy_timeout(0) { win.app.spec_step("rename,type:Groceries,rename-commit") }
      rescue ex : Burl::Queued
        win.app.note_queued!(ex)
      end
      win.queued.should eq(["rename"])
      win.app.wqrr_open!("Weekly")
      win.app.wqrr_click!("recipe-run")
      win.app.wqrr_said.should eq(WQRR_REFUSED)
      win.app.wqrr_bar[0].should eq("step 0 of 2  .  real run, paused")
      win.queued.should eq(["rename"])
      win.free
      win.app.wqrr_land!
      win.app.wqrr_click!("recipe-continue")
      win.archived?.should be_true
      win.made.should eq(["Second"])
    end
  end
end

describe "a run by hand whose later step the write lock refuses (plan 2623, 5b R9)" do
  # Predicted: paused after the first step, which undo can take back.
  it "pauses there with the first step's undo, and continue finishes it" do
    wqrr_window(WQRR_MAKE) do |win|
      win.notes.after_create = -> { win.notes.after_create = nil; win.hold }
      win.app.wqrr_click!("recipe-run")
      win.app.wqrr_bar[0].should eq("step 1 of 2  .  real run, paused")
      win.app.wqrr_said.should eq(WQRR_REFUSED)
      win.queued.should be_empty
      win.made.should eq(["First"])
      win.free
      win.app.wqrr_click!("recipe-continue")
      win.made.should eq(["First", "Second"])
      win.app.wqrr_click!("recipe-undo-run")
      win.made.should be_empty
    end
  end

  # Predicted: the recipe's one step has begun and not ended, so the run
  # pauses inside the verb note.
  it "pauses inside a verb note, and continue finishes it" do
    wqrr_window(WQRR_CALL) do |win|
      win.notes.after_create = -> { win.notes.after_create = nil; win.hold }
      win.app.wqrr_click!("recipe-run")
      win.app.wqrr_bar[0].should eq("step 1 of 2  .  real run, paused")
      win.queued.should be_empty
      win.made.should eq(["First"])
      win.free
      win.app.wqrr_click!("recipe-continue")
      win.app.wqrr_bar[0].should start_with("done")
      win.made.should eq(["First", "Second"])
    end
  end
end
