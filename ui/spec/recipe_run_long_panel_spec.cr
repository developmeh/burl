require "./spec_helper"
require "./support/app_helpers"

# The finished run's panel words only the rows it can show: it is worded
# again on every frame drawn, and a list has no upper length. Every `longrun_`
# helper is this file's own: every ui spec compiles into one binary.
class Burl::UI::App
  def longrun_open!(id : Int64) : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
    @tree.select_item(id)
    reload_body_from_tree!
  end

  def longrun_detail : Array(String)
    state = recipe_run_state.not_nil!
    recipe_detail_lines(state, state.run.not_nil!).map(&.[0])
  end

  def longrun_show_all!(line : Int32) : Nil
    recipe_run_state.not_nil!.lists_all << line
  end

  def longrun_turn! : Nil
    recipe_frame_shown!(false)
    recipe_start_shown_list!
    1000.times do
      break if @recipe_kept.working.empty?
      recipe_turn!(1.second)
    end
  end
end

private LONGRUN_VERBS = "Verb: File {task: task} into {dest: note}\n  Doc: Moves one task.\n" \
                        "  task: the task to move\n  dest: where it goes\n  Move task to dest\n\n" \
                        "Verb: File {items: tasks} into {dest: note}\n  Doc: Files each.\n" \
                        "  items: the tasks to file\n  dest: where they go\n" \
                        "  Decompose items as task and others\n  File task into dest\n  File others into dest\n\n" \
                        "Verb: File {items: no tasks} into {dest: note}\n  Doc: Nothing is left.\n" \
                        "  items: the tasks to file\n  dest: where they go"

private LONGRUN_RECIPE = "Recipe: R\n  Tasks of [[Inbox]] with project \"home\" as home\n  File home into [[Today]]"

# `count` tasks filed by a finished run, its panel open.
private def longrun_app(count : Int32, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    tasks = (1..count).join('\n') { |i| "Task #{i} +home" }
    notes.create(nil, "Inbox", tasks, format: "todotxt")
    today = notes.create(nil, "Today", "Walk +health", format: "todotxt").id
    notes.create(nil, "File", LONGRUN_VERBS, format: "recipe")
    recipe = notes.create(nil, "R", LONGRUN_RECIPE, format: "recipe")
    db.save
    app = Burl::UI::App.new(notes, db)
    app.longrun_open!(recipe.id)
    app.spec_accept_recipe!.should be_true
    begin
      app.recipe_run!
      app.longrun_turn!
      yield app, notes, today
    ensure
      app.close_database!
    end
  end
end

private def longrun_done(lines : Array(String)) : Array(String)
  lines.select(&.starts_with?("+ "))
end

describe "a finished run's panel over a long list" do
  # Predicted: four changes and a link that counts all of them.
  it "words four of the changes and counts the rest" do
    longrun_app(90) do |app|
      lines = app.longrun_detail
      longrun_done(lines).should eq((1..4).map { |i| "+ move Task #{i} +home to Today" })
      lines.should contain("show all 90 changes")
    end
  end

  # Predicted: fewer than 90 rows, the first ones, and no link left.
  it "words only the rows in view under show all" do
    longrun_app(90) do |app|
      app.longrun_show_all!(3)
      lines = app.longrun_detail
      shown = longrun_done(lines)
      shown.size.should be < 45
      shown.size.should be > 4
      shown.last.should eq("+ move Task #{shown.size} +home to Today")
      lines.join('\n').should_not contain("show all")
    end
  end

  # Predicted: the title read for one drawing is not kept for the next.
  it "says a note's new name at the next drawing" do
    longrun_app(3) do |app, notes, today|
      longrun_done(app.longrun_detail).first.should end_with("to Today")
      notes.rename(today, "Later")
      longrun_done(app.longrun_detail).first.should end_with("to Later")
    end
  end
end
