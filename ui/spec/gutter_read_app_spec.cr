require "./spec_helper"
require "./support/app_helpers"

# BUG GUTTERREAD (plan 430; f76f2c00): the gutter asks each row of every
# note for its run mark, and asking read the whole note as a recipe after
# each keystroke, and hashed it for each row, in notes that are no recipe.
#
# The counts are the instrument: `Parser.note`, which reads a text as a
# recipe, and `#recipe_memo_key`, which joins and hashes the open note,
# are wrapped so each call is counted. The recipe examples are the twins
# that show both counters move. Each `gr_` helper is this file's own.
module BurlRecipe::Parser
  class_property gr_reads = 0

  def self.note(text : String) : NoteModule
    self.gr_reads += 1
    previous_def
  end
end

class Burl::UI::App
  getter gr_keys = 0

  private def recipe_memo_key(id : Int64) : String
    @gr_keys += 1
    previous_def
  end

  def gr_load!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  def gr_type!(text : String) : Nil
    @body_editor = RaylibWidgets::TextEditor.new(text)
  end

  # The marks of one frame: every row asks, as the draw loop does.
  def gr_marks(rows : Range(Int32, Int32) = 1..@body_editor.line_count) : Array(String?)
    rows.map { |line| recipe_run_mark_name(line) }
  end
end

private GR_VERB = "Verb: Archive both {a: note} and {b: note}\n  Doc: Archives two notes.\n  a: The first.\n  b: The second.\n  Archive a\n  Archive b"

# The app on a note of `body`, with the verb note a recipe here calls.
private def gr_app(db : Burl::Database, notes : Burl::Notes, body : String, format : String) : {Burl::UI::App, Burl::Note}
  note = notes.create(nil, "Tidy", body, format: format)
  notes.create(nil, "Archive both", GR_VERB, format: "recipe")
  {"X", "Y"}.each { |title| notes.create(nil, title) }
  db.save
  app = Burl::UI::App.new(notes, db)
  app.gr_load!(note.id)
  {app, note}
end

# Accepts the recipe `note`, then edits the verb note it calls.
private def gr_change_verb!(db : Burl::Database, notes : Burl::Notes, note : Burl::Note) : Nil
  Burl::Recipe::Acceptance.new(db.db, notes).accept!(note.id)
  verb = notes.all.find! { |n| n.title == "Archive both" }
  notes.set_body(verb.id, GR_VERB + "\n  # tidier")
end

private def gr_reads(&) : Int32
  before = BurlRecipe::Parser.gr_reads
  yield
  BurlRecipe::Parser.gr_reads - before
end

describe "the run marks of a note's rows" do
  # Predicted: no read and no hash, at the first frame and after each of
  # three keystrokes.
  {"markdown", "todotxt"}.each do |format|
    it "read nothing in a long #{format} note being typed in" do
      with_test_db do |db|
        body = Array.new(300) { |i| "Line #{i}." }.join('\n')
        app, _ = gr_app(db, Burl::Notes.new(db.db), body, format)
        app.run_script("edit-body")
        keys = app.gr_keys
        reads = gr_reads do
          app.gr_marks.compact.should be_empty
          {"a", "ab", "abc"}.each do |typed|
            app.gr_type!("#{body}#{typed}")
            app.gr_marks.compact.should be_empty
          end
        end
        reads.should eq 0
        (app.gr_keys - keys).should eq 0
      end
    end
  end

  # Predicted: the first row reads the recipe, and neither the other rows
  # nor the next frame read it again. Its verb note changed, and nothing
  # schedules it, so that is not looked for: it would read every note.
  it "read a recipe once, not once a row" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      body = "Recipe: Tidy\n  Archive both [[X]] and [[Y]]" + "\n  # A comment." * 50
      app, note = gr_app(db, notes, body, "recipe")
      gr_change_verb!(db, notes, note)
      app.recipe_run_bar?.should be_true
      gr_reads { app.gr_marks(1..1) }.should eq 1
      gr_reads { 2.times { app.gr_marks.compact.should be_empty } }.should eq 0
      app.gr_keys.should be > 0
    end
  end

  # Predicted: a scheduled recipe's changed verb is still marked, on the
  # line that calls it and no other.
  it "still mark the call of a changed verb note in a scheduled recipe" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, note = gr_app(db, notes, "Recipe: Tidy\n  Schedule: every day at 07:00\n  Archive both [[X]] and [[Y]]", "recipe")
      gr_change_verb!(db, notes, note)
      app.gr_marks.should eq [nil, nil, "changed"]
    end
  end
end

describe "whether an acceptance counts" do
  # Predicted: no, and unread, though the text would be a scheduled recipe
  # in a recipe note.
  it "is no, with nothing read, for a note that has no RUN bar" do
    with_test_db do |db|
      app, _ = gr_app(db, Burl::Notes.new(db.db), "Recipe: Tidy\n  Schedule: every day at 07:00", "markdown")
      keys = app.gr_keys
      gr_reads { app.recipe_acceptance_counts?.should be_false }.should eq 0
      (app.gr_keys - keys).should eq 0
    end
  end
end
