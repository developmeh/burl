require "./spec_helper"
require "./support/app_helpers"

# Finding the recipe fences of a markdown note reads every line of it. The
# names, the completer and the caret's fence take them from one reading, kept
# until the text changes (`App#body_fences`, epic RECIPES 2).

module BurlRecipe::Fences
  class_property readings = 0

  def self.of(body : String) : Array(Fence)
    @@readings += 1
    previous_def
  end
end

class Burl::UI::App
  def fo_edit!(id : Int64, row : Int32) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
    run_script("edit-body")
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, @body_editor.line(row).size))
  end

  def fo_type!(char : Char) : Nil
    @body_editor.insert_char(char)
  end

  # What a key asks before the frame is drawn.
  def fo_asks : {Int32, Bool, {Int32, Int32}?}
    {recipe_name_places.size, recipe_step_line?(@body_editor.cursor.row), caret_fence_rows}
  end

  def fo_readings(&) : Int32
    before = BurlRecipe::Fences.readings
    yield
    BurlRecipe::Fences.readings - before
  end

  # Where the kept fences are, after a look at the file as a frame takes it.
  def fo_kept : Array(BurlRecipe::Fence)
    refresh_from_database!
    body_fences
  end

  # The same, read now from the text the window shows.
  def fo_now : Array(BurlRecipe::Fence)
    BurlRecipe::Fences.scan(@body_editor.text)
  end

  def fo_select!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
  end

  def fo_undo! : Nil
    @body_editor.undo
  end

  def fo_newline! : Nil
    @body_editor.insert_text("\n")
  end
end

private FO_STEPS = %(Recipe: Late\n  Tasks of [[Inbox]] with status "open" as late\n  Rename [[Plan]] to "{late}")

private def fo_window(body : String, format : String, row : Int32, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Inbox", "Buy stamps", format: "todotxt")
    notes.create(nil, "Plan")
    id = notes.create(nil, "Late", body, format: format).id
    db.save
    app = Burl::UI::App.new(notes, db)
    app.fo_edit!(id, row)
    yield app
  end
end

describe "how often a note is read for its recipe fences" do
  it "is once for a key, and not again while nothing changes" do
    fo_window("One line\n```recipe\n#{FO_STEPS}\n```", "markdown", 4) do |app|
      app.fo_asks.should eq({2, true, {2, 4}})
      app.fo_readings { 3.times { app.fo_asks } }.should eq 0
      app.fo_type!('x')
      app.fo_readings { 3.times { app.fo_asks } }.should eq 1
    end
  end

  it "is never for a plain note, which has none" do
    fo_window("One line\n```recipe\n#{FO_STEPS}\n```", "plain", 4) do |app|
      app.fo_readings do
        app.fo_type!('x')
        app.fo_asks.should eq({0, false, nil})
      end.should eq 0
    end
  end

  # None of these is a key typed into the text.
  describe "when the text changes in another way" do
    fence = "```recipe\n#{FO_STEPS}\n```"

    # An agent has a connection of its own. What lands through the window's
    # own, such as a merge, is shown by reading the note again.
    it "reads the fences again after a write from outside the window" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        id = notes.create(nil, "Late", "One line\n#{fence}", format: "markdown").id
        db.save
        app = Burl::UI::App.new(notes, db)
        app.fo_select!(id)
        app.fo_kept.map(&.first).should eq [3]
        other = Burl::Database.open(db.path)
        begin
          Burl::Notes.new(other.db).set_body(id, "One line\nAnother\nA third\n#{fence}")
          other.save
        ensure
          other.close
        end
        app.fo_kept.map(&.first).should eq [5]
        app.fo_kept.should eq app.fo_now
        notes.set_body(id, "One line\n#{fence}")
        db.save
        app.fo_select!(id)
        app.fo_kept.map(&.first).should eq [3]
        app.fo_kept.should eq app.fo_now
      end
    end

    it "reads them again after an undo" do
      fo_window("One line\n#{fence}", "markdown", 0) do |app|
        app.fo_kept.map(&.first).should eq [3]
        app.fo_newline!
        app.fo_kept.map(&.first).should eq [4]
        app.fo_undo!
        app.fo_kept.map(&.first).should eq [3]
        app.fo_kept.should eq app.fo_now
      end
    end

    it "has another note's own fences, or none, once that note is open" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        first = notes.create(nil, "Late", "One line\n#{fence}", format: "markdown").id
        lower = notes.create(nil, "Lower", "One line\nAnother\n#{fence}", format: "markdown").id
        none = notes.create(nil, "None", "One line", format: "markdown").id
        plain = notes.create(nil, "Plain", "One line\n#{fence}", format: "plain").id
        db.save
        app = Burl::UI::App.new(notes, db)
        { {first, [3]}, {lower, [4]}, {none, [] of Int32}, {first, [3]}, {plain, [] of Int32} }.each do |id, rows|
          app.fo_select!(id)
          app.fo_kept.map(&.first).should eq rows
        end
      end
    end
  end
end
