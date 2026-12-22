require "./spec_helper"
require "./support/app_helpers"

# The run panel draws its lines as they are, so a link in a task, a row or a
# text has to stand there as it reads, without its note's id (plan 430;
# burl-coordinator, 2026-12-22). Every `al_` helper is this file's own: every
# ui spec compiles into one binary.
class Burl::UI::App
  def al_load!(id : Int64) : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
    @tree.select_item(id)
    reload_body_from_tree!
  end

  def al_preview!(id : Int64) : Array(String)
    al_load!(id)
    recipe_preview!
    recipe_preview_lines(recipe_run_state.not_nil!).map(&.[1])
  end

  def al_after!(id : Int64, count : Int32) : Array(String)
    al_load!(id)
    recipe_accept!
    recipe_accept_confirm!
    count.times { recipe_step! }
    state = recipe_run_state.not_nil!
    recipe_detail_lines(state, state.run.not_nil!).map(&.[0])
  end
end

describe "a link in the run panel" do
  # Predicted: what a step gives, what it would make, the names it holds and
  # the first items of a list all say [[Plan]], and no line has an id, also
  # not a part of one where a long label is cut, as the second task's is.
  it "stands as it reads, without its note's id" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Plan").stable_id
      notes.create(nil, "Inbox", "See [[Plan::#{id}]]\n#{"[[Plan::#{id}]] " * 12}", format: "todotxt")
      notes.create(nil, "Box")
      recipe = notes.create(nil, "Go", "Recipe: Go\n  Tasks of [[Inbox]] as all\n  Decompose all as one and others\n" \
                                       "  Make markdown note \"{one}\" under [[Box]]", format: "recipe")
      db.save
      app = Burl::UI::App.new(notes, db)
      preview = app.al_preview!(recipe.id)
      preview.should contain "would make See [[Plan]] under Box"
      after = app.al_after!(recipe.id, 3)
      after.any? { |text| text.starts_with?("one ") && text.ends_with?("task   See [[Plan]]") }.should be_true
      after.should contain "+ make See [[Plan]] under Box"
      (preview + after).select(&.includes?("::")).should be_empty
    end
  end
end
