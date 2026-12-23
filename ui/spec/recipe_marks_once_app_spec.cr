require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# A recipe is checked once for the text and the notebook it was read with
# (epic RECIPES 2). The marks and the bar above the recipe share that answer.
# The bar used to check the whole recipe again each time it was asked, twice
# a frame: 34 of the 41 ms a frame took while scrolling 300 steps (2026-12-22).
#
# A kept answer can be old, so the first half changes each thing a check
# reads. The second half counts the checks.

# Counts every check of a recipe, whoever asks: `Recipe.lint` goes through
# `Recipe.marks` too.
module Burl::Recipe
  class_property checks_counted = 0

  def self.marks(body : String, format : String, vocabulary : Vocabulary, note_id : Int64? = nil) : Array(Issue)
    self.checks_counted += 1
    previous_def
  end
end

class Burl::UI::App
  def mo_open!(id : Int64) : Nil
    @tree.replace_items(@notes.all)
    @tree.select_item(id)
    reload_body_from_tree!
  end

  # What one drawn frame asks of a recipe note. A spec has no window to draw in.
  def mo_frame! : Nil
    refresh_recipe_lint!
    read_name_frame!
    frame_verb_runs
    2.times { recipe_run_bar_parts }
  end

  def mo_checks(&) : Int32
    before = Burl::Recipe.checks_counted
    yield
    Burl::Recipe.checks_counted - before
  end

  def mo_marks : Array(Burl::Recipe::Issue)
    mo_frame!
    @recipe_lint_all.values.flatten
  end

  def mo_bar : String
    recipe_run_bar_parts[2]
  end

  # The marks of a check made now, with nothing kept.
  def mo_fresh : Array(Burl::Recipe::Issue)
    id = @body_note_id.not_nil!
    text = @body_editor.text
    Burl::Recipe.marks(text, "recipe", Burl::Recipe::Vocabulary.of(@notes, {id, text}), id)
  end

  def mo_switch!(db : Burl::Database) : Nil
    reset_to!(Burl::Notes.new(db.db), db)
  end

  def mo_seen : {Int64, Int64}
    {@db_data_version, @db.commits}
  end

  def mo_notes : Burl::Notes
    @notes
  end

  def mo_type!(words : String) : Nil
    run_script("edit-body") unless editing_body?
    last = @body_editor.line_count - 1
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(last, @body_editor.line(last).size))
    run_script("type:#{words}")
  end

  def mo_save! : Nil
    flush_body!
  end

  # A change as the frame loop makes one: it waits when the file is locked.
  def mo_do(&) : Nil
    Burl::WriteTransaction.with_busy_timeout(0) { yield }
  rescue ex : Burl::Queued
    note_queued!(ex)
  end
end

private MO_TABLE  = "\n| Task | Date |\n|---|---|\n| x | y |"
private MO_VERB   = "Verb: Tidy up {n: note}\n  Doc: Tidies a note.\n  n: The note.\n  Archive n"
private MO_RECIPE = <<-TEXT
  Recipe: Kept
    Only if [[Old inbox]] has 1 open task
    Find table named "Filed" in [[Log]] as filed
    Rename "Diary > Day > {today}" to "Done"
    Tidy up [[Old inbox]]
    Not a step
  TEXT

private record MoWindow, app : Burl::UI::App, db : Burl::Database, path : String, recipe : Int64 do
  def id(title : String) : Int64
    db.db.query_one("SELECT id FROM notes WHERE title = ? ORDER BY id LIMIT 1", title, as: Int64)
  end

  # The marks and the bar follow `change`: each says what a check made now
  # says, and that is not what was said before.
  def follows(what : String, &) : Nil
    before = app.mo_marks
    yield
    fresh = app.mo_fresh
    fresh.should_not eq(before), "#{what}: the change moves no mark"
    app.mo_marks.sort_by { |m| {m.line, m.start} }.should eq(fresh.sort_by { |m| {m.line, m.start} }), what
    app.mo_bar.should eq(Burl::Recipe::Run.problems(fresh.count { |m| !m.info })), what
  end

  # Another process holds the write lock.
  def held(&) : Nil
    DB.open("sqlite3://#{URI.encode_path(path)}") do |other|
      other.using_connection do |lock|
        lock.exec "BEGIN IMMEDIATE"
        begin
          yield
        ensure
          lock.exec "ROLLBACK"
        end
      end
    end
  end
end

# The notebook, and the id of its recipe.
private def mo_make(path : String, day : String = "Day") : {Burl::Database, Int64}
  db = Burl::Database.create(path)
  notes = Burl::Notes.new(db.db)
  notes.create(nil, "Old inbox", "Call the school", format: "todotxt")
  notes.create(nil, "Log", "## Filed#{MO_TABLE}", format: "markdown")
  # Plain, since a check follows a markdown note's time stamp, which a move sets too.
  diary = notes.create(nil, "Diary", "", format: "plain")
  notes.create(diary.id, day, "")
  notes.create(nil, "Diary", "The second one", format: "plain")
  notes.create(nil, "Plain", "nothing", format: "plain")
  notes.create(nil, "Tidy", MO_VERB, format: "recipe")
  recipe = notes.create(nil, "Kept", MO_RECIPE, format: "recipe")
  db.save
  {db, recipe.id}
