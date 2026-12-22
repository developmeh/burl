require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# A run is planned from the text on screen, and acceptance is kept for the
# text in the notebook. Text typed into an accepted recipe just before the
# click must not run unaccepted, whether the click's flush saves it or a
# held lock keeps it in the window's queue (plan 2623, slice 5b).
#
# That is so while run waits for an acceptance (`Acceptance.gates_runs?`),
# which is off for now (ACCEPTOFF), so the examples of it turn it on. With it
# off, a recipe runs as it reads on screen, accepted or not.

class Burl::UI::App
  def rrsa_open!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
  end

  # An "s" typed after "First" in the recipe, not saved yet.
  def rrsa_type! : Nil
    spec_step("edit-body")
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(1, @body_editor.line(1).index!(%(First")) + 5))
    spec_step("type:s")
  end

  def rrsa_run!(action : String = "recipe-run") : Nil
    Burl::WriteTransaction.with_busy_timeout(0) { recipe_bar_act!(action) }
  end

  def rrsa_panel : RecipePanel?
    recipe_run_state.try(&.panel)
  end
end

private def rrsa_window(second : Bool = false, gated : Bool = true, &)
  Burl::Recipe::Acceptance.gates_runs = gated
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    path = File.join(dir, "n.burl")
    db = Burl::Database.create(path)
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Lists")
    more = second ? %(\n  Make markdown note "Other" under [[Lists]]) : ""
    recipe = notes.create(nil, "Weekly", %(Recipe: Weekly\n  Make markdown note "First" under [[Lists]]) + more, format: "recipe")
    Burl::Recipe::Acceptance.new(db.db, notes).accept!(recipe.id)
    db.save
    app = Burl::UI::App.new(notes, db)
    begin
      app.rrsa_open!(recipe.id)
      made = -> { db.db.query_all("SELECT title FROM notes WHERE title IN ('First', 'Firsts', 'Other')", as: String) }
      yield app, path, made
    ensure
      app.close_database!
    end
  ensure
    Burl::Recipe::Acceptance.gates_runs = false
    previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
    previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
  end
end

describe "a run of a recipe typed into since it was accepted (plan 2623, 5b)" do
  it "runs the accepted recipe as it stands" do
    rrsa_window do |app, _path, made|
      app.rrsa_run!
      made.call.should eq(["First"])
    end
  end

  # Predicted: "Firsts" is made, from the text on screen, and nothing asks
  # to read and accept.
  it "runs what is on screen, never accepted, while run waits for no acceptance" do
    rrsa_window(gated: false) do |app, _path, made|
      app.rrsa_type!
      app.rrsa_run!
      made.call.should eq(["Firsts"])
      app.rrsa_panel.should eq(Burl::UI::App::RecipePanel::Steps)
    end
  end

  # Predicted: before the fix the acceptance is read before the flush, and
  # "Firsts" is made.
  it "opens read and accept, and runs nothing, when the typing is not saved yet" do
    rrsa_window do |app, _path, made|
      app.rrsa_type!
      app.rrsa_run!
      made.call.should be_empty
      app.rrsa_panel.should eq(Burl::UI::App::RecipePanel::Accept)
    end
  end

  {"step through" => "recipe-step", "step into" => "recipe-step-into"}.each do |name, action|
    it "does the same by #{name}" do
      rrsa_window do |app, _path, made|
        app.rrsa_type!
        app.rrsa_run!(action)
        made.call.should be_empty
        app.rrsa_panel.should eq(Burl::UI::App::RecipePanel::Accept)
      end
    end
  end

  # Predicted: a paused run goes on from the text it was planned from, so
  # typing into it stops it there, as it did.
  it "does not go on with a paused run once typed into" do
    rrsa_window(second: true) do |app, _path, made|
      app.rrsa_run!("recipe-step")
      made.call.should eq(["First"])
      app.rrsa_type!
      app.rrsa_run!("recipe-run")
      made.call.should eq(["First"])
    end
  end

  it "does the same when the lock keeps the typing in the window's queue" do
    rrsa_window do |app, path, made|
      DB.open("sqlite3://#{URI.encode_path(path)}") do |other|
        other.using_connection do |lock|
          lock.exec "BEGIN IMMEDIATE"
          app.rrsa_type!
          app.rrsa_run!
          lock.exec "ROLLBACK"
        end
      end
      app.rrsa_panel.should eq(Burl::UI::App::RecipePanel::Accept)
      made.call.should be_empty
    end
  end
end
