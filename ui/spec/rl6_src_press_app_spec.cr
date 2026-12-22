require "./spec_helper"
require "./support/app_helpers"

# Plan 430, RL8 unit 6 (plan 2763 item 6, Paul 2026-12-20: "I think the
# buttons should be clickable and they should just force it out of src
# once I click any"; REVIEW 2786 Q2, Paul 2026-12-21: "Leave src, and open
# read and accept, the step that lets it run"). A press on a run bar
# button goes through `#recipe_bar_act!`, the one call a click on the bar
# makes; the scenarios rl6-src-02 and rl6-src-03 press the real pixels.
# Each `rs_` helper is this file's own: every ui spec compiles into one
# binary.
class Burl::UI::App
  def rs_load!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
  end

  def rs_window! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  def rs_mode : Mode
    @mode
  end

  def rs_panel : RecipePanel?
    recipe_run_state.try(&.panel)
  end

  def rs_status : String?
    @link_status
  end

  def rs_text : String
    @body_editor.text
  end

  def rs_accepted? : Bool
    recipe_accepted?
  end

  def rs_accept_lines : Array(String)
    recipe_accept_lines_now.map(&.[1])
  end

  def rs_accept_right : String
    recipe_accept_bar[2]
  end

  def rs_day(offset : Int32) : String
    (recipe_run_day + offset.days).to_s("%Y-%m-%d")
  end

  def rs_preview_lines : Array({Int32, String})
    recipe_preview_lines(recipe_run_state.not_nil!).map { |indent, text, _| {indent, text} }
  end
end

# Run and step through wait for an acceptance only while this is on
# (ACCEPTOFF); the examples of the gate itself turn it on for themselves.
private def rs_gated(&) : Nil
  Burl::Recipe::Acceptance.gates_runs = true
  yield
ensure
  Burl::Recipe::Acceptance.gates_runs = false
end

private RS_VERB = "Verb: Archive both {a: note} and {b: note}\n  Doc: Archives two notes.\n  a: The first.\n  b: The second.\n  Archive a\n  Archive b"

# The app on a recipe, its body loaded. With `verb`, the recipe calls a
# verb note on line 2; without, it reaches none.
private def rs_app(db : Burl::Database, notes : Burl::Notes, verb : Bool, extra = "") : Burl::UI::App
  body = (verb ? "Recipe: Tidy\n  Archive both [[X]] and [[Y]]\n  Rename [[Z]] to \"Z2\"" : "Recipe: Tidy\n  Rename [[Z]] to \"Z2\"") + extra
  recipe = notes.create(nil, "Tidy", body, format: "recipe")
  notes.create(nil, "Archive both", RS_VERB, format: "recipe") if verb
  notes.create(nil, "X")
  notes.create(nil, "Y")
  notes.create(nil, "Z")
  db.save
  app = Burl::UI::App.new(notes, db)
  app.rs_window!
  app.rs_load!(recipe.id)
  app
end

