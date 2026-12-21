require "./spec_helper"
require "./support/app_helpers"

# Plan 430, RL8 unit 7 (Paul, 2026-12-20: "we should have some way to
# re-enter the autocomplete while typing"; REVIEW 2793, 2026-12-21, Q1
# "Ctrl+Space" and Q2 "Put the chosen step in place of the line's step,
# slots empty to fill; Ctrl+Z brings the old line back"). The step list
# reopened on a written line, asked of the app directly. Each `u7r_`
# helper is this file's own: every ui spec compiles into one binary.
class Burl::UI::App
  def u7r_load!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
  end

  def u7r_window! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  # The caret after `col` on 0-based `row`, and a frame's end sync.
  def u7r_caret!(row : Int32, col : Int32) : Nil
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, col))
    sync_recipe_complete!
  end

  def u7r_offers : Array({String, String})
    @rc_offers.map { |o| {recipe_phrase_text(o.signature.pattern), recipe_detail(o)} }
  end

  def u7r_query : String
    @rc_query
  end

  def u7r_line(row : Int32) : String
    @body_editor.line(row)
  end

  def u7r_text : String
    @body_editor.text
  end
end

private U7R_BODY = "Recipe: Tidy the inbox\n  Rename [[Inbox]] to \"Done\" as box\n  Archive box"

private def u7r_app(db : Burl::Database, format = "recipe", body = U7R_BODY) : Burl::UI::App
  notes = Burl::Notes.new(db.db)
  recipe = notes.create(nil, "Tidy the inbox", body, format: format)
  notes.create(nil, "Inbox")
  db.save
  app = Burl::UI::App.new(notes, db)
  app.u7r_window!
  app.u7r_load!(recipe.id)
  app.run_script("edit-body")
  app
end

describe "RL8 unit 7: the step list reopened on a written line (REVIEW 2793 Q1, Q2)" do
  # Predicted: on a written line the list stays shut as the caret arrives,
  # as today; Ctrl+Space opens it for that line, filtered by the words
  # before the caret, with the step the whole line reads first, marked
  # "this line".
  it "opens on Ctrl+Space with the line's own step first" do
    with_test_db do |db|
      app = u7r_app(db)
      app.u7r_caret!(1, 8)
      app.recipe_complete_open?.should be_false
      app.run_script("recipe-complete-open")
      app.recipe_complete_open?.should be_true
      app.u7r_query.should eq "Rename"
      app.u7r_offers.first.should eq({"Rename {id: note} to {title: text}", "this line  built-in  note.retitle"})
      app.u7r_offers.count(&.[0].== "Rename {id: note} to {title: text}").should eq 1
      app.u7r_offers.map(&.[0]).should contain "Rename attachment {file: attachment} of {note: note} to {name: text}"
    end
  end

  # Predicted: the list stays open while the caret stays on the line, and
  # closes when it leaves; Escape closes it, as today.
  it "stays open on the line and closes when the caret leaves it or on Escape" do
    with_test_db do |db|
      app = u7r_app(db)
      app.u7r_caret!(1, 8)
      app.run_script("recipe-complete-open")
      app.u7r_caret!(1, 10)
      app.recipe_complete_open?.should be_true
      app.u7r_caret!(2, 4)
      app.recipe_complete_open?.should be_false
      app.u7r_caret!(1, 8)
      app.run_script("recipe-complete-open")
      app.run_script("recipe-complete-dismiss")
      app.recipe_complete_open?.should be_false
    end
  end

  # Predicted: Enter puts the chosen step in place of the line's step, its
  # first slot empty to fill, and one undo brings the old line back.
  it "puts the chosen step in place of the line's, and undo brings the line back" do
    with_test_db do |db|
      app = u7r_app(db)
      before = app.u7r_text
      app.u7r_caret!(2, 9)
      app.run_script("recipe-complete-open")
      app.u7r_offers.first[0].should eq "Archive {id: note}"
      app.run_script("recipe-complete-accept")
      app.u7r_line(2).should eq "  Archive "
      app.recipe_slot_active?.should be_true
      app.run_script("recipe-complete-dismiss")
      app.run_script("editor-undo")
      app.u7r_text.should eq before
    end
  end

  # Predicted: a line no verb reads opens with no "this line" row; a
  # note that is no recipe, and a line that is no step, open nothing.
  it "opens only on a step line of a recipe" do
    with_test_db do |db|
      app = u7r_app(db, body: "Recipe: Tidy the inbox\n  Renam [[Inbox]]")
      app.u7r_caret!(1, 7)
      app.run_script("recipe-complete-open")
      app.recipe_complete_open?.should be_true
      app.u7r_offers.none?(&.[1].starts_with?("this line")).should be_true
      app.u7r_caret!(0, 3)
      app.run_script("recipe-complete-open")
      app.recipe_complete_open?.should be_false
    end
    with_test_db do |db|
      app = u7r_app(db, format: "plain", body: "Rename [[Inbox]] to \"Done\"")
      app.u7r_caret!(0, 6)
      app.run_script("recipe-complete-open")
      app.recipe_complete_open?.should be_false
    end
  end
end
