require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# REVIEW 3101, frame au-06: the window asks once before a run by hand of a
# recipe this computer has not accepted as it reads. The accept panel opens
# as the question, and its accept starts what was pressed. A person's own
# typing never brings the question. Every `rfr_` name is this file's own.
class Burl::UI::App
  def rfr_open!(id : Int64) : Nil
    reload_from_disk!
    @tree.select_item(id)
    reload_body_from_tree!
  end

  def rfr_act!(action : String) : Nil
    Burl::WriteTransaction.with_busy_timeout(0) { recipe_bar_act!(action) }
  end

  def rfr_panel : RecipePanel?
    recipe_run_state.try(&.panel)
  end

  # The bar: its label, its buttons' words, and its right side.
  def rfr_bar : {String, Array(String), String}
    label, buttons, right = recipe_run_bar_parts
    {label, buttons.map(&.[0]), right}
  end

  def rfr_head : Array(String)
    recipe_accept_head_lines.map(&.[1])
  end

  # The end of the panel has been on screen, as after a scroll to it.
  def rfr_read_to_end! : Nil
    recipe_accept_note_end!
  end

  # Characters typed at the end of line `row`, as a person types them, not
  # saved yet.
  def rfr_type!(row : Int32, text : String) : Nil
    @mode = Mode::EditBody
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, @body_editor.line(row).size))
    text.each_char { |ch| typed_char!(ch) }
  end

  # `text` typed right after the first `after` of line `row`, not saved yet.
  def rfr_type_after!(row : Int32, after : String, text : String) : Nil
    @mode = Mode::EditBody
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, @body_editor.line(row).index!(after) + after.size))
    text.each_char { |ch| typed_char!(ch) }
  end

  # A whole text typed into the open note, as a person types it.
  def rfr_type_all!(text : String) : Nil
    @mode = Mode::EditBody
    text.each_char { |ch| ch == '\n' ? as_typed { insert_newline! } : typed_char!(ch) }
  end

  # A window so low that the panel cannot show all of its lines at once.
  def rfr_low_window! : Nil
    @window_w = 1280
    @window_h = 140
    apply_pane_row!(@splitter.position)
  end

  def rfr_status : String?
    @link_status
  end

  def rfr_paused? : Bool
    recipe_run_state.try(&.run.try(&.status.paused?)) || false
  end
end

private RFR_ONE  = %(Recipe: Weekly\n  Make markdown note "First" under [[Lists]])
private RFR_TWO  = %(Recipe: Weekly\n  Make markdown note "First" under [[Lists]]\n  Make markdown note "Other" under [[Lists]])
private RFR_VERB = "Verb: File {n: note}\n  Doc: Files.\n  n: The note.\n  Archive n"
private RFR_CALL = "Recipe: Call\n  File [[Old]]"
private RFR_LOG  = "## Costs\n\n| A |\n|---|\n| 1 |\n\n## Log\n\nText"

private record RfrCase, app : Burl::UI::App, notes : Burl::Notes, db : Burl::Database do
  def acceptance : Burl::Recipe::Acceptance
    Burl::Recipe::Acceptance.new(db.db, notes)
  end

  def titles : Array(String)
    db.db.query_all("SELECT title FROM notes WHERE title IN ('First', 'Firsts', 'Other') ORDER BY title", as: String)
  end

  def archived?(note : Burl::Note) : Bool
    notes.find(note.id).try(&.archived?) || false
  end
end