end

private def mo_window(&)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    path = File.join(dir, "n.burl")
    db, recipe = mo_make(path)
    app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
    begin
      app.mo_open!(recipe)
      yield MoWindow.new(app, db, path, recipe)
    ensure
      app.close_database!
    end
  ensure
    previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
    previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
  end
end

describe "a recipe's marks and its bar follow what a check reads" do
  it "the recipe's own text" do
    mo_window { |win| win.follows("a line typed") { win.app.mo_type!(" at all") } }
  end

  it "a verb note's text, its format, and a verb note made" do
    mo_window do |win|
      notes = win.app.mo_notes
      tidy = win.id("Tidy")
      win.follows("the verb has other words") { notes.set_body(tidy, MO_VERB.sub("Tidy up", "Tidy away")) }
      win.follows("a verb note made") { notes.create(nil, "Tidy two", MO_VERB, format: "recipe") }
      win.follows("a verb note made plain") { notes.set_format(win.id("Tidy two"), "plain") }
    end
  end

  it "a note renamed, made, and deleted" do
    mo_window do |win|
      notes = win.app.mo_notes
      win.follows("renamed") { notes.rename(win.id("Day"), "Night") }
      win.follows("made") { notes.create(win.id("Diary"), "Day", "") }
      win.follows("deleted") { notes.delete(win.id("Day")) }
    end
  end

  it "a note archived" do
    mo_window { |win| win.follows("archived") { win.app.mo_notes.set_archived(win.id("Old inbox"), true) } }
  end

  it "a heading in the note a step reads a table from" do
    mo_window { |win| win.follows("heading") { win.app.mo_notes.set_body(win.id("Log"), "## Kept#{MO_TABLE}") } }
  end

  # A path takes the first of two notes with one title.
  it "the order of two notes with one title" do
    mo_window do |win|
      notes = win.app.mo_notes
      win.follows("moved down") { notes.move(win.id("Diary"), nil, notes.next_sort_key(nil)) }
    end
  end

  it "a change another process made" do
    mo_window do |win|
      win.follows("elsewhere") do
        other = Burl::Database.open(win.path)
        begin
          Burl::Notes.new(other.db).rename(win.id("Day"), "Night")
        ensure
          other.close
        end
        win.app.spec_detect_external_change!
      end
    end
  end

  # A change that waits for the lock is in the window at once and not yet in
  # the notebook.
  it "a rename that waits for the write lock, and one more" do
    mo_window do |win|
      win.held do
        day = win.id("Day")
        win.follows("waiting") { win.app.mo_do { win.app.mo_notes.rename(day, "Night") } }
        win.app.queue_waiting?.should be_true
        win.follows("a second one") { win.app.mo_do { win.app.mo_notes.rename(day, "Day") } }
      end
    end
  end

  it "another recipe opened" do
    mo_window do |win|
      other = win.app.mo_notes.create(nil, "Other", "Recipe: Other\n  Nor is this", format: "recipe")
      win.follows("opened") { win.app.mo_open!(other.id) }
    end
  end

  it "another notebook opened" do
    mo_window do |win|
      path = win.path.sub("n.burl", "second.burl")
      mo_make(path, "Night")[0].close
      first = Burl::Database.open(win.path)
      win.app.mo_switch!(first)
      win.app.mo_open!(win.recipe)
      win.app.mo_frame!
      seen = win.app.mo_seen
      win.follows("another notebook") do
        win.app.mo_switch!(Burl::Database.open(path))
        win.app.mo_open!(win.recipe)
      end
      win.app.mo_seen.should eq(seen) # the fixture
      first.close
      win.db.close
    end
  end
end

describe "how often a recipe is checked" do
  it "is once for its first frame, and not again while nothing changes" do
    mo_window do |win|
      win.app.mo_checks { win.app.mo_frame! }.should eq 1
      win.app.mo_checks { 3.times { win.app.mo_frame! } }.should eq 0
    end
  end

  # The first save writes each link's note into it, so the text changes once.
  it "is once for a key typed, and not again when the note is saved" do
    mo_window do |win|
      win.app.mo_type!(" at all")
      win.app.mo_save!
      win.app.mo_frame!
      win.app.mo_type!(" x")
      win.app.mo_checks { 2.times { win.app.mo_frame! } }.should eq 1
      commits = win.db.commits
      win.app.mo_save!
      win.db.commits.should be > commits # the fixture: it saved
      win.app.mo_checks { win.app.mo_frame! }.should eq 0
    end
  end

  it "is not at all when a note no check reads is written" do
    mo_window do |win|
      win.app.mo_frame!
      win.app.mo_notes.set_body(win.id("Plain"), "something")
      win.app.mo_checks { win.app.mo_frame! }.should eq 0
    end
  end

  it "is once for a verb note too" do
    mo_window do |win|
      win.app.mo_open!(win.id("Tidy"))
      win.app.mo_bar.should contain("called by") # the verb note's bar
      win.app.mo_type!(" x")
      win.app.mo_checks { 3.times { win.app.mo_frame! } }.should eq 1
    end
  end
end
