require "./spec_helper"
require "../src/burl_ui/*"

# Fork a note (plan 412, F1), driven the way a person does it: the
# context menu's *Fork...*, the boxes, then Fork or Cancel. The frames
# are fork-dialog and fork-written on REVIEW 924.

class Burl::UI::App
  def fork_spec_step(step : String) : Nil
    run_script(step)
  end

  def fork_spec_mode : Mode
    @mode
  end

  def fork_spec_title : String
    browse_title
  end

  def fork_spec_count : Int32
    @fork_selection.try(&.count) || -1
  end

  def fork_spec_named : String
    fork_named_notes(10_000)
  end

  def fork_spec_box!(index : Int32, on : Bool) : Nil
    set_fork_box!(index, on)
  end

  def fork_spec_counts : Array(String)
    (0...FORK_BOX_LABELS.size).map { |i| fork_row_count(i) }
  end

  def fork_spec_hint : String
    browse_hint
  end
end

private def with_fork_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    db = Burl::Database.create(File.join(dir, "book.burl"))
    begin
      notes = Burl::Notes.new(db.db)
      plan = notes.create(nil, "Plan", "see [[Roadmap]]")
      notes.create(plan.id, "Plan child", "a line")
      notes.create(nil, "Roadmap", "the order")
      notes.create(nil, "Handoffs", "see [[Plan]]")
      db.save
      app = Burl::UI::App.new(notes, db)
      yield app, db, dir
    ensure
      db.close
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "Fork... on a note (plan 412, F1)" do
  it "opens the dialog on the selected note with the boxes as drawn" do
    with_fork_app do |app, _, _|
      app.fork_spec_step("fork")
      app.fork_spec_mode.should eq(Burl::UI::App::Mode::FileBrowser)
      app.fork_spec_title.should eq(%(Fork "Plan"))
      app.fork_spec_counts.should eq(["1 note", "1 note", "1 note", "1 note", "none"])
      app.fork_spec_count.should eq(3)
      app.fork_spec_named.should eq("Plan, its child, Roadmap")
      app.fork_spec_hint.should eq(Burl::UI::App::FORK_IMPORT_HINT)
    end
  end

  # Predicted: names too long for the row are cut to its width, with no space
  # before the dots. No window is open here, so the example gives the widths:
  # a character is one wide.
  it "cuts the named notes to the row they are on" do
    named = "Plan, its child, Roadmap"
    {24 => named, 23 => "Plan, its child, Roa...", 20 => "Plan, its child,...", 10 => "Plan, i...", 9 => "Plan,...", 2 => "P..."}.each do |width, shown|
      Burl::UI::App.fit_line(named, width, &.size).should eq(shown)
    end
  end

  it "changes the count and the named notes when a box changes, before anything is written" do
    with_fork_app do |app, db, dir|
      app.fork_spec_step("fork")
      app.fork_spec_box!(2, false)
      app.fork_spec_count.should eq(2)
      app.fork_spec_named.should eq("Plan, its child")
      app.fork_spec_box!(3, true)
      app.fork_spec_named.should eq("Plan, its child, Handoffs")
      Dir.children(dir).count(&.ends_with?(".burl")).should eq(1)
      db.db.scalar("SELECT count(*) FROM published_copies").should eq(0)
    end
  end

  it "writes nothing on Cancel" do
    with_fork_app do |app, db, dir|
      app.fork_spec_step("fork")
      app.fork_spec_step("escape")
      app.fork_spec_mode.should eq(Burl::UI::App::Mode::Tree)
      Dir.children(dir).count(&.ends_with?(".burl")).should eq(1)
      db.db.scalar("SELECT count(*) FROM published_copies").should eq(0)
    end
  end

  it "writes the fork on Fork, stays on home, and says so in the footer" do
    with_fork_app do |app, db, dir|
      app.fork_spec_step("fork")
      app.fork_spec_step("browse-confirm")
      app.fork_spec_mode.should eq(Burl::UI::App::Mode::Tree)
      path = File.join(dir, "plan.burl")
      File.exists?(path).should be_true
      app.footer_file_details.should start_with("wrote plan.burl - 3 notes - ")
      app.footer_save_state.should eq("forked plan.burl")
      db.path.should eq(File.join(dir, "book.burl"))
      db.db.scalar("SELECT count(*) FROM published_copies WHERE is_copy = 0").should eq(1)
    end
  end
end

describe "Fork... when home's guidance cannot be read whole (Paul, F1 review item 2)" do
  it "says why on the hint line, and Fork writes nothing until the box is unticked" do
    with_fork_app do |app, db, dir|
      notes = Burl::Notes.new(db.db)
      plan = notes.all.find! { |n| n.title == "Plan" }
      # Guidance this machine has not accepted: the cascade is blocked.
      Burl::Guidance.new(db.db).set(plan.id, ["never push"])
      app.fork_spec_step("fork")
      app.fork_spec_counts.last.should eq("blocked")
      app.fork_spec_hint.should eq(%(Guidance blocked: this machine has not accepted "Plan"'s guidance.))
      app.fork_spec_step("browse-confirm")
      app.fork_spec_mode.should eq(Burl::UI::App::Mode::FileBrowser)
      File.exists?(File.join(dir, "plan.burl")).should be_false
      app.fork_spec_box!(4, false)
      app.fork_spec_hint.should eq(Burl::UI::App::FORK_IMPORT_HINT)
      app.fork_spec_step("browse-confirm")
      File.exists?(File.join(dir, "plan.burl")).should be_true
    end
  end
end