private def rfr_window(&)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  state = ENV["XDG_STATE_HOME"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    ENV["XDG_STATE_HOME"] = File.join(dir, "state")
    db = Burl::Database.create(File.join(dir, "n.burl"))
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Lists")
    db.save
    app = Burl::UI::App.new(notes, db)
    begin
      yield RfrCase.new(app, notes, db)
    ensure
      app.close_database!
    end
  ensure
    previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
    previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
    state ? (ENV["XDG_STATE_HOME"] = state) : ENV.delete("XDG_STATE_HOME")
  end
end

describe "REVIEW 3101: the question before a first run by hand" do
  it "asks before a run of a recipe never accepted here, and its accept runs it" do
    rfr_window do |c|
      recipe = c.notes.create(nil, "Weekly", RFR_TWO, format: "recipe")
      c.app.rfr_open!(recipe.id)
      c.app.rfr_act!("recipe-run")
      c.titles.should be_empty
      c.app.rfr_panel.should eq(Burl::UI::App::RecipePanel::Accept)
      c.app.rfr_read_to_end!
      c.app.rfr_bar[0].should eq("first run here")
      c.app.rfr_bar[1].should eq(["accept and run", "close"])
      c.app.rfr_head.should eq(["burl asks this once for each recipe on this computer.",
                                "What you type or paste here later does not ask again.",
                                "A change by somebody else, or by an assistant, does."])
      c.acceptance.accepted?(recipe.id).should be_false
      c.app.rfr_act!("recipe-accept-confirm")
      c.acceptance.accepted?(recipe.id).should be_true
      c.titles.should eq(["First", "Other"])
    end
  end

  it "says accept and step through after a press on step through, and then steps once" do
    rfr_window do |c|
      recipe = c.notes.create(nil, "Weekly", RFR_TWO, format: "recipe")
      c.app.rfr_open!(recipe.id)
      c.app.rfr_act!("recipe-step")
      c.app.rfr_read_to_end!
      c.app.rfr_bar[1].should eq(["accept and step through", "close"])
      c.app.rfr_act!("recipe-accept-confirm")
      c.acceptance.accepted?(recipe.id).should be_true
      c.titles.should eq(["First"])
      c.app.rfr_paused?.should be_true
    end
  end

  it "does not ask a second time, and close accepts and runs nothing" do
    rfr_window do |c|
      recipe = c.notes.create(nil, "Weekly", RFR_TWO, format: "recipe")
      c.app.rfr_open!(recipe.id)
      c.app.rfr_act!("recipe-run")
      c.app.rfr_act!("recipe-close")
      c.acceptance.accepted?(recipe.id).should be_false
      c.titles.should be_empty
      c.acceptance.accept!(recipe.id).should be_true
      c.app.rfr_open!(recipe.id)
      c.app.rfr_act!("recipe-run")
      c.titles.should eq(["First", "Other"])
      c.app.rfr_panel.should_not eq(Burl::UI::App::RecipePanel::Accept)
    end
  end

  it "says what changed, not first run, for a recipe accepted here that another writer changed" do
    rfr_window do |c|
      recipe = c.notes.create(nil, "Weekly", RFR_TWO, format: "recipe")
      c.acceptance.accept!(recipe.id).should be_true
      c.notes.set_body(recipe.id, RFR_TWO.sub("Other", "Firsts"))
      c.app.rfr_open!(recipe.id)
      c.app.rfr_act!("recipe-run")
      c.titles.should be_empty
      c.app.rfr_read_to_end!
      c.app.rfr_bar[0].should eq("changed since you accepted it")
      c.app.rfr_bar[1].should eq(["accept and run", "close"])
      c.app.rfr_head.should eq(["This recipe, or a verb note it uses, is not as you accepted it here.",
                                "Read it to the end before it runs."])
    end
  end

  it "accepts and runs nothing at the question's accept until the end of the panel has been on screen" do
    rfr_window do |c|
      recipe = c.notes.create(nil, "Weekly", RFR_TWO, format: "recipe")
      c.app.rfr_low_window!
      c.app.rfr_open!(recipe.id)
      c.app.rfr_act!("recipe-run")
      c.app.rfr_bar[2].should eq("read to the end to accept")
      c.app.rfr_act!("recipe-accept-confirm")
      c.acceptance.accepted?(recipe.id).should be_false
      c.titles.should be_empty
      c.app.rfr_panel.should eq(Burl::UI::App::RecipePanel::Accept)
      10.times { c.app.rfr_act!("recipe-accept-page-down") }
      c.app.rfr_bar[2].should eq("this recipe")
      c.app.rfr_act!("recipe-accept-confirm")
      c.acceptance.accepted?(recipe.id).should be_true
      c.titles.should eq(["First", "Other"])
    end
  end

  it "accepts and runs nothing at the question's accept when the recipe was rewritten after its end was on screen" do
    rfr_window do |c|
      recipe = c.notes.create(nil, "Weekly", RFR_TWO, format: "recipe")
      c.app.rfr_open!(recipe.id)
      c.app.rfr_act!("recipe-run")
      c.app.rfr_read_to_end!
      c.notes.set_body(recipe.id, RFR_TWO.sub("Other", "Firsts"))
      c.app.rfr_act!("recipe-accept-confirm")
      c.acceptance.accepted?(recipe.id).should be_false
      c.titles.should be_empty
    end
  end

  it "says it was the recipe that changed when its own text was rewritten after it was read" do
    rfr_window do |c|
      recipe = c.notes.create(nil, "Weekly", RFR_TWO, format: "recipe")
      c.app.rfr_open!(recipe.id)
      c.app.rfr_act!("recipe-run")
      c.app.rfr_read_to_end!
      c.notes.set_body(recipe.id, RFR_TWO.sub("Other", "Firsts"))
      c.app.rfr_act!("recipe-accept-confirm")
      c.acceptance.accepted?(recipe.id).should be_false
      c.app.rfr_status.should eq("This recipe changed after you read it: read it again, then accept.")
    end
  end

  it "accepts nothing while another program writes the notebook, keeps the question, and takes the press again once it is done" do
    rfr_window do |c|
      recipe = c.notes.create(nil, "Weekly", RFR_TWO, format: "recipe")
      c.app.rfr_open!(recipe.id)
      c.app.rfr_act!("recipe-run")
      c.app.rfr_read_to_end!
      DB.open("sqlite3://#{URI.encode_path(c.db.path)}") do |other|
        other.using_connection do |lock|
          lock.exec "BEGIN IMMEDIATE"
          begin
            c.app.rfr_act!("recipe-accept-confirm")
          ensure
            lock.exec "ROLLBACK"
          end
        end
      end
      c.acceptance.accepted?(recipe.id).should be_false
      c.titles.should be_empty
      c.app.rfr_panel.should eq(Burl::UI::App::RecipePanel::Accept)
      c.app.rfr_bar[1].should eq(["accept and run", "close"])
      c.app.rfr_act!("recipe-accept-confirm")
      c.acceptance.accepted?(recipe.id).should be_true
      c.titles.should eq(["First", "Other"])
    end
  end

  it "keeps read and accept's own bar and words when read and accept opens the panel" do
    rfr_window do |c|
      c.notes.create(nil, "Old")
      c.notes.create(nil, "File", RFR_VERB, format: "recipe")
      recipe = c.notes.create(nil, "Call", RFR_CALL, format: "recipe")
      c.app.rfr_open!(recipe.id)
      c.app.rfr_act!("recipe-accept")
      c.app.rfr_panel.should eq(Burl::UI::App::RecipePanel::Accept)
      c.app.rfr_bar[0].should eq("read and accept")
      c.app.rfr_bar[1].should eq(["accept", "close"])
      c.app.rfr_head.size.should eq(1)
    end
  end

  # A person's own typing is saved before the question is decided, and that
  # save accepts it.
  # The press saves what was typed before burl looks for an accept.
  it "asks nothing when a new recipe is typed and run at once" do
    rfr_window do |c|
      recipe = c.notes.create(nil, "Weekly", "", format: "recipe")
      c.app.rfr_open!(recipe.id)
      c.app.rfr_type_all!(RFR_ONE)
      c.app.rfr_act!("recipe-run")
      c.notes.find(recipe.id).not_nil!.body.should start_with(%(Recipe: Weekly\n  Make markdown note "First" under)) # the fixture: it reads as typed
      c.app.rfr_panel.should_not eq(Burl::UI::App::RecipePanel::Accept)
      c.titles.should eq(["First"])
      c.acceptance.accepted?(recipe.id).should be_true
    end
  end

  it "asks nothing when an accepted recipe was typed into just before the press" do
    rfr_window do |c|
      recipe = c.notes.create(nil, "Weekly", RFR_TWO, format: "recipe")
      c.acceptance.accept!(recipe.id).should be_true
      c.app.rfr_open!(recipe.id)
      c.app.rfr_type_after!(1, %(First), "s")
      c.app.rfr_act!("recipe-run")
      c.app.rfr_panel.should_not eq(Burl::UI::App::RecipePanel::Accept)
      c.titles.should eq(["Firsts", "Other"])
      c.acceptance.accepted?(recipe.id).should be_true
    end
  end

  it "asks nothing when a verb note the recipe uses was typed into just before" do
    rfr_window do |c|
      old = c.notes.create(nil, "Old")
      verb = c.notes.create(nil, "File", RFR_VERB, format: "recipe")
      recipe = c.notes.create(nil, "Call", RFR_CALL, format: "recipe")
      c.acceptance.accept!(recipe.id).should be_true
      c.app.rfr_open!(verb.id)
      c.app.rfr_type!(1, " Now.")
      c.app.navigate_to!(recipe.id)
      c.notes.find(verb.id).try(&.body.includes?("Files. Now.")).should be_true
      c.acceptance.accepted?(recipe.id).should be_true
      c.app.rfr_act!("recipe-run")
      c.app.rfr_panel.should_not eq(Burl::UI::App::RecipePanel::Accept)
      c.archived?(old).should be_true
    end
  end

  it "asks when a verb note the recipe uses was changed by a write that was not typed here" do
    rfr_window do |c|
      old = c.notes.create(nil, "Old")
      verb = c.notes.create(nil, "File", RFR_VERB, format: "recipe")
      recipe = c.notes.create(nil, "Call", RFR_CALL, format: "recipe")
      c.acceptance.accept!(recipe.id).should be_true
      c.notes.set_body(verb.id, RFR_VERB.sub("Files.", "Theirs."))
      c.app.rfr_open!(recipe.id)
      c.app.rfr_act!("recipe-run")
      c.app.rfr_panel.should eq(Burl::UI::App::RecipePanel::Accept)
      c.app.rfr_bar[0].should eq("changed since you accepted it")
      c.archived?(old).should be_false
    end
  end

  # The accept is kept when burl writes a renamed heading into a step
  # (`Acceptance#carrying`), so the rename brings no question.
  it "asks nothing after the heading of a table the recipe reads is renamed" do
    rfr_window do |c|
      plan = c.notes.create(nil, "Plan", RFR_LOG, format: "markdown")
      body = %(Recipe: Calls\n  Find table named "Costs" in [[Plan]] as got\n  Make markdown note "First" under [[Lists]])
      body = Burl::Recipe::TableRefs.bind(c.notes, body) || body
      body = Burl::Recipe::PlaceRefs.bind(c.notes, body) || body
      recipe = c.notes.create(nil, "Calls", body, format: "recipe")
      c.acceptance.accept!(recipe.id).should be_true
      lines = c.notes.blocks.of(plan.id).map { |block| {block.stable_id.as(String?), block.text == "## Costs" ? "## Spend" : block.text} }
      c.notes.set_body_lines(plan.id, lines)
      c.notes.find(recipe.id).try(&.body.includes?("Spend")).should be_true
      c.app.rfr_open!(recipe.id)
      c.app.rfr_act!("recipe-run")
      c.app.rfr_panel.should_not eq(Burl::UI::App::RecipePanel::Accept)
      c.titles.should eq(["First"])
    end
  end

  # Every action of the window that starts or goes on with a run.
  it "starts nothing for a recipe that is not accepted, by any action that runs one" do
    %w[recipe-run recipe-step recipe-step-into recipe-step-out recipe-continue recipe-go-on].each do |action|
      rfr_window do |c|
        recipe = c.notes.create(nil, "Weekly", RFR_TWO, format: "recipe")
        c.app.rfr_open!(recipe.id)
        c.app.rfr_act!(action)
        c.titles.should be_empty
        c.acceptance.accepted?(recipe.id).should be_false
      end
    end
  end
end
