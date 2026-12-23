require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Epic RECIPES 2, slice 3 (note 2892): the ids a step's place remembers go into
# the buffer and the file by one save, and nobody sees them. Every `pi_` helper
# is this file's own: every ui spec compiles into one binary.
class Burl::UI::App
  def pi_open!(id : Int64) : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
    @tree.replace_items(@notes.all)
    @tree.select_item(id)
    sync_body_to_selection!
    run_script("edit-body")
  end

  # `text` typed at column `col` of row `row`, as keys would.
  def pi_type!(row : Int32, col : Int32, text : String) : Nil
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, col))
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  def pi_undo! : Nil
    run_script("editor-undo")
    @body_autosaver.edited
  end

  # The marks read again, as the next frame reads them.
  def pi_lint! : Nil
    refresh_recipe_lint!
  end

  def pi_save! : Nil
    flush_body!
  end

  def pi_buffer : String
    @body_editor.text
  end

  # What stands before the caret on its line, as it is in the buffer.
  def pi_before_caret : String
    at = @body_editor.cursor
    @body_editor.line(at.row)[0, at.col]
  end

  def pi_caret!(row : Int32, col : Int32) : Nil
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, col))
  end
end

private PI_PLAN = "## Costs\n\n| A |\n|---|\n| 1 |\n\n## Log\n\nText"

private def pi_app(body : String, format : String = "recipe", &) : Nil
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    plan = notes.create(nil, "Plan", format: "markdown", body: PI_PLAN)
    recipe = notes.create(nil, "R", format: format, body: body)
    db.save
    app = Burl::UI::App.new(notes, db)
    app.pi_open!(recipe.id)
    id = ->(text : String) { notes.blocks.of(plan.id).find!(&.text.== text).stable_id }
    yield app, notes, recipe, id
  end
end

describe "the ids a step's place remembers, in the editor" do
  id, other = "0123456789abcdef" * 2, "fedcba9876543210" * 2

  # Predicted: every form of a place hides its ids, however many it has; a
  # quote that is no place hides nothing, though it ends in an id.
  it "hides them in every place, and nowhere else" do
    lines = {
      %(  Find "h2[Costs] > table::#{id}::#{other}" in [[Plan]] as got)      => ["::#{id}::#{other}"],
      %(  Replace text of heading named "Log::#{id}" in [[Plan]] with "New") => ["::#{id}"],
      %(  Add text "Due::#{id}" to heading named "Log" in [[Plan]])          => [] of String,
      %(  Rename [[Plan]] to "Filed::#{id}")                                 => [] of String,
    }
    lines.each do |line, hidden|
      Burl::UI::BodyDisplay.runs(line).map { |(at, size)| line[at, size] }.should eq hidden
    end
  end

  # Predicted: the file and the buffer agree after the save, and the save after
  # it changes nothing.
  it "go into the buffer and the file by the save" do
    pi_app("Recipe: R\n  Find \"h2[Costs] > table\" in [[Plan]] as got") do |app, notes, recipe, line_id|
      app.pi_type!(0, 9, "!")
      app.pi_save!
      stored = notes.find(recipe.id).not_nil!.body
      stored.should contain %("h2[Costs] > table::#{line_id.call("| A |")}::#{line_id.call("## Costs")}")
      app.pi_buffer.should eq stored
      app.pi_type!(0, 10, "?")
      app.pi_save!
      notes.find(recipe.id).not_nil!.body.should eq stored.sub("Recipe: R!", "Recipe: R!?")
    end
  end

  # Predicted: the caret has the same words before it as it had, and never the
  # id: at the end of the name it stays in front of it.
  it "leave the caret where it was in the words" do
    step = %(  Replace text of heading named "Log" in [[Plan]] with "New")
    [%(  Replace), %(  Replace text of heading named "Log), %(  Replace text of heading named "Log"), step.rchop(%("))].each do |before|
      pi_app("Recipe: R\n#{step}") do |app, _, _, line_id|
        app.pi_type!(0, 9, "!")
        app.pi_caret!(1, before.size)
        app.pi_save!
        app.pi_buffer.should contain "Log::#{line_id.call("## Log")}\""
        app.pi_before_caret.should eq before.sub(%("Log"), %("Log::#{line_id.call("## Log")}"))
          .sub("in [[Plan]]", app.pi_buffer[/in \[\[Plan[^\]]*\]\]/])
      end
    end
  end

  # Predicted: a fence's steps get theirs too, and the same words in the
  # note's own text get none.
  it "go into a recipe fence and not into plain text" do
    step = %(Find heading named "Log" in [[Plan]] as got)
    pi_app("#{step}\n\n```recipe\nRecipe: F\n  #{step}\n```", "markdown") do |app, notes, recipe, line_id|
      app.pi_type!(1, 0, "x")
      app.pi_save!
      lines = notes.find(recipe.id).not_nil!.body.lines
      lines[0].should contain %("Log")
      lines[4].should contain %("Log::#{line_id.call("## Log")}")
    end
  end

  # Predicted: a recipe accepted before burl wrote ids stays accepted when a
  # save adds them and nothing else, and is not when the save has a typed
  # word too.
  it "keep the accept when the save adds only them" do
    {false, true}.each do |typed|
      pi_app("Recipe: R\n  Find \"h2[Costs] > table\" in [[Plan]] as got") do |app, notes, recipe, line_id|
        acceptance = Burl::Recipe::Acceptance.new(notes.session, notes)
        acceptance.accept!(recipe.id).should be_true
        app.pi_type!(0, 9, "!")
        app.pi_undo! unless typed
        app.pi_save!
        notes.find(recipe.id).not_nil!.body.should contain "table::#{line_id.call("| A |")}"
        acceptance.accepted?(recipe.id).should eq !typed
      end
    end
  end

  # Predicted: the mark's own button says what it does and "fix N" does not
  # count it, since it chooses what the step finds. It changes no word a person
  # sees, and the step then remembers the other table.
  it "are taken afresh by the mark's own button" do
    pi_app("Recipe: R\n  Find \"h2[Costs] > table\" in [[Plan]] as got") do |app, notes, recipe, line_id|
      app.pi_type!(0, 9, "!")
      app.pi_save!
      was = line_id.call("| A |")
      plan = notes.all.find!(&.title.== "Plan")
      notes.set_body(plan.id, PI_PLAN.sub("| A |\n|---|\n| 1 |", "| B |\n|---|\n| 2 |"))
      app.pi_lint!
      app.recipe_fix_word(1).should eq "use what it finds now"
      app.recipe_fixable_lines.should eq 0
      app.recipe_fix_row!(1)
      app.pi_save!
      body = notes.find(recipe.id).not_nil!.body
      body.should contain %("h2[Costs] > table::#{line_id.call("| B |")}::)
      body.should_not contain was
      # The unused name on the same line is another mark's to take off.
      body.should contain "as got"
      app.pi_lint!
      app.recipe_fix_word(1).should eq "fix"
    end
  end
end