describe "RL8 unit 6: the run bar pressed in src (plan 2763 item 6, REVIEW 2786 Q2)" do
  # Predicted: preview pressed in src leaves src, as Esc does, keeping the
  # text as typed, then opens the preview.
  it "leaves src, keeping the text as typed, then does what the button says" do
    with_test_db do |db|
      app = rs_app(db, Burl::Notes.new(db.db), verb: true)
      app.run_script("edit-body")
      app.rs_mode.should eq Burl::UI::App::Mode::EditBody
      app.run_script("type:x")
      typed = app.rs_text
      app.recipe_bar_act!("recipe-preview")
      app.rs_mode.should eq Burl::UI::App::Mode::Tree
      app.rs_text.should eq typed
    end
  end

  # Predicted: a run bar press in nav acts as before, and stays in nav.
  it "acts in nav as before" do
    with_test_db do |db|
      app = rs_app(db, Burl::Notes.new(db.db), verb: true)
      app.recipe_bar_act!("recipe-preview")
      app.rs_mode.should eq Burl::UI::App::Mode::Tree
      app.rs_panel.should eq Burl::UI::App::RecipePanel::Preview
    end
  end

  # Predicted: run pressed in src on a recipe not accepted leaves src and
  # opens read and accept; nothing is accepted, and the footer does not
  # carry the old refusal.
  it "opens read and accept for a dimmed run pressed in src" do
    with_test_db do |db|
      app = rs_app(db, Burl::Notes.new(db.db), verb: true)
      app.run_script("edit-body")
      rs_gated { app.recipe_bar_act!("recipe-run") }
      app.rs_mode.should eq Burl::UI::App::Mode::Tree
      app.rs_panel.should eq Burl::UI::App::RecipePanel::Accept
      app.rs_accepted?.should be_false
      (app.rs_status || "").should_not contain "Not accepted on this machine"
    end
  end

  # Predicted (burl-coordinator, 2026-12-21, ruling 3 (a)): with no verb
  # note reached, a dimmed step through still opens the panel rather than
  # accepting at once; the panel says none are reached and names only the
  # recipe; accept then accepts.
  it "opens read and accept for a recipe that reaches no verb note, and only accept accepts" do
    with_test_db do |db|
      app = rs_app(db, Burl::Notes.new(db.db), verb: false)
      rs_gated { app.recipe_bar_act!("recipe-step") }
      app.rs_panel.should eq Burl::UI::App::RecipePanel::Accept
      app.rs_accepted?.should be_false
      app.rs_accept_lines.should contain "VERB NOTES IT REACHES   none"
      app.rs_accept_right.should eq "this recipe"
      app.recipe_accept_confirm!
      app.rs_accepted?.should be_true
    end
  end

  # Predicted: read and accept pressed itself still accepts at once when
  # nothing is reached, as before: only a dimmed run or step through is
  # changed.
  it "keeps read and accept's own press as it was" do
    with_test_db do |db|
      app = rs_app(db, Burl::Notes.new(db.db), verb: false)
      app.recipe_bar_act!("recipe-accept")
      app.rs_accepted?.should be_true
    end
  end

  # Predicted: a press while the recipe has problems leaves src and keeps
  # today's footer line; no panel opens.
  it "leaves src and keeps the footer line for a recipe with problems" do
    with_test_db do |db|
      app = rs_app(db, Burl::Notes.new(db.db), verb: true, extra: "\n  Frobnicate [[Z]]")
      app.run_script("edit-body")
      app.recipe_bar_act!("recipe-run")
      app.rs_mode.should eq Burl::UI::App::Mode::Tree
      app.rs_status.should eq "1 problem: nothing runs until they are fixed."
      app.rs_panel.should_not eq Burl::UI::App::RecipePanel::Accept
    end
  end
end

describe "RL8 unit 6: the preview shows a matching query as it runs (REVIEW 2786 Q3, frame rl6-match-01)" do
  # Predicted: under the Tasks of step whose query held tomorrow, one line
  # gives the query with the date in place, above what it gives; the first
  # line names tomorrow's date, as a step uses it. A step whose query held
  # no date word gets no such line.
  it "gives the query with its dates, and tomorrow's date when a step uses it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Inbox", format: "todotxt", body: "Buy stamps +home\nRead a book +fun")
      recipe = notes.create(nil, "Plan", "Recipe: Plan\n  Tasks of [[Inbox]] matching \"+home due:tomorrow\" as a\n" \
                                         "  Tasks of [[Inbox]] matching \"+fun\" as b", format: "recipe")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.rs_window!
      app.rs_load!(recipe.id)
      app.recipe_bar_act!("recipe-preview")
      lines = app.rs_preview_lines
      lines[0][1].should end_with "tomorrow = #{app.rs_day(1)}."
      at = lines.index!(&.[1].== "line 2   Tasks of")
      lines[at + 1].should eq({1, %(matching "+home due:#{app.rs_day(1)}")})
      lines[at + 2][1].should start_with "gives"
      b = lines.index!(&.[1].== "line 3   Tasks of")
      lines[b + 1][1].should start_with "gives"
    end
  end

  # Predicted: a recipe that never writes tomorrow keeps today's first line.
  it "keeps the first line as it was when no step uses tomorrow" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Inbox", format: "todotxt", body: "Buy stamps +home")
      recipe = notes.create(nil, "Plan", "Recipe: Plan\n  Tasks of [[Inbox]] matching \"+home due:today\" as a", format: "recipe")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.rs_window!
      app.rs_load!(recipe.id)
      app.recipe_bar_act!("recipe-preview")
      app.rs_preview_lines[0][1].should end_with "yesterday = #{app.rs_day(-1)}."
    end
  end
end
