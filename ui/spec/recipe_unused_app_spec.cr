require "./spec_helper"
require "./support/app_helpers"

# Plan 430, slice NAMES (Paul, 2026-12-21; the rules at the foot of note
# 2883): the gray note on a name nothing uses, in the window. It waits while
# the step below is being written, its row's fix button makes its fix, and
# "fix N" neither counts it nor makes it. Every `un_` helper is this file's
# own: every ui spec compiles into one binary.
class Burl::UI::App
  def un_load!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
  end

  # The unused names said now, as {line, message}.
  def un_said : Array({Int32, String})
    refresh_recipe_lint!
    recipe_lint_issues.select { |issue| issue.info && issue.fix }.map { |issue| {issue.line, issue.message} }
  end

  def un_edit!(text : String, row : Int32) : Nil
    run_script("edit-body") unless editing_body?
    @body_editor = RaylibWidgets::TextEditor.new(text)
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, @body_editor.line(row).size))
  end

  def un_text : String
    @body_editor.text
  end
end

private UN_BODY = "Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as late\n" \
                  "  Decompose late as next and rest\n  Rename [[Plan]] to \"{next.words}\""

private def un_app(db : Burl::Database, body = UN_BODY, format = "recipe") : Burl::UI::App
  notes = Burl::Notes.new(db.db)
  recipe = notes.create(nil, "R", body, format: format)
  notes.create(nil, "Inbox", "Buy stamps", format: "todotxt")
  notes.create(nil, "Plan")
  db.save
  app = Burl::UI::App.new(notes, db)
  app.un_load!(recipe.id)
  app
end

describe "the note on a name nothing uses" do
  it "shows in the reading view, and in src away from the caret" do
    with_test_db do |db|
      app = un_app(db)
      app.un_said.should eq [{3, "rest is never used"}]
      app.un_edit!(UN_BODY, 1)
      app.un_said.should eq [{3, "rest is never used"}]
      app.un_edit!(UN_BODY, 2)
      app.un_said.should be_empty
    end
  end

  # The control is the first step here, whose note stays: a step stands
  # between it and the caret.
  it "waits on the last step while the next is written below it" do
    with_test_db do |db|
      app = un_app(db)
      two = "Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as late\n  Tasks of [[Inbox]] with status \"open\" as more\n"
      app.un_edit!(two, 3)
      app.un_said.should eq [{2, "late is never used"}]
      app.un_edit!(two + "  Mo", 3)
      app.un_said.should eq [{2, "late is never used"}]
      app.un_edit!(two, 0)
      app.un_said.should eq [{2, "late is never used"}, {3, "more is never used"}]
    end
  end

  it "waits in a fence as in a recipe note" do
    with_test_db do |db|
      fence = "Text\n\n```recipe\nTasks of [[Inbox]] with status \"open\" as late\n\n```\nMore"
      app = un_app(db, fence, "markdown")
      app.un_edit!(fence, 4)
      app.un_said.should be_empty
      app.un_edit!(fence, 6)
      app.un_said.should eq [{4, "late is never used"}]
    end
  end

  it "is fixed by its own row's button, and not by fix all" do
    with_test_db do |db|
      app = un_app(db)
      app.un_said.size.should eq 1
      app.recipe_row_fixable?(2).should be_true
      app.recipe_fixable_lines.should eq 0
      before = app.un_text
      app.recipe_fix_all!
      app.un_text.should eq before
      app.recipe_fix_row!(2)
      app.un_text.should eq before.sub("next and rest", "next and _")
    end
  end
end
