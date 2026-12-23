require "./spec_helper"
require "./support/app_helpers"

# The run panel keeps its names after "undo this run". A note the run made is
# gone by then, and the panel looked its title up in the notebook, so it said
# `[[]]` (epic RECIPES 2; found in Paul's trial build, 2026-12-22). Every
# `un_` helper is this file's own: every ui spec compiles into one binary.
class Burl::UI::App
  # Runs recipe `id` for `count` steps.
  def un_run!(id : Int64, count : Int32) : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
    @tree.select_item(id)
    reload_body_from_tree!
    recipe_accept!
    recipe_accept_confirm!
    count.times { recipe_step! }
  end

  # What the panel shows for the bound name `name`.
  def un_shown(name : String) : String?
    state = recipe_run_state.not_nil!
    line = recipe_detail_lines(state, state.run.not_nil!).map(&.[0]).find(&.starts_with?("#{name} "))
    line.try(&.lchop(name).strip)
  end

  def un_undone? : Bool
    recipe_run_state.not_nil!.undone
  end
end

private def un_app(db : Burl::Database, notes : Burl::Notes, steps : Array(String)) : {Burl::UI::App, Int64}
  recipe = notes.create(nil, "Go", "Recipe: Go\n#{steps.map { |s| "  #{s}" }.join('\n')}", format: "recipe")
  db.save
  {Burl::UI::App.new(notes, db), recipe.id}
end

describe "the names of a run that was undone" do
  # Predicted: [[Weekly]] before the undo and after it, though the note is
  # gone. A note made later may get the id Weekly had, and is not named.
  it "has the title of a note the run made" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      box = notes.create(nil, "Box").id
      app, recipe = un_app(db, notes, ["Make markdown note \"Weekly\" under [[Box]] as page"])
      app.un_run!(recipe, 1)
      app.un_shown("page").should eq "note   [[Weekly]]"
      app.recipe_undo_run!
      app.un_undone?.should be_true
      notes.children(box).should be_empty
      app.un_shown("page").should eq "note   [[Weekly]]"
      notes.create(box, "Another")
      app.un_shown("page").should eq "note   [[Weekly]]"
    end
  end

  # Predicted: a note that is still there has the title it has now. The run
  # called it Trip 2, and the undo gave it back its own.
  it "has the title a note got back" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      box = notes.create(nil, "Box").id
      notes.create(box, "Trip")
      app, recipe = un_app(db, notes, ["Notes of [[Box]] as all", "Decompose all as one and others", "Rename one to \"Trip 2\""])
      app.un_run!(recipe, 3)
      app.un_shown("one").should eq "note   [[Trip 2]]"
      app.recipe_undo_run!
      app.un_undone?.should be_true
      app.un_shown("one").should eq "note   [[Trip]]"
    end
  end

  # Predicted: a file copied into the note the run made names that note.
  it "has the title of the note a file was on" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Box")
      notes.attachments.add(notes.create(nil, "Day template").id, "plan.txt", "Plan".to_slice)
      app, recipe = un_app(db, notes, ["Make note \"Monday\" under [[Box]] from template [[Day template]] as page",
                                       "Attachments of page as files", "Decompose files as file and others"])
      app.un_run!(recipe, 3)
      app.un_shown("file").should eq "attachment   plan.txt on Monday"
      app.recipe_undo_run!
      app.un_undone?.should be_true
      app.un_shown("file").should eq "attachment   plan.txt on Monday"
    end
  end

  # Predicted: Weekly while the first run is undone, and Monthly once the
  # recipe, changed to make that, ran again: its note gets the id Weekly had.
  # No step reads before the one that makes the note: after an undo the panel
  # is at the last step that only read, where the name is not set yet.
  it "has the title of the note the next run made" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      box = notes.create(nil, "Box").id
      app, recipe = un_app(db, notes, ["Make markdown note \"Weekly\" under [[Box]] as page"])
      app.un_run!(recipe, 1)
      made = notes.children(box).map(&.id)
      app.recipe_undo_run!
      app.un_shown("page").should eq "note   [[Weekly]]"
      notes.set_body(recipe, notes.find(recipe).not_nil!.body.sub("Weekly", "Monthly"))
      app.un_run!(recipe, 1)
      notes.children(box).map(&.id).should eq made
      app.un_shown("page").should eq "note   [[Monthly]]"
    end
  end
end
