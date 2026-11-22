require "./spec_helper"
require "./support/app_helpers"

# A parent change in words (found on plan 430 slice 4b's goldens): Archive
# says its note goes under "a new Archive section" when the notebook has
# none yet, and the run panel read every `after` that is not an id as "the
# top level". Every `pt_` helper is this file's own: every ui spec compiles
# into one binary.
class Burl::UI::App
  def pt_preview!(id : Int64) : Array(String)
    @tree.select_item(id)
    reload_body_from_tree!
    recipe_preview!
    recipe_preview_lines(recipe_run_state.not_nil!).map(&.[1])
  end
end

describe "the run panel's words for a parent change" do
  # Predicted: in a notebook with no Archive section, previewing an archive
  # says the note goes under a new Archive section, not the top level.
  it "names the new Archive section an archive will make" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      recipe = notes.create(nil, "Tidy", "Recipe: Tidy\n  Archive [[X]]", format: "recipe")
      notes.create(nil, "X")
      notes.all.none? { |n| n.title == "Archive" }.should be_true # the fixture: no section yet
      db.save
      lines = Burl::UI::App.new(notes, db).pt_preview!(recipe.id)
      lines.should contain("would move X under a new Archive section")
      lines.none?(&.includes?("the top level")).should be_true
    end
  end

  # Predicted: nil is the top level, an id is its note's title, and an id
  # with no note says so by number.
  it "reads nil as the top level and an id as its note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      x = notes.create(nil, "X")
      home = notes.create(nil, "Home")
      app = Burl::UI::App.new(notes, db)
      change = ->(after : String?) { Burl::Verbs::Change.new(x.id, "parent", nil, after) }
      app.recipe_change_text(change.call(nil)).should eq("would move X under the top level")
      app.recipe_change_text(change.call(home.id.to_s)).should eq("would move X under Home")
      app.recipe_change_text(change.call("987654")).should eq("would move X under note 987654")
    end
  end
end
