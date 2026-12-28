require "./spec_helper"
require "./support/app_helpers"

# A run that goes straight through does not plan its list before the click's
# frame (note 2897 unit 6): the list is planned when the run reaches it, off
# the window. Every `lateplan_` helper is this file's own.
module Burl
  class Verbs::TasksMove
    class_property lateplan_previews = 0

    def preview(notes : Notes, args : Args) : Preview
      Burl::Verbs::TasksMove.lateplan_previews += 1
      previous_def
    end
  end

  class UI::App
    def lateplan_click!(id : Int64) : Nil
      @window_w = 1280
      @window_h = 800
      self.lists_shown_first = true
      apply_pane_row!(@splitter.position)
      @tree.select_item(id)
      reload_body_from_tree!
      spec_accept_recipe! || raise "the recipe of the fixture was not accepted"
      Burl::Verbs::TasksMove.lateplan_previews = 0
      recipe_run!
    end

    def lateplan_start! : Nil
      recipe_frame_drawn!
      recipe_frame_shown!(false)
      recipe_start_shown_list!
    end

    # Each list after the first waits for a frame of its own too.
    def lateplan_finish! : Nil
      1000.times do
        lateplan_start!
        break if @recipe_kept.working.empty? && @recipe_kept.starting.nil?
        recipe_turn!(1.second)
      end
    end

    def lateplan_detail : Array(String)
      state = recipe_run_state.not_nil!
      recipe_detail_lines(state, state.run.not_nil!).map(&.[0])
    end

    def lateplan_status : String
      recipe_run_state.not_nil!.run.not_nil!.status.to_s
    end
  end
end

# A read of the target after the list, and a write from what it read.
private LATEPLAN_RECIPE = "Recipe: R\n" \
                          "  Tasks of [[Inbox]] with project \"home\" as home\n" \
                          "  Move home to [[Today]]\n" \
                          "  Tasks of [[Today]] as now\n" \
                          "  Add rows to [[Filed]] from now"

private def lateplan_app(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Inbox", "One +home\nTwo +home\nThree +home", format: "todotxt")
    notes.create(nil, "Today", "Walk +health", format: "todotxt")
    filed = notes.create(nil, "Filed", "| Task | Date |\n| --- | --- |", format: "markdown").id
    recipe = notes.create(nil, "R", LATEPLAN_RECIPE, format: "recipe")
    db.save
    app = Burl::UI::App.new(notes, db)
    rows = -> { notes.find(filed).not_nil!.body.lines.skip(2).map(&.split(" | ").first.lchop("| ")) }
    begin
      yield app, recipe.id, rows
    ensure
      app.close_database!
    end
  end
end

describe "a straight run's list is planned when it is reached" do
  # Predicted: no move is previewed by the click or by the start; the panel
  # still counts the list.
  it "previews no item before the list starts" do
    lateplan_app do |app, recipe, _|
      app.lateplan_click!(recipe)
      Burl::Verbs::TasksMove.lateplan_previews.should eq(0)
      app.lateplan_detail.should contain("It writes all 3 tasks or none.")
      app.lateplan_start!
      app.lateplan_detail.should contain("It writes all 3 tasks or none.")
      Burl::Verbs::TasksMove.lateplan_previews.should eq(0)
      app.lateplan_finish!
      # Each is previewed twice, planned and then run.
      Burl::Verbs::TasksMove.lateplan_previews.should eq(6)
    end
  end

  # Predicted: the read after the list sees the four tasks Today then holds,
  # as before; a plan made at the click would have to read it then.
  it "lets a later step read what the list left" do
    lateplan_app do |app, recipe, rows|
      app.lateplan_click!(recipe)
      app.lateplan_start!
      app.lateplan_finish!
      app.lateplan_status.should eq("Done")
      rows.call.should eq(["Walk +health", "One +home", "Two +home", "Three +home"])
    end
  end
end
